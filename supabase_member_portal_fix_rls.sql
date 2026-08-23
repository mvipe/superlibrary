-- =====================================================================
-- SuperLibrary — RLS recursion fix
--
-- Run this ONCE in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- It supersedes the member policies created by parts 1, 2 and 3.
-- Safe to re-run. No data is touched.
--
-- THE BUG
--   Part 1 gave `libraries` a policy that reads `members`, while `members`
--   already had an admin policy that reads `libraries`. Postgres evaluates
--   one policy, which triggers the other, which triggers the first:
--       ERROR 42P17: infinite recursion detected in policy for relation
--       "libraries"
--   Members never hit it (they don't select `libraries` on sign-in), but
--   the library owner's login does, on loadLibraries().
--
-- THE FIX
--   Two SECURITY DEFINER helpers answer "which member row is this user?"
--   and "which library is that member in?". Because they run as the
--   function owner, they read `members` WITHOUT re-entering RLS, so the
--   cycle is broken. Every member policy below is rewritten to use them,
--   and none of them contains a sub-select on another RLS-protected table.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. The helpers
-- ---------------------------------------------------------------------
create or replace function sl_member_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select id from members where auth_user_id = auth.uid() limit 1;
$$;

create or replace function sl_member_library_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select library_id from members where auth_user_id = auth.uid() limit 1;
$$;

create or replace function sl_member_phone10()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select right(regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g'), 10)
    from members
   where auth_user_id = auth.uid()
   limit 1;
$$;

grant execute on function sl_member_id()         to authenticated;
grant execute on function sl_member_library_id() to authenticated;
grant execute on function sl_member_phone10()    to authenticated;

-- ---------------------------------------------------------------------
-- 2. Member policies, rewritten
--
-- A member's own row is matched directly on auth_user_id — no sub-select,
-- so `members` itself can never recurse.
-- ---------------------------------------------------------------------
drop policy if exists "member reads own row" on members;
create policy "member reads own row" on members for select
  using (auth_user_id = auth.uid());

-- This is the policy that caused the recursion. It no longer reads
-- `members` inside RLS.
drop policy if exists "member reads own library" on libraries;
create policy "member reads own library" on libraries for select
  using (id = sl_member_library_id());

drop policy if exists "member reads own attendance" on attendance;
create policy "member reads own attendance" on attendance for select
  using (member_id = sl_member_id());

drop policy if exists "member reads own txns" on transactions;
create policy "member reads own txns" on transactions for select
  using (member_id = sl_member_id());

drop policy if exists "member reads own payments" on payments;
create policy "member reads own payments" on payments for select
  using (member_id = sl_member_id());

drop policy if exists "member reads own invoices" on invoices;
create policy "member reads own invoices" on invoices for select
  using (
    member_id = sl_member_id()
    or (
      coalesce(sl_member_phone10(), '') <> ''
      and sl_phone10(phone) = sl_member_phone10()
    )
  );

drop policy if exists "member reads own shifts" on shifts;
create policy "member reads own shifts" on shifts for select
  using (library_id = sl_member_library_id());

-- ---- from part 2 -----------------------------------------------------
drop policy if exists "member reads own seat" on seat_allotments;
create policy "member reads own seat" on seat_allotments for select
  using (member_id = sl_member_id());

-- ---- from part 3 -----------------------------------------------------
-- These tables only exist if you have run part 3. The DO block skips them
-- quietly if you have not, so this script still runs cleanly either way.
do $$
begin
  if to_regclass('public.floors') is not null then
    execute 'drop policy if exists "member reads floors" on floors';
    execute 'create policy "member reads floors" on floors for select
               using (library_id = sl_member_library_id())';
  end if;

  if to_regclass('public.member_slides') is not null then
    execute 'drop policy if exists "member reads slides" on member_slides';
    execute 'create policy "member reads slides" on member_slides for select
               using (active and library_id = sl_member_library_id())';
  end if;

  if to_regclass('public.payment_requests') is not null then
    execute 'drop policy if exists "member reads own payreq" on payment_requests';
    execute 'create policy "member reads own payreq" on payment_requests for select
               using (member_id = sl_member_id())';
  end if;

  if to_regclass('public.seat_reservations') is not null then
    execute 'drop policy if exists "member reads own seatres" on seat_reservations';
    execute 'create policy "member reads own seatres" on seat_reservations for select
               using (member_id = sl_member_id())';
  end if;
end
$$;

-- =====================================================================
-- 3. Check it worked
--
-- Both of these should return without error. The first is what the
-- library owner's login runs; the second is what a member's app runs.
-- =====================================================================
-- select id, name from libraries;
-- select id, name from members limit 1;
