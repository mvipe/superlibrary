-- =====================================================================
-- SuperLibrary — v9 (run AFTER supabase_v7_fixes.sql and v8)
--
--   Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
--   Additive and safe to re-run.
--
--   1. Library Profile columns (in case an older script was skipped)
--   2. Old payment times that were saved 5h30m late — these pushed
--      yesterday-evening fees into "today" and made Daily Profit too high.
--      Same correction as v7 step 7; run again here in case v7 was not run.
--   3. Same correction for expenses saved with a future time
-- =====================================================================

-- 1. Profile + logo columns
alter table libraries add column if not exists address  text;
alter table libraries add column if not exists timings  text;
alter table libraries add column if not exists about    text;
alter table libraries add column if not exists logo_url text;

-- 2. Payment times saved as local time but read as UTC (+5h30m)
update payments
   set paid_at = paid_at - interval '5 hours 30 minutes'
 where paid_at is not null
   and (   (paid_at - created_at) between interval '5 hours 29 minutes' and interval '5 hours 31 minutes'
        or paid_at > now() + interval '1 minute');

-- 3. Expenses dated in the future by the same bug
update expenses
   set spent_on = spent_on - interval '5 hours 30 minutes'
 where spent_on > now() + interval '1 minute'
   and spent_on - interval '5 hours 30 minutes' <= now();

-- Done.
