-- NZX (New Zealand) public holidays - days the NZX is closed, so SuperLife
-- prices nothing. Used by the SuperLife scheduled payments: a payment due on
-- a weekend or one of these days is made on the next working day. (The 2026
-- list matches the weekdays with no NZX Smart ETF price in
-- SuperLife.etf_price_daily.) Add each new year with a new migration.
CREATE TABLE IF NOT EXISTS "SuperLife".nzx_holidays
(
    holiday_date date PRIMARY KEY,
    name         varchar(60) NOT NULL
);

INSERT INTO "SuperLife".nzx_holidays (holiday_date, name) VALUES
    (DATE '2026-01-01', 'New Year''s Day'),
    (DATE '2026-01-02', 'Day after New Year''s Day'),
    (DATE '2026-02-06', 'Waitangi Day'),
    (DATE '2026-04-03', 'Good Friday'),
    (DATE '2026-04-06', 'Easter Monday'),
    (DATE '2026-04-27', 'ANZAC Day (observed)'),
    (DATE '2026-06-01', 'King''s Birthday'),
    (DATE '2026-07-10', 'Matariki'),
    (DATE '2026-10-26', 'Labour Day'),
    (DATE '2026-12-25', 'Christmas Day'),
    (DATE '2026-12-28', 'Boxing Day (observed)'),
    (DATE '2027-01-01', 'New Year''s Day'),
    (DATE '2027-01-04', 'Day after New Year''s Day (observed)'),
    (DATE '2027-02-08', 'Waitangi Day (observed)'),
    (DATE '2027-03-26', 'Good Friday'),
    (DATE '2027-03-29', 'Easter Monday'),
    (DATE '2027-04-26', 'ANZAC Day (observed)'),
    (DATE '2027-06-07', 'King''s Birthday'),
    (DATE '2027-06-25', 'Matariki'),
    (DATE '2027-10-25', 'Labour Day'),
    (DATE '2027-12-27', 'Christmas Day (observed)'),
    (DATE '2027-12-28', 'Boxing Day (observed)')
ON CONFLICT (holiday_date) DO UPDATE SET name = EXCLUDED.name;

do $$
begin
    if not exists (select from pg_roles where rolname = 'app_user') then
        create role app_user nologin;
    end if;
end $$;

REVOKE ALL ON TABLE "SuperLife".nzx_holidays FROM app_user;
GRANT SELECT ON TABLE "SuperLife".nzx_holidays TO app_user;
GRANT ALL ON TABLE "SuperLife".nzx_holidays TO postgres;
