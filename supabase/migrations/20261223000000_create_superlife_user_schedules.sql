-- Scheduled (recurring) SuperLife contributions, e.g. NZ$2,000 a week split
-- across funds. The API turns every occurrence that has come due into a
-- normal SuperLife.user_transactions row (schedule_id set), catching up
-- whenever the user's portfolio is read:
--   * last_generated is a watermark - only occurrences after it are added,
--     so a generated payment the user deletes (a skipped week) stays deleted;
--   * an occurrence is skipped when the same contribution (fund, amount,
--     within 3 days) is already recorded by hand or from a statement;
--   * a statement import replaces a scheduled row with the actual one.
CREATE TABLE IF NOT EXISTS "SuperLife".user_schedules
(
    schedule_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id        bigint NOT NULL REFERENCES "Users".users (id),
    name           varchar(60) NOT NULL,
    frequency      varchar(12) NOT NULL,          -- weekly | fortnightly | monthly
    start_date     date NOT NULL,
    end_date       date,
    active         boolean NOT NULL DEFAULT true,
    last_generated date,                          -- watermark (see above)
    created_at     timestamptz NOT NULL DEFAULT now(),
    modified_at    timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ck_slus_frequency CHECK (frequency IN ('weekly', 'fortnightly', 'monthly')),
    CONSTRAINT ck_slus_dates CHECK (start_date >= DATE '2020-01-01' AND (end_date IS NULL OR end_date >= start_date))
);

CREATE INDEX IF NOT EXISTS ix_slus_user ON "SuperLife".user_schedules (user_id);

-- One row per fund in a schedule (user_id kept here too, for row security).
CREATE TABLE IF NOT EXISTS "SuperLife".user_schedule_lines
(
    schedule_id bigint NOT NULL REFERENCES "SuperLife".user_schedules (schedule_id) ON DELETE CASCADE,
    user_id     bigint NOT NULL REFERENCES "Users".users (id),
    etf_code    text   NOT NULL REFERENCES "SuperLife".fund_map (etf_code),
    amount      numeric(14,2) NOT NULL,
    PRIMARY KEY (schedule_id, etf_code),
    CONSTRAINT ck_slusl_amount CHECK (amount > 0)
);

-- Generated transactions point at their schedule; deleting a schedule keeps
-- the payments already made.
ALTER TABLE "SuperLife".user_transactions
    ADD COLUMN IF NOT EXISTS schedule_id bigint
        REFERENCES "SuperLife".user_schedules (schedule_id) ON DELETE SET NULL;

-- One generated payment per schedule, fund and date (safe catch-up when two
-- requests generate at the same time).
CREATE UNIQUE INDEX IF NOT EXISTS ux_slut_schedule_code_date
    ON "SuperLife".user_transactions (schedule_id, etf_code, transaction_date)
    WHERE schedule_id IS NOT NULL;

do $$
declare
    t text;
begin
    foreach t in array array['user_schedules', 'user_schedule_lines'] loop
        execute format('ALTER TABLE "SuperLife".%I OWNER TO postgres', t);
        execute format('ALTER TABLE "SuperLife".%I ENABLE ROW LEVEL SECURITY', t);
        execute format('ALTER TABLE "SuperLife".%I FORCE ROW LEVEL SECURITY', t);

        execute format('DROP POLICY IF EXISTS %I ON "SuperLife".%I', t || '_select_own_or_admin', t);
        execute format($p$CREATE POLICY %I ON "SuperLife".%I FOR SELECT TO public USING (
            user_id = (current_setting('app.current_user_id', true))::bigint
            OR EXISTS (SELECT 1 FROM "Users".users u
                       WHERE u.id = (current_setting('app.current_user_id', true))::bigint AND u.is_admin = true))$p$,
            t || '_select_own_or_admin', t);

        execute format('DROP POLICY IF EXISTS %I ON "SuperLife".%I', t || '_insert_own', t);
        execute format($p$CREATE POLICY %I ON "SuperLife".%I FOR INSERT TO public
            WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint)$p$, t || '_insert_own', t);

        execute format('DROP POLICY IF EXISTS %I ON "SuperLife".%I', t || '_update_own', t);
        execute format($p$CREATE POLICY %I ON "SuperLife".%I FOR UPDATE TO public
            USING (user_id = (current_setting('app.current_user_id', true))::bigint)
            WITH CHECK (user_id = (current_setting('app.current_user_id', true))::bigint)$p$, t || '_update_own', t);

        execute format('DROP POLICY IF EXISTS %I ON "SuperLife".%I', t || '_delete_own', t);
        execute format($p$CREATE POLICY %I ON "SuperLife".%I FOR DELETE TO public
            USING (user_id = (current_setting('app.current_user_id', true))::bigint)$p$, t || '_delete_own', t);
    end loop;
end $$;

do $$
begin
    if not exists (select from pg_roles where rolname = 'app_user') then
        create role app_user nologin;
    end if;
end $$;

REVOKE ALL ON TABLE "SuperLife".user_schedules, "SuperLife".user_schedule_lines FROM app_user;
GRANT INSERT, DELETE, SELECT, UPDATE ON TABLE "SuperLife".user_schedules, "SuperLife".user_schedule_lines TO app_user;
GRANT ALL ON TABLE "SuperLife".user_schedules, "SuperLife".user_schedule_lines TO postgres;
