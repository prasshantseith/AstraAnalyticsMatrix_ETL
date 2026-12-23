"""Load daily prices for the Smart ETFs behind the SuperLife sector funds.

Writes SuperLife.etf_price_daily (raw OHLC, adjusted close, volume, thin-trade
flag) and SuperLife.etf_distribution, for every enabled row in
SuperLife.fund_map. Source: Yahoo Finance chart API (<code>.NZ).

Modes:
  --mode incremental (default, run daily by the orchestrator)
      per ETF, re-load from (last loaded date - LOOKBACK_DAYS) and upsert;
      a new ETF with no rows yet starts at 2020-01-01. The look-back matters
      because adjusted closes for past dates change after every distribution.
  --mode full (superlife_ingest.yml, run occasionally)
      reload everything from --start-date (default and earliest 2020-01-01).

Data never goes before 2020-01-01 (the tables also enforce this).
"""
import argparse
import os
import sys
from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

import psycopg2

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

from utils.db import execute_values_counted
from utils.etl_job import get_job_config, log_run_end, log_run_start, set_job_status
from utils.keyvault import get_db_dsn
from utils.yahoo_finance import fetch_chart_with_adjclose, fetch_daily_from_hourly

EARLIEST_DATE = date(2020, 1, 1)
LOOKBACK_DAYS = 45
MIN_VOLUME = 2000  # closes on days below this volume are flagged as thin trades
# The orchestrator also runs at 12:00 and 16:00 NZ time, while NZX is open
# (10:00-16:45). Yahoo's candle for the current day is then a live intraday
# quote, not the close - and Yahoo sometimes drops that day later, which left
# a stale intraday price behind. So today's candle is only saved after this
# NZ time, and any stored price dated after the last final close is removed
# (see prune below). Final closes are never pruned: Yahoo sometimes blanks a
# past day's daily candle for a while (close = null, e.g. 21-22 Dec 2026),
# and deleting the stored close then lost good data until Yahoo refilled it.
NZ_TZ = ZoneInfo("Pacific/Auckland")
NZX_FINAL_AFTER = time(18, 0)

JOB_BY_MODE = {"incremental": "superlife_ingest", "full": "superlife_backfill"}

PRICE_SQL = """
    INSERT INTO "SuperLife".etf_price_daily
        (price_date, etf_code, open, high, low, close, adj_close, volume, thin_trade)
    VALUES %s
    ON CONFLICT (etf_code, price_date) DO UPDATE SET
        open = EXCLUDED.open,
        high = EXCLUDED.high,
        low = EXCLUDED.low,
        close = EXCLUDED.close,
        adj_close = EXCLUDED.adj_close,
        volume = EXCLUDED.volume,
        thin_trade = EXCLUDED.thin_trade,
        loaded_at = now()
"""

DIST_SQL = """
    INSERT INTO "SuperLife".etf_distribution (etf_code, ex_date, amount)
    VALUES %s
    ON CONFLICT (etf_code, ex_date) DO UPDATE SET
        amount = EXCLUDED.amount,
        loaded_at = now()
"""


def connect_to_postgres(environment):
    return psycopg2.connect(get_db_dsn(environment), connect_timeout=15)


def price_values(etf_code, rows):
    by_date = {}
    for r in rows:  # Yahoo can repeat today's candle - keep the last one per date
        if r["trade_date"] >= EARLIEST_DATE:
            by_date[r["trade_date"]] = r
    values = []
    for d, r in sorted(by_date.items()):
        volume = int(r["volume"] or 0)
        values.append((d, etf_code, r["open"], r["high"], r["low"], r["close"], r["adj_close"], volume, volume < MIN_VOLUME))
    return values


def add_hourly_fallback(ticker, rows, blank_dates):
    """Yahoo sometimes leaves a day's daily candle blank (close = null, e.g.
    21-22 Dec 2026) while its hourly bars exist. Fill those days from the
    hourly bars; adj_close keeps the adj/close ratio of the nearest earlier
    day. Yahoo's real daily candle overwrites this (upsert) once it returns."""
    if not blank_dates:
        return rows
    try:
        hourly = fetch_daily_from_hourly(ticker, blank_dates)
    except Exception as exc:  # fallback only - never fail the load for it
        print(f"{ticker}: hourly fallback failed - {exc}")
        return rows
    by_date = sorted(rows, key=lambda r: r["trade_date"])
    added = []
    for d, h in sorted(hourly.items()):
        prev = [r for r in by_date if r["trade_date"] < d and r["close"]]
        ratio = (prev[-1]["adj_close"] / prev[-1]["close"]) if prev else 1.0
        added.append({**h, "adj_close": h["close"] * ratio})
    if added:
        print(f"{ticker}: filled from hourly bars: {', '.join(str(r['trade_date']) for r in added)}")
    return rows + added


