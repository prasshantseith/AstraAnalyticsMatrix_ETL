-- SuperLife: per-user, per-fund daily deduction rate the NZX Smart ETF price
-- doesn't carry - PIE tax at the member's PIR and administration fees - as a
-- fraction of the balance per calendar day (usually negative; positive when
-- PIE tax is a credit). Measured from an imported statement's PIE tax and
-- fee lines over its last ~90 days; the portfolio applies it to the ETF price
-- after each fund's latest actual balance. Investment earnings (taxable and
-- non-taxable) are NOT in it: together they are the fund's market move, which
-- the ETF price already follows.

CREATE TABLE IF NOT EXISTS "SuperLife".user_fund_drag
(
    user_id     bigint NOT NULL REFERENCES "Users".users (id),
    etf_code    text   NOT NULL REFERENCES "SuperLife".fund_map (etf_code),
    daily_rate  numeric(14,12) NOT NULL,
    window_from date   NOT NULL,
    window_to   date   NOT NULL,
    updated_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, etf_code),
    CONSTRAINT ck_slufd_rate CHECK (daily_rate BETWEEN -0.001 AND 0.001),
    CONSTRAINT ck_slufd_window CHECK (window_to >= window_from)
);

ALTER TABLE "SuperLife".user_fund_drag OWNER TO postgres;
ALTER TABLE "SuperLife".user_fund_drag ENABLE ROW LEVEL SECURITY;
ALTER TABLE "SuperLife".user_fund_drag FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS slufd_select_own_or_admin ON "SuperLife".user_fund_drag;
CREATE POLICY slufd_select_own_or_admin ON "SuperLife".user_fund_drag
    FOR SELECT TO public
    USING (
        user_id = (current_setting('app.current_user_id', true))::bigint
        OR EXISTS (SELECT 1 FROM "Users".users u
                   WHERE u.id = (current_setting('app.current_user_id', true))::bigint AND u.is_admin = true)
    );

DROP POLICY IF EXISTS slufd_insert_own ON "SuperLife".user_fund_drag;
CREATE POLICY slufd_insert_own ON "SuperLife".user_fund_drag
    FOR INSERT TO public
    WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint);

DROP POLICY IF EXISTS slufd_update_own ON "SuperLife".user_fund_drag;
CREATE POLICY slufd_update_own ON "SuperLife".user_fund_drag
    FOR UPDATE TO public
    USING (user_id = (current_setting('app.current_user_id', true))::bigint)
    WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint);

DROP POLICY IF EXISTS slufd_delete_own ON "SuperLife".user_fund_drag;
CREATE POLICY slufd_delete_own ON "SuperLife".user_fund_drag
    FOR DELETE TO public
    USING (user_id = (current_setting('app.current_user_id', true))::bigint);

do $$
begin
    if not exists (select from pg_roles where rolname = 'app_user') then
        create role app_user nologin;
    end if;
end $$;

REVOKE ALL ON TABLE "SuperLife".user_fund_drag FROM app_user;
GRANT INSERT, DELETE, SELECT, UPDATE ON TABLE "SuperLife".user_fund_drag TO app_user;
GRANT ALL ON TABLE "SuperLife".user_fund_drag TO postgres;
