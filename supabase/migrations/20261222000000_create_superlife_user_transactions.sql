-- User-entered SuperLife contributions / withdrawals, backing the SuperLife
-- Portfolio page (gain/loss over time, like Stocks.UserStockTransactions /
-- StockPortfolio.tsx).
--
-- SuperLife's own unit prices aren't published as a daily feed, so a
-- transaction is recorded in NZD (amount) against a fund, and the API
-- values it with the fund's NZX Smart ETF (SuperLife.etf_price_daily):
--   ETF-equivalent units = amount / adjusted close on the transaction date
--   value on day d       = those units x adjusted close on day d
-- i.e. the fund's total return (distributions reinvested) since the money
-- went in. The SuperLife units / unit price from a statement can be stored
-- for reference (fund_units, fund_unit_price) but aren't used for valuing.
--
-- Same row-level security as UserStockTransactions: the API sets
-- app.current_user_id per request (app/dependencies.py).
CREATE TABLE IF NOT EXISTS "SuperLife".user_transactions
(
    transaction_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id               bigint NOT NULL REFERENCES "Users".users (id),
    etf_code              text   NOT NULL REFERENCES "SuperLife".fund_map (etf_code),
    transaction_type      varchar(30) NOT NULL,   -- Contribution, Employer contribution, Switch in, Withdrawal, ...
    transaction_direction varchar(6)  NOT NULL,   -- DEBIT = money in, CREDIT = money out
    transaction_date      date   NOT NULL,
    amount                numeric(14,2) NOT NULL,
    fund_units            numeric(18,6),          -- optional, from the SuperLife statement
    fund_unit_price       numeric(14,6),          -- optional, from the SuperLife statement
    notes                 varchar(255),
    created_at            timestamptz NOT NULL DEFAULT now(),
    modified_at           timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ck_slut_direction CHECK (transaction_direction IN ('DEBIT', 'CREDIT')),
    CONSTRAINT ck_slut_amount CHECK (amount > 0),
    CONSTRAINT ck_slut_date CHECK (transaction_date >= DATE '2020-01-01')
);

-- The API always reads one user's rows, by fund and date.
CREATE INDEX IF NOT EXISTS ix_slut_user_code_date
    ON "SuperLife".user_transactions (user_id, etf_code, transaction_date);

ALTER TABLE "SuperLife".user_transactions OWNER TO postgres;
ALTER TABLE "SuperLife".user_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE "SuperLife".user_transactions FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS slut_select_own_or_admin ON "SuperLife".user_transactions;
CREATE POLICY slut_select_own_or_admin ON "SuperLife".user_transactions
    FOR SELECT TO public
    USING (
        user_id = (current_setting('app.current_user_id', true))::bigint
        OR EXISTS (SELECT 1 FROM "Users".users u
                   WHERE u.id = (current_setting('app.current_user_id', true))::bigint AND u.is_admin = true)
    );

DROP POLICY IF EXISTS slut_insert_own ON "SuperLife".user_transactions;
CREATE POLICY slut_insert_own ON "SuperLife".user_transactions
    FOR INSERT TO public
    WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint);

DROP POLICY IF EXISTS slut_update_own ON "SuperLife".user_transactions;
CREATE POLICY slut_update_own ON "SuperLife".user_transactions
    FOR UPDATE TO public
    USING (user_id = (current_setting('app.current_user_id', true))::bigint)
    WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint);

DROP POLICY IF EXISTS slut_delete_own ON "SuperLife".user_transactions;
CREATE POLICY slut_delete_own ON "SuperLife".user_transactions
    FOR DELETE TO public
    USING (user_id = (current_setting('app.current_user_id', true))::bigint);

do $$
begin
    if not exists (select from pg_roles where rolname = 'app_user') then
        create role app_user nologin;
    end if;
end $$;

REVOKE ALL ON TABLE "SuperLife".user_transactions FROM app_user;
GRANT INSERT, DELETE, SELECT, UPDATE ON TABLE "SuperLife".user_transactions TO app_user;
GRANT ALL ON TABLE "SuperLife".user_transactions TO postgres;
