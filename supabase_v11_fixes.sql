-- =====================================================================
-- SuperLibrary — v11
--   Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
--   Safe to re-run.
--
--   1. payments.note — remark on a payment (why a fine was charged)
--   2. Repair mobile numbers that got an extra "91" each time a member was
--      edited (e.g. "+91 916205138849" -> "+91 6205138849")
-- =====================================================================
alter table payments add column if not exists note text;

update members
   set phone = '+91 ' || right(regexp_replace(phone, '[^0-9]', '', 'g'), 10)
 where length(regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g')) > 10;

-- 3. Subscription seat limits: keep the stored seat count within the
--    selected plan (Starter 50, Professional 150, Business unlimited).
create or replace function enforce_library_seat_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_limit integer;
begin
  v_limit := case
    when coalesce(new.plan, 'free') = 'professional' then 150
    when coalesce(new.plan, 'free') = 'business' then -1
    else 50
  end;

  if v_limit >= 0 then
    new.total_seats := least(coalesce(new.total_seats, 0), v_limit);
  end if;
  return new;
end;
$$;

drop trigger if exists trg_enforce_library_seat_limit on libraries;
create trigger trg_enforce_library_seat_limit
before insert or update on libraries
for each row execute function enforce_library_seat_limit();

-- Apply limits to libraries that already exist.
update libraries
set total_seats = total_seats;

-- Done.
