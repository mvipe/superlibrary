-- =====================================================================
-- SuperLibrary — v10: owner signature on receipts
--   Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
--   Safe to re-run.
-- =====================================================================
alter table libraries add column if not exists signature_url   text;
alter table libraries add column if not exists signatory_label text;
-- Done.
