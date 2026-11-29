-- Gender of a Panchang profile (needed for the Kua number on the Numerology
-- page). Chosen when the profile is added; existing profiles have NULL until
-- their owner sets it once from the Numerology page (an admin can change it).
ALTER TABLE "Users"."UsersPanchang"
    ADD COLUMN IF NOT EXISTS gender character varying(6) NULL;

ALTER TABLE "Users"."UsersPanchang"
    DROP CONSTRAINT IF EXISTS ck_userspanchang_gender;
ALTER TABLE "Users"."UsersPanchang"
    ADD CONSTRAINT ck_userspanchang_gender CHECK (gender IS NULL OR gender IN ('male', 'female'));
