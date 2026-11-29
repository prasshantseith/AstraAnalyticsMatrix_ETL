-- Per-user menu / page access, chosen by an admin on the Admin page (this
-- replaces roles and plans for page access).
-- NULL = the default set {panchang, transit-search, mf-portfolio, mf-analysis}.
-- When set, it is exactly the list of pages the user can open, e.g.
-- {numerology}. Profile, Contact Us and Home are always available; Admin is
-- admins only (is_admin). Keys: panchang, transit-search, mf-portfolio,
-- mf-analysis, index-analysis, stocks-analysis, stocks-portfolio, kp-kundli,
-- numerology, suggestions, ask-ai.
ALTER TABLE "Users".users
    ADD COLUMN IF NOT EXISTS allowed_pages text[] NULL;

-- Existing Super Users keep every page they had.
UPDATE "Users".users
SET allowed_pages = ARRAY['panchang', 'transit-search', 'mf-portfolio', 'mf-analysis', 'index-analysis',
                          'stocks-analysis', 'stocks-portfolio', 'kp-kundli', 'numerology', 'suggestions', 'ask-ai']
WHERE is_super_user = true AND allowed_pages IS NULL;
