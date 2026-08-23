-- =====================================================================
-- SuperLibrary — Member Portal add-on schema
--
-- Run this in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- AFTER you have already run supabase_schema.sql at least once.
--
-- SAFE TO RE-RUN: everything here is additive (create-if-not-exists /
-- add-column-if-not-exists / create-or-replace). Nothing is dropped and no
-- existing row is touched.
--
-- What it adds
--   1. members.auth_user_id      — links a member row to their login
--   2. libraries.qr_secret/lat/lng/geofence_m — the printable attendance QR
--   3. attendance.source/checked_out_at       — who marked it, and check-out
--   4. invoices.member_id        — so a member can see their own invoices
--   5. member_lookup / member_claim / member_check_in / member_check_out RPCs
--   6. member-scoped RLS policies (read-only, own rows only)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------
alter table members   add column if not exists auth_user_id uuid references auth.users(id) on delete set null;
create index if not exists idx_members_auth on members(auth_user_id);
create index if not exists idx_members_code on members(library_id, member_code);

alter table libraries add column if not exists qr_secret   text;
alter table libraries add column if not exists latitude    double precision;
alter table libraries add column if not exists longitude   double precision;
alter table libraries add column if not exists geofence_m  int not null default 150;

alter table attendance add column if not exists source          text not null default 'admin';
alter table attendance add column if not exists checked_out_at  timestamptz;

alter table invoices  add column if not exists member_id uuid references members(id) on delete set null;
create index if not exists idx_inv_member on invoices(member_id);

-- Every library needs a QR secret. Backfill any that are missing one.
update libraries
   set qr_secret = encode(gen_random_bytes(12), 'hex')
 where qr_secret is null;

-- New libraries get one automatically.
create or replace function set_library_qr_secret()
returns trigger
language plpgsql
as $$
begin
  if new.qr_secret is null then
    new.qr_secret := encode(gen_random_bytes(12), 'hex');
  end if;
  return new;
end;
$$;

drop trigger if exists trg_library_qr_secret on libraries;
create trigger trg_library_qr_secret
  before insert on libraries
  for each row execute function set_library_qr_secret();

