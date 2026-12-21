-- SuperLife ETFs in the Index & Commodities performance table: same columns
-- as Commodities.CommodityPerformance (Day/Week/Month/3M/6M/Year % return,
-- 3Y/5Y CAGR, the matching closes, highest close, ranks) and the same
-- "closest trading day on/before latest_date - N" look-back.
--
-- Differences from the commodity procedure:
--   * a live view, not a refreshed snapshot table - only 27 ETFs, each
--     look-back is a primary-key lookup, so it's cheap per request;
--   * each ETF's own latest NZX trading day is the as-of date (Report.dimDate
--     follows the Indian calendar);
--   * prices are the distribution-adjusted close, so returns are total
--     returns. The latest adjusted close equals the traded close (Yahoo only
--     adjusts dates before a distribution), so LatestClose is the market price.
CREATE OR REPLACE VIEW "SuperLife".v_etf_performance AS
WITH latest AS (
    SELECT DISTINCT ON (p.etf_code)
           p.etf_code, p.price_date AS latest_date, p.adj_close AS latest_close
    FROM "SuperLife".etf_price_daily p
    ORDER BY p.etf_code, p.price_date DESC
),
highest AS (
    SELECT DISTINCT ON (etf_code)
           etf_code, adj_close AS max_close, price_date AS max_close_date
    FROM "SuperLife".etf_price_daily
    ORDER BY etf_code, adj_close DESC, price_date DESC
),
returns AS (
    SELECT l.etf_code, l.latest_date, l.latest_close,
           d.adj_close AS close_1d, w.adj_close AS close_1w, m1.adj_close AS close_1m,
           m3.adj_close AS close_3m, m6.adj_close AS close_6m, y1.adj_close AS close_1y,
           y3.adj_close AS close_3y, y5.adj_close AS close_5y,
           h.max_close, h.max_close_date
    FROM latest l
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '1 day'    ORDER BY x.price_date DESC LIMIT 1) d  ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '1 week'   ORDER BY x.price_date DESC LIMIT 1) w  ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '1 month'  ORDER BY x.price_date DESC LIMIT 1) m1 ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '3 months' ORDER BY x.price_date DESC LIMIT 1) m3 ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '6 months' ORDER BY x.price_date DESC LIMIT 1) m6 ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '1 year'   ORDER BY x.price_date DESC LIMIT 1) y1 ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '3 years'  ORDER BY x.price_date DESC LIMIT 1) y3 ON true
    LEFT JOIN LATERAL (SELECT adj_close FROM "SuperLife".etf_price_daily x WHERE x.etf_code = l.etf_code AND x.price_date <= l.latest_date - INTERVAL '5 years'  ORDER BY x.price_date DESC LIMIT 1) y5 ON true
    LEFT JOIN highest h ON h.etf_code = l.etf_code
),
calc AS (
    SELECT r.*,
           ROUND(((latest_close - close_1d) / NULLIF(close_1d, 0)) * 100, 2) AS ret_1d,
           ROUND(((latest_close - close_1w) / NULLIF(close_1w, 0)) * 100, 2) AS ret_1w,
           ROUND(((latest_close - close_1m) / NULLIF(close_1m, 0)) * 100, 2) AS ret_1m,
           ROUND(((latest_close - close_3m) / NULLIF(close_3m, 0)) * 100, 2) AS ret_3m,
           ROUND(((latest_close - close_6m) / NULLIF(close_6m, 0)) * 100, 2) AS ret_6m,
           ROUND(((latest_close - close_1y) / NULLIF(close_1y, 0)) * 100, 2) AS ret_1y,
           ROUND((POWER(latest_close / NULLIF(close_3y, 0), 1.0/3) - 1) * 100, 2) AS cagr_3y,
           ROUND((POWER(latest_close / NULLIF(close_5y, 0), 1.0/5) - 1) * 100, 2) AS cagr_5y
    FROM returns r
)
SELECT
    f.fund_name AS "FundName",
    c.etf_code  AS "EtfCode",
    ROUND(c.latest_close, 4) AS "LatestClose",
    c.latest_date AS "AsOfDate",
    c.ret_1d AS "Day", c.ret_1w AS "Week", c.ret_1m AS "Month", c.ret_3m AS "ThreeMon",
    c.ret_6m AS "SixMon", c.ret_1y AS "Year", c.cagr_3y AS "ThreeYear", c.cagr_5y AS "FiveYear",
    ROUND(c.close_1d, 4) AS "Close_Day", ROUND(c.close_1w, 4) AS "Close_Week", ROUND(c.close_1m, 4) AS "Close_Month",
    ROUND(c.close_3m, 4) AS "Close_3Mon", ROUND(c.close_6m, 4) AS "Close_6Mon", ROUND(c.close_1y, 4) AS "Close_Year",
    ROUND(c.close_3y, 4) AS "Close_3Year", ROUND(c.close_5y, 4) AS "Close_5Year",
    ROUND(c.max_close, 4) AS "HighestClose", c.max_close_date AS "HighestCloseDate",
    RANK() OVER (ORDER BY c.ret_1d  DESC NULLS LAST) AS "R_Day",
    RANK() OVER (ORDER BY c.ret_1w  DESC NULLS LAST) AS "R_Week",
    RANK() OVER (ORDER BY c.ret_1m  DESC NULLS LAST) AS "R_Month",
    RANK() OVER (ORDER BY c.ret_3m  DESC NULLS LAST) AS "R_3Mon",
    RANK() OVER (ORDER BY c.ret_6m  DESC NULLS LAST) AS "R_6Mon",
    RANK() OVER (ORDER BY c.ret_1y  DESC NULLS LAST) AS "R_Year",
    RANK() OVER (ORDER BY c.cagr_3y DESC NULLS LAST) AS "R_3Year",
    RANK() OVER (ORDER BY c.cagr_5y DESC NULLS LAST) AS "R_5Year"
FROM calc c
JOIN "SuperLife".fund_map f ON f.etf_code = c.etf_code
WHERE f.enabled;

GRANT SELECT ON "SuperLife".v_etf_performance TO app_user;
GRANT ALL ON "SuperLife".v_etf_performance TO postgres;
