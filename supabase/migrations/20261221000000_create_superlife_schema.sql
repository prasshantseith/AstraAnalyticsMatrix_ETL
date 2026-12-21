-- SuperLife (NZ KiwiSaver / super) sector funds, tracked through the Smart
-- ETFs on the NZX that each fund invests in (USF.NZ, NZG.NZ, ...).
--
--   fund_map          SuperLife fund -> ETF code, asset class, proxy reliable?
--   etf_price_daily   one row per ETF per NZX trading day (raw OHLC, adjusted
--                     close, volume, thin-trade flag) - loaded incrementally
--   etf_distribution  one row per ETF distribution (ex-date, amount)
--   v_etf_month_end   last trading day of each month per ETF with the
--                     1-month and 12-month total return
--
-- Data starts 2020-01-01 (enforced by a CHECK) - no older history is kept.
-- Loaded by src/ingestion/superlife_ingest.py (daily incremental via the
-- orchestrator, full reload via superlife_ingest.yml).
CREATE SCHEMA IF NOT EXISTS "SuperLife";

CREATE TABLE IF NOT EXISTS "SuperLife".fund_map (
    fund_name       text PRIMARY KEY,
    etf_code        text NOT NULL UNIQUE,
    yahoo_ticker    text NOT NULL,
    asset_class     text,
    -- tracked SuperLife's published 1-year return within +/-0.5% (Nov 2026 check)
    proxy_reliable  boolean NOT NULL,
    enabled         boolean NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS "SuperLife".etf_price_daily (
    price_date   date    NOT NULL,
    etf_code     text    NOT NULL REFERENCES "SuperLife".fund_map(etf_code),
    open         numeric(12,4),
    high         numeric(12,4),
    low          numeric(12,4),
    close        numeric(12,4),       -- raw traded close
    adj_close    numeric(14,6),       -- adjusted for distributions (use for returns)
    volume       bigint,
    thin_trade   boolean,             -- volume < 2000: close may be unreliable
    loaded_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (etf_code, price_date),
    CONSTRAINT ck_etf_price_daily_from_2020 CHECK (price_date >= DATE '2020-01-01')
)
PARTITION BY RANGE (price_date);

-- One partition per calendar year, 2020 through 5 years from now (same
-- pattern as Commodities.CommodityData), plus a DEFAULT partition so a load
-- never fails on a missing year. Extend with a new migration before it runs
-- out.
CREATE TABLE IF NOT EXISTS "SuperLife".etf_price_daily_default
    PARTITION OF "SuperLife".etf_price_daily DEFAULT;

do $$
declare
    end_year int := extract(year from now())::int + 5;
    y int;
begin
    for y in 2020..end_year loop
        execute format(
            'create table if not exists "SuperLife".%I partition of "SuperLife".etf_price_daily for values from (%L) to (%L);',
            'etf_price_daily_' || y::text, make_date(y, 1, 1), make_date(y + 1, 1, 1)
        );
    end loop;
end $$;

-- Indexes on the partitioned parent propagate to every partition.
-- The primary key (etf_code, price_date) serves one fund's history and the
-- daily load's MAX(price_date) per ETF. This covering index lets the
-- "close on/before date X" return look-ups (/superlife/funds,
-- v_etf_performance) and the chart read adj_close without touching the
-- table rows.
CREATE INDEX IF NOT EXISTS ix_etf_price_daily_code_date_cover
    ON "SuperLife".etf_price_daily (etf_code, price_date DESC)
    INCLUDE (adj_close, close);

-- Date-range scans across all ETFs (latest-day checks, monitoring).
CREATE INDEX IF NOT EXISTS ix_etf_price_daily_price_date
    ON "SuperLife".etf_price_daily (price_date);

CREATE TABLE IF NOT EXISTS "SuperLife".etf_distribution (
    etf_code     text    NOT NULL REFERENCES "SuperLife".fund_map(etf_code),
    ex_date      date    NOT NULL,
    amount       numeric(12,6) NOT NULL,
    loaded_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (etf_code, ex_date),
    CONSTRAINT ck_etf_distribution_from_2020 CHECK (ex_date >= DATE '2020-01-01')
);

CREATE INDEX IF NOT EXISTS ix_etf_distribution_ex_date
    ON "SuperLife".etf_distribution (ex_date);

CREATE INDEX IF NOT EXISTS ix_fund_map_asset_class
    ON "SuperLife".fund_map (asset_class);

CREATE OR REPLACE VIEW "SuperLife".v_etf_month_end AS
WITH clean AS (
    -- carry forward the last close when a day is a thin trade, so single bad
    -- ticks don't distort results
    SELECT etf_code, price_date, close,
           COALESCE(
               CASE WHEN NOT thin_trade THEN adj_close END,
               LAG(adj_close) OVER (PARTITION BY etf_code ORDER BY price_date)
           ) AS adj_close
    FROM "SuperLife".etf_price_daily
),
month_end AS (
    SELECT DISTINCT ON (etf_code, date_trunc('month', price_date))
           etf_code,
           (date_trunc('month', price_date) + interval '1 month - 1 day')::date AS month_end,
           price_date AS last_trade_date,
           close, adj_close
    FROM clean
    ORDER BY etf_code, date_trunc('month', price_date), price_date DESC
)
SELECT m.*, f.fund_name, f.asset_class, f.proxy_reliable,
       ROUND((m.adj_close / LAG(m.adj_close) OVER w - 1) * 100, 2)     AS return_1m_pct,
       ROUND((m.adj_close / LAG(m.adj_close, 12) OVER w - 1) * 100, 2) AS return_12m_pct
FROM month_end m
JOIN "SuperLife".fund_map f USING (etf_code)
WINDOW w AS (PARTITION BY m.etf_code ORDER BY m.month_end);

INSERT INTO "SuperLife".fund_map (fund_name, etf_code, yahoo_ticker, asset_class, proxy_reliable)
VALUES
    ('US 500 Fund',                     'USF', 'USF.NZ', 'International shares', true),
    ('US Large Growth Fund',            'USG', 'USG.NZ', 'International shares', true),
    ('US Large Value Fund',             'USV', 'USV.NZ', 'International shares', true),
    ('US Mid Cap Fund',                 'USM', 'USM.NZ', 'International shares', true),
    ('US Small Cap Fund',               'USS', 'USS.NZ', 'International shares', true),
    ('Total World Fund',                'TWF', 'TWF.NZ', 'International shares', true),
    ('Total World (NZD Hedged) Fund',   'TWH', 'TWH.NZ', 'International shares', false),
    ('Europe Fund',                     'EUF', 'EUF.NZ', 'International shares', true),
    ('Asia Pacific Fund',               'APA', 'APA.NZ', 'International shares', true),
    ('Emerging Markets Fund',           'EMF', 'EMF.NZ', 'International shares', true),
    ('S&P/ASX 200 Fund',                'AUS', 'AUS.NZ', 'Australian shares',    true),
    ('Australian Top 20 Fund',          'OZY', 'OZY.NZ', 'Australian shares',    true),
    ('Australian Mid Cap Fund',         'MZY', 'MZY.NZ', 'Australian shares',    true),
    ('Australian Dividend Fund',        'ASD', 'ASD.NZ', 'Australian shares',    true),
    ('Australian Financials Fund',      'ASF', 'ASF.NZ', 'Australian shares',    true),
    ('Australian Resources Fund',       'ASR', 'ASR.NZ', 'Australian shares',    true),
    ('Australian Property Fund',        'ASP', 'ASP.NZ', 'Australian property',  true),
    ('S&P/NZX 50 Fund',                 'NZG', 'NZG.NZ', 'NZ shares',            true),
    ('NZ Top 50 Fund',                  'FNZ', 'FNZ.NZ', 'NZ shares',            true),
    ('NZ Top 10 Fund',                  'TNZ', 'TNZ.NZ', 'NZ shares',            true),
    ('NZ Mid Cap Fund',                 'MDZ', 'MDZ.NZ', 'NZ shares',            true),
    ('NZ Dividend Fund',                'DIV', 'DIV.NZ', 'NZ shares',            true),
    ('NZ Property Fund',                'NPF', 'NPF.NZ', 'NZ property',          true),
    ('NZ Bonds Fund',                   'NZB', 'NZB.NZ', 'NZ fixed interest',    false),
    ('S&P/NZX NZ Government Bond Fund', 'GBF', 'GBF.NZ', 'NZ fixed interest',    false),
    ('Global Aggregate Bond Fund',      'AGG', 'AGG.NZ', 'International fixed interest', false),
    ('NZ Cash Fund',                    'NZC', 'NZC.NZ', 'Cash',                 false)
ON CONFLICT (fund_name) DO UPDATE SET
    etf_code = EXCLUDED.etf_code,
    yahoo_ticker = EXCLUDED.yahoo_ticker,
    asset_class = EXCLUDED.asset_class,
    proxy_reliable = EXCLUDED.proxy_reliable;

do $$
begin
    if not exists (select from pg_roles where rolname = 'app_user') then
        create role app_user nologin;
    end if;
end $$;

GRANT USAGE ON SCHEMA "SuperLife" TO app_user;
REVOKE ALL ON ALL TABLES IN SCHEMA "SuperLife" FROM app_user;
GRANT SELECT ON ALL TABLES IN SCHEMA "SuperLife" TO app_user;
GRANT ALL ON ALL TABLES IN SCHEMA "SuperLife" TO postgres;

-- superlife_ingest: daily incremental (orchestrator; re-reads the last 45
-- days per ETF because adjusted closes change after each distribution).
-- superlife_backfill: full reload from 2020-01-01 (superlife_ingest.yml).
INSERT INTO "ETL"."ETL_CONFIG"
    (job_name, source_url, target_schema, target_table, enabled)
VALUES
    ('superlife_ingest', 'https://query1.finance.yahoo.com', 'SuperLife', 'etf_price_daily', true),
    ('superlife_backfill', 'https://query1.finance.yahoo.com', 'SuperLife', 'etf_price_daily', true)
ON CONFLICT (job_name) DO UPDATE SET
    source_url = EXCLUDED.source_url,
    target_schema = EXCLUDED.target_schema,
    target_table = EXCLUDED.target_table;