def last_final_date(now_nz=None):
    """Latest NZ trading date whose candle is a final close."""
    now_nz = now_nz or datetime.now(NZ_TZ)
    today = now_nz.date()
    return today if now_nz.time() >= NZX_FINAL_AFTER else today - timedelta(days=1)


PRUNE_SQL = """
    DELETE FROM "SuperLife".etf_price_daily
    WHERE etf_code = %s AND price_date > %s
"""


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--environment", default=None)
    parser.add_argument("--mode", choices=["incremental", "full"], default="incremental")
    parser.add_argument(
        "--start-date",
        type=date.fromisoformat,
        default=EARLIEST_DATE,
        help="full mode only: reload from this date (never earlier than 2020-01-01)",
    )
    parser.add_argument("--etf", default=None, help="Only load this ETF code (e.g. USF)")
    args = parser.parse_args()
    job_name = JOB_BY_MODE[args.mode]
    full_start = max(args.start_date, EARLIEST_DATE)

    conn = connect_to_postgres(args.environment)
    cursor = conn.cursor()
    log_id = None
    try:
        config = get_job_config(cursor, job_name)
        log_id = log_run_start(cursor, job_name, datetime.now(timezone.utc))
        conn.commit()
        if not config["enabled"]:
            set_job_status(cursor, job_name, "skipped")
            log_run_end(cursor, log_id, "skipped")
            conn.commit()
            return

        query = 'SELECT etf_code, yahoo_ticker FROM "SuperLife".fund_map WHERE enabled'
        params = ()
        if args.etf:
            query += " AND etf_code = %s"
            params = (args.etf.upper(),)
        cursor.execute(query + " ORDER BY etf_code", params)
        etfs = cursor.fetchall()

        cursor.execute('SELECT etf_code, MAX(price_date) FROM "SuperLife".etf_price_daily GROUP BY etf_code')
        last_loaded = dict(cursor.fetchall())

        today = date.today()
        final_date = last_final_date()
        total_prices = total_dist = thin = pruned = 0
        failed = []
        for etf_code, ticker in etfs:
            if args.mode == "full":
                start = full_start
            elif etf_code in last_loaded:
                start = max(last_loaded[etf_code] - timedelta(days=LOOKBACK_DAYS), EARLIEST_DATE)
            else:
                start = EARLIEST_DATE

            try:
                blanks = []
                rows, dividends = fetch_chart_with_adjclose(ticker, start_date=start, end_date=today, blank_dates=blanks)
                rows = add_hourly_fallback(ticker, rows, [d for d in blanks if d <= final_date])
            except Exception as exc:  # one bad ticker shouldn't stop the rest
                print(f"{etf_code}: fetch failed - {exc}")
                failed.append(etf_code)
                continue

            values = [v for v in price_values(etf_code, rows) if v[0] <= final_date]
            dist = [(etf_code, d, amt) for d, amt in dividends if d >= max(start, EARLIEST_DATE)]
            if values:
                total_prices += execute_values_counted(cursor, PRICE_SQL, values)
                thin += sum(1 for v in values if v[-1])
            # A stored price dated after the last final close is an intraday
            # quote - remove it so it can't price anything. Closes on or before
            # final_date are kept even if Yahoo's daily series is blank there.
            if args.mode == "incremental":
                cursor.execute(PRUNE_SQL, (etf_code, final_date))
                pruned += cursor.rowcount
            if dist:
                total_dist += execute_values_counted(cursor, DIST_SQL, dist)
            conn.commit()
            print(f"{etf_code}: {start} to {final_date}, {len(values)} prices, {len(dist)} distributions")

        if failed and len(failed) == len(etfs):
            raise RuntimeError(f"All {len(etfs)} ETF downloads failed: {', '.join(failed)}")

        cursor.execute('SELECT MAX(price_date) FROM "SuperLife".etf_price_daily')
        watermark = cursor.fetchone()[0]
        status = "success" if not failed else "partial"
        set_job_status(cursor, job_name, status)
        log_run_end(
            cursor, log_id, status, rows_updated=total_prices,
            watermark_value=str(watermark) if watermark else None,
            error_message=f"fetch failed: {', '.join(failed)}" if failed else None,
        )
        conn.commit()
        print(
            f"SuperLife {args.mode} load completed. Prices upserted: {total_prices}, "
            f"distributions: {total_dist}, thin-trade days: {thin}, stale prices removed: {pruned}, "
            f"latest date: {watermark}"
        )
        if failed:
            print(f"Failed ETFs: {', '.join(failed)}")
    except Exception as exc:
        conn.rollback()
        set_job_status(cursor, job_name, "failed")
        if log_id is not None:
            log_run_end(cursor, log_id, "failed", error_message=str(exc))
        conn.commit()
        raise
    finally:
        cursor.close()
        conn.close()


if __name__ == "__main__":
    main()