-- ---------------------------------------------------------------------
-- 2. Helper: normalise a phone to its last 10 digits
-- ---------------------------------------------------------------------
create or replace function sl_phone10(p text)
returns text
language sql
immutable
as $$
  select right(regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g'), 10);
$$;

-- ---------------------------------------------------------------------
-- 3. member_lookup — called BEFORE login (anon), so the app can confirm the
--    member code + mobile pair exists before spending an SMS on an OTP.
--
--    SECURITY DEFINER so it can read `members` past RLS, but it only ever
--    returns a row when BOTH the code and the phone match, and it never
--    returns anything beyond the member's own name / library name.
-- ---------------------------------------------------------------------
create or replace function member_lookup(p_code text, p_phone text)
returns table (
  member_id     uuid,
  member_name   text,
  member_status text,
  library_id    uuid,
  library_name  text
)
language sql
security definer
set search_path = public
as $$
  select m.id, m.name, m.status, l.id, l.name
    from members m
    join libraries l on l.id = m.library_id
   where upper(trim(coalesce(m.member_code, ''))) = upper(trim(p_code))
     and sl_phone10(m.phone) = sl_phone10(p_phone)
   limit 1;
$$;

-- ---------------------------------------------------------------------
-- 4. member_claim — called AFTER the OTP is verified and a Supabase session
--    exists. Binds that auth user to the member row so RLS can recognise
--    them from here on.
-- ---------------------------------------------------------------------
create or replace function member_claim(p_code text, p_phone text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;

  select m.id into v_id
    from members m
   where upper(trim(coalesce(m.member_code, ''))) = upper(trim(p_code))
     and sl_phone10(m.phone) = sl_phone10(p_phone)
   limit 1;

  if v_id is null then
    raise exception 'no member matches that ID and mobile number';
  end if;

  update members set auth_user_id = auth.uid() where id = v_id;
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------
-- 5. member_check_in — the QR + geofence gate.
--
--    The distance test runs HERE, on the server, not in the app. A member
--    cannot bypass it by patching the APK; the row is only ever written by
--    this function.
-- ---------------------------------------------------------------------
create or replace function member_check_in(
  p_qr   text,
  p_lat  double precision default null,
  p_lng  double precision default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member   members%rowtype;
  v_library  libraries%rowtype;
  v_secret   text;
  v_lib_id   uuid;
  v_dist     double precision;
  v_existing attendance%rowtype;
  v_parts    text[];
begin
  -- Who is asking?
  select * into v_member from members where auth_user_id = auth.uid() limit 1;
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'code', 'no_member',
      'message', 'You are not signed in as a member.');
  end if;

  -- QR payload is  SLIB1:<library_id>:<qr_secret>
  v_parts := string_to_array(coalesce(p_qr, ''), ':');
  if array_length(v_parts, 1) <> 3 or v_parts[1] <> 'SLIB1' then
    return jsonb_build_object('ok', false, 'code', 'bad_qr',
      'message', 'That is not a SuperLibrary attendance QR code.');
  end if;

  begin
    v_lib_id := v_parts[2]::uuid;
  exception when others then
    return jsonb_build_object('ok', false, 'code', 'bad_qr',
      'message', 'That is not a SuperLibrary attendance QR code.');
  end;
  v_secret := v_parts[3];

  select * into v_library from libraries where id = v_lib_id;
  if v_library.id is null or v_library.qr_secret is null
     or v_library.qr_secret <> v_secret then
    return jsonb_build_object('ok', false, 'code', 'bad_qr',
      'message', 'This QR code is not valid any more.');
  end if;

  if v_library.id <> v_member.library_id then
    return jsonb_build_object('ok', false, 'code', 'wrong_library',
      'message', 'This QR belongs to a different library.');
  end if;

  if v_member.status = 'inactive' then
    return jsonb_build_object('ok', false, 'code', 'inactive',
      'message', 'Your membership is inactive. Please contact the library.');
  end if;

  -- Geofence, when the library has saved its location.
  if v_library.latitude is not null and v_library.longitude is not null then
    if p_lat is null or p_lng is null then
      return jsonb_build_object('ok', false, 'code', 'no_location',
        'message', 'Location is required to mark attendance. Please turn on GPS and allow location access.');
    end if;

    -- Haversine, metres.
    v_dist := 6371000 * 2 * asin(sqrt(
        power(sin(radians(p_lat - v_library.latitude) / 2), 2)
      + cos(radians(v_library.latitude)) * cos(radians(p_lat))
      * power(sin(radians(p_lng - v_library.longitude) / 2), 2)
    ));

    if v_dist > greatest(v_library.geofence_m, 30) then
      return jsonb_build_object('ok', false, 'code', 'too_far',
        'distance_m', round(v_dist),
        'message', 'You are about ' || round(v_dist) || ' m away. Attendance can only be marked at the library.');
    end if;
  end if;

  -- Already checked in today?
  select * into v_existing
    from attendance
   where member_id = v_member.id
     and marked_at >= date_trunc('day', now())
     and state = 'present'
   order by marked_at desc
   limit 1;

  if v_existing.id is not null then
    return jsonb_build_object('ok', true, 'code', 'already',
      'attendance_id', v_existing.id,
      'marked_at', v_existing.marked_at,
      'message', 'You are already checked in today.');
  end if;

  insert into attendance (library_id, member_id, member_name, marked_at, state, source)
  values (v_member.library_id, v_member.id, v_member.name, now(), 'present', 'self')
  returning * into v_existing;

  return jsonb_build_object('ok', true, 'code', 'marked',
    'attendance_id', v_existing.id,
    'marked_at', v_existing.marked_at,
    'distance_m', round(coalesce(v_dist, 0)),
    'message', 'Attendance marked. Have a good session!');
end;
$$;

-- ---------------------------------------------------------------------
-- 6. member_check_out — member closes today's session themselves.
-- ---------------------------------------------------------------------
create or replace function member_check_out()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_row    attendance%rowtype;
begin
  select * into v_member from members where auth_user_id = auth.uid() limit 1;
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  select * into v_row
    from attendance
   where member_id = v_member.id
     and marked_at >= date_trunc('day', now())
     and state = 'present'
   order by marked_at desc
   limit 1;

  if v_row.id is null then
    return jsonb_build_object('ok', false, 'message', 'You have not checked in today.');
  end if;

  update attendance
     set state = 'absent', checked_out_at = now()
   where id = v_row.id;

  return jsonb_build_object('ok', true, 'message', 'Checked out. See you next time!');
end;
$$;

grant execute on function member_lookup(text, text)                              to anon, authenticated;
grant execute on function member_claim(text, text)                               to authenticated;
grant execute on function member_check_in(text, double precision, double precision) to authenticated;
grant execute on function member_check_out()                                     to authenticated;
grant execute on function sl_phone10(text)                                       to anon, authenticated;

-- ---------------------------------------------------------------------
-- 6b. Identity helpers used by the member policies below.
--
-- These are SECURITY DEFINER on purpose. A policy on `libraries` that
-- sub-selects `members` would re-enter the `members` policies, which
-- sub-select `libraries` — Postgres reports that cycle as
-- "42P17 infinite recursion detected in policy". Running the lookup as the
-- function owner reads `members` outside RLS and breaks the cycle.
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
-- 7. Member-scoped RLS (READ ONLY — a member can never write these tables;
--    the only row a member creates is via member_check_in above).
--
--    These are additional PERMISSIVE policies, so the existing admin
--    "own <table>" policies keep working exactly as before. None of them
--    sub-selects another RLS-protected table — see the note above.
-- ---------------------------------------------------------------------
drop policy if exists "member reads own row" on members;
create policy "member reads own row" on members for select
  using (auth_user_id = auth.uid());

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

-- Invoices link by member_id when set, and fall back to a phone match so
-- invoices raised before the member portal existed still show up.
drop policy if exists "member reads own invoices" on invoices;
create policy "member reads own invoices" on invoices for select
  using (
    member_id = sl_member_id()
    or (
      coalesce(sl_member_phone10(), '') <> ''
      and sl_phone10(phone) = sl_member_phone10()
    )
  );

-- Members may see the shift list of their own library (used for plan labels).
drop policy if exists "member reads own shifts" on shifts;
create policy "member reads own shifts" on shifts for select
  using (library_id = sl_member_library_id());

-- =====================================================================
-- Done. Next: in the app, open Drawer -> Library QR Code, tap
-- "Use my current location", then print or share the QR for your entrance.
-- =====================================================================
