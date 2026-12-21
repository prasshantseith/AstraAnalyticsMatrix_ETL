"""Daily OHLC for US market indices (Dow Jones, Nasdaq Composite) into
Indices.IndexData, alongside NIFTY 50 etc., with DataSource = 'US' (shown as
exchange "US" on the Index & Commodities page).

Indices listed in Indices.UsIndexConfig (Yahoo Finance symbol, start date
2020-01-01). Incremental: each run re-reads the last LOOKBACK_DAYS per index
(a run during the US session stores a provisional close; a later run
replaces it with the final one) or, for an index with no rows yet, loads
from its StartDate. --start-date forces a reload from that date.
"""
import argparse
import os
import sys
from datetime import date, datetime, timedelta, timezone

import psycopg2

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

from utils.db import execute_values_counted
from utils.etl_job import get_job_config, log_run_end, log_run_start, set_job_status
from utils.keyvault import get_db_dsn
from utils.yahoo_finance import fetch_ohlc

JOB_NAME = "us_index_ingest"
DATA_SOURCE = "US"
LOOKBACK_DAYS = 5

UPSERT_SQL = """
    INSERT INTO "Indices"."IndexData"
        ("IndexName", "TradeDate", "OpenPrice", "HighPrice", "LowPrice", "ClosePrice",
         "Volume", "DataSource", "SourceFile")
    VALUES %s
    ON CONFLICT ("IndexName", "TradeDate") DO UPDATE SET
        "OpenPrice" = EXCLUDED."OpenPrice",
        "HighPrice" = EXCLUDED."HighPrice",
        "LowPrice" = EXCLUDED."LowPrice",
        "ClosePrice" = EXCLUDED."ClosePrice",
        "Volume" = EXCLUDED."Volume",
        "DataSource" = EXCLUDED."DataSource",
        "SourceFile" = EXCLUDED."SourceFile",
        "CreatedAt" = now()
"""


def connect_to_postgres(environment):
    return psycopg2.connect(get_db_dsn(environment), connect_timeout=15)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--environment", default=None)
    parser.add_argument("--start-date", type=date.fromisoformat, default=None,
                        help="Reload every index from this date (YYYY-MM-DD); default: incremental")
    parser.add_argument("--index", dest="index_name", default=None, help="Only this index (e.g. 'Dow Jones')")
    args = parser.parse_args()

    conn = connect_to_postgres(args.environment)
    cursor = conn.cursor()
    log_id = None
    try:
        config = get_job_config(cursor, JOB_NAME)
        log_id = log_run_start(cursor, JOB_NAME, datetime.now(timezone.utc))
        conn.commit()
        if not config["enabled"]:
            set_job_status(cursor, JOB_NAME, "skipped")
            log_run_end(cursor, log_id, "skipped")
            conn.commit()
            return

        query = 'SELECT "IndexName", "YahooSymbol", "StartDate" FROM "Indices"."UsIndexConfig" WHERE "Enabled"'
        params = ()
        if args.index_name:
            query += ' AND "IndexName" = %s'
            params = (args.index_name,)
        cursor.execute(query + ' ORDER BY "IndexName"', params)
        indices = cursor.fetchall()

        today = date.today()
        total = 0
        for index_name, symbol, configured_start in indices:
            if args.start_date:
                start = max(args.start_date, configured_start)
            else:
                cursor.execute('SELECT MAX("TradeDate") FROM "Indices"."IndexData" WHERE "IndexName" = %s', (index_name,))
                last = cursor.fetchone()[0]
                start = max(last - timedelta(days=LOOKBACK_DAYS), configured_start) if last else configured_start

            rows = fetch_ohlc(symbol, start_date=start, end_date=today)
            by_date = {r["trade_date"]: r for r in rows if r["trade_date"] >= configured_start}
            values = [
                (index_name, d, r["open"], r["high"], r["low"], r["close"], r["volume"], DATA_SOURCE, f"yahoo:{symbol}")
                for d, r in sorted(by_date.items())
            ]
            if values:
                total += execute_values_counted(cursor, UPSERT_SQL, values)
                conn.commit()
            print(f"{index_name} ({symbol}): {start} to {today}, {len(values)} rows upserted")

        cursor.execute('SELECT MAX("TradeDate") FROM "Indices"."IndexData" WHERE "DataSource" = %s', (DATA_SOURCE,))
        watermark = cursor.fetchone()[0]
        set_job_status(cursor, JOB_NAME, "success")
        log_run_end(cursor, log_id, "success", rows_updated=total, watermark_value=str(watermark) if watermark else None)
        conn.commit()
        print(f"US index ingest completed. Rows upserted: {total}, latest date: {watermark}")
    except Exception as exc:
        conn.rollback()
        set_job_status(cursor, JOB_NAME, "failed")
        if log_id is not None:
            log_run_end(cursor, log_id, "failed", error_message=str(exc))
        conn.commit()
        raise
    finally:
        cursor.close()
        conn.close()


if __name__ == "__main__":
    main()
