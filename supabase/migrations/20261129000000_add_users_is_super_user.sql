-- Super User role: every feature page (KP Kundli, Numerology / Horo, Ask AI,
-- Suggestions) and no plan limits, like an admin - but not the Admin page.
-- Granted / removed by an admin (API: POST /admin/users/{id}/make-super-user,
-- /remove-super-user).
ALTER TABLE "Users".users
    ADD COLUMN IF NOT EXISTS is_super_user boolean NOT NULL DEFAULT false;
