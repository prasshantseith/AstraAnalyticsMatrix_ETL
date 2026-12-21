-- Actual SuperLife fund balances for a user (SuperLife Portfolio page):
-- end-of-day balance per fund, from an imported statement CSV (every line,
-- earnings / fees / PIE tax included, summed from a $0 opening balance) or
-- typed in from SuperLife's "Balances by fund" page.
--
-- The API values a fund from its latest balance on/before each day and only
-- uses the NZX Smart ETF price to carry it forward from there (plus any
-- later contributions / switches), so the portfolio matches SuperLife exactly
-- on every balance date instead of drifting with the ETF's tracking error.
CREATE TABLE IF NOT EXISTS "SuperLife".user_fund_balances
(
    user_id      bigint NOT NULL REFERENCES "Users".users (id),
    etf_code     text   NOT NULL REFERENCES "SuperLife".fund_map (etf_code),
    balance_date date   NOT NULL,
    balance      numeric(14,2) NOT NULL,
    source       varchar(20) NOT NULL DEFAULT 'statement',  -- statement | manual
    created_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, etf_code, balance_date),
    CONSTRAINT ck_slufb_balance CHECK (balance >= 0),
    CONSTRAINT ck_slufb_date CHECK (balance_date >= DATE '2020-01-01'),
    CONSTRAINT ck_slufb_source CHECK (source IN ('statement', 'manual'))
);

ALTER TABLE "SuperLife".user_fund_balances OWNER TO postgres;
ALTER TABLE "SuperLife".user_fund_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE "SuperLife".user_fund_balances FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS slufb_select_own_or_admin ON "SuperLife".user_fund_balances;
CREATE POLICY slufb_select_own_or_admin ON "SuperLife".user_fund_balances
    FOR SELECT TO public
    USING (
        user_id = (current_setting('app.current_user_id', true))::bigint
        OR EXISTS (SELECT 1 FROM "Users".users u
                   WHERE u.id = (current_setting('app.current_user_id', true))::bigint AND u.is_admin = true)
    );

DROP POLICY IF EXISTS slufb_insert_own ON "SuperLife".user_fund_balances;
CREATE POLICY slufb_insert_own ON "SuperLife".user_fund_balances
    FOR INSERT TO public
    WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint);

DROP POLICY IF EXISTS slufb_update_own ON "SuperLife".user_fund_balances;
CREATE POLICY slufb_update_own ON "SuperLife".user_fund_balances
    FOR UPDATE TO public
    USING (user_id = (current_setting('app.current_user_id', true))::bigint)
    WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint);

DROP POLICY IF EXISTS slufb_delete_own ON "SuperLife".user_fund_balances;
CREATE POLICY slufb_delete_own ON "SuperLife".user_fund_balances
    FOR DELETE TO public
    USING (user_id = (current_setting('app.current_user_id', true))::bigint);

do $$
begin
    if not exists (select from pg_roles where rolname = 'app_user') then
        create role app_user nologin;
    end if;
end $$;

REVOKE ALL ON TABLE "SuperLife".user_fund_balances FROM app_user;
GRANT INSERT, DELETE, SELECT, UPDATE ON TABLE "SuperLife".user_fund_balances TO app_user;
GRANT ALL ON TABLE "SuperLife".user_fund_balances TO postgres;
