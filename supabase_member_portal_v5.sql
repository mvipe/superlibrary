-- =====================================================================
-- SuperLibrary — Member Portal, part 5
--
-- Run AFTER parts 1-4 and the RLS fix, in:
--   Supabase Dashboard -> SQL Editor -> New query -> Run
-- Additive and safe to re-run.
--
-- ONE PHONE, MANY LIBRARIES
--   A student can be a member of more than one library on SuperLibrary
--   with the same mobile number. Until now every helper and every RPC took
--   "the" member row with `limit 1`, which quietly picked one at random.
--   This script makes the whole member side multi-membership aware:
--
--     * the RLS helpers return a SET of ids, so a member can read their
--       own rows across every library they belong to
--     * member_claim_all() binds all of them to the signed-in user
--     * member_memberships() lists them for the switcher in the app
--     * every member RPC now takes p_member_id, so the app says which
--       membership it is acting for
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Set-returning identity helpers
--
-- Still SECURITY DEFINER, for the same reason as before: they read
-- `members` outside RLS so the policies can never recurse.
-- ---------------------------------------------------------------------
create or replace function sl_member_ids()
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select id from members where auth_user_id = auth.uid();
$$;

create or replace function sl_member_library_ids()
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select library_id from members where auth_user_id = auth.uid();
$$;

create or replace function sl_member_phones10()
returns setof text
language sql
stable
security definer
set search_path = public
as $$
  select right(regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g'), 10)
    from members
   where auth_user_id = auth.uid()
     and coalesce(phone, '') <> '';
$$;

-- resolves which membership an RPC should act on ---------------------
create or replace function sl_resolve_member(p_member_id uuid default null)
returns members
language sql
stable
security definer
set search_path = public
as $$
  select *
    from members
   where auth_user_id = auth.uid()
     and (p_member_id is null or id = p_member_id)
   limit 1;
$$;

grant execute on function sl_member_ids()          to authenticated;
grant execute on function sl_member_library_ids()  to authenticated;
grant execute on function sl_member_phones10()     to authenticated;
grant execute on function sl_resolve_member(uuid)  to authenticated;

-- ---------------------------------------------------------------------
-- 2. Policies, widened from "the" membership to "any of mine"
-- ---------------------------------------------------------------------
drop policy if exists "member reads own row" on members;
create policy "member reads own row" on members for select
  using (auth_user_id = auth.uid());

drop policy if exists "member reads own library" on libraries;
create policy "member reads own library" on libraries for select
  using (id in (select sl_member_library_ids()));

drop policy if exists "member reads own attendance" on attendance;
create policy "member reads own attendance" on attendance for select
  using (member_id in (select sl_member_ids()));

drop policy if exists "member reads own txns" on transactions;
create policy "member reads own txns" on transactions for select
  using (member_id in (select sl_member_ids()));

drop policy if exists "member reads own payments" on payments;
create policy "member reads own payments" on payments for select
  using (member_id in (select sl_member_ids()));

drop policy if exists "member reads own invoices" on invoices;
create policy "member reads own invoices" on invoices for select
  using (
    member_id in (select sl_member_ids())
    or sl_phone10(phone) in (select sl_member_phones10())
  );

drop policy if exists "member reads own shifts" on shifts;
create policy "member reads own shifts" on shifts for select
  using (library_id in (select sl_member_library_ids()));

drop policy if exists "member reads own seat" on seat_allotments;
create policy "member reads own seat" on seat_allotments for select
  using (member_id in (select sl_member_ids()));

do $$
begin
  if to_regclass('public.floors') is not null then
    execute 'drop policy if exists "member reads floors" on floors';
    execute 'create policy "member reads floors" on floors for select
               using (library_id in (select sl_member_library_ids()))';
  end if;
  if to_regclass('public.member_slides') is not null then
    execute 'drop policy if exists "member reads slides" on member_slides';
    execute 'create policy "member reads slides" on member_slides for select
               using (active and library_id in (select sl_member_library_ids()))';
  end if;
  if to_regclass('public.payment_requests') is not null then
    execute 'drop policy if exists "member reads own payreq" on payment_requests';
    execute 'create policy "member reads own payreq" on payment_requests for select
               using (member_id in (select sl_member_ids()))';
  end if;
  if to_regclass('public.seat_reservations') is not null then
    execute 'drop policy if exists "member reads own seatres" on seat_reservations';
    execute 'create policy "member reads own seatres" on seat_reservations for select
               using (member_id in (select sl_member_ids()))';
  end if;
end
$$;

-- ---------------------------------------------------------------------
-- 3. Claim every membership on this phone, and list them
-- ---------------------------------------------------------------------
create or replace function member_claim_all(p_phone text)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;

  -- The phone was just proved by OTP, so every member row carrying it
  -- belongs to this person.
  update members
     set auth_user_id = auth.uid()
   where sl_phone10(phone) = sl_phone10(p_phone);

  get diagnostics v_count = row_count;

  if v_count = 0 then
    raise exception 'no membership found for that mobile number';
  end if;

  return v_count;
end;
$$;

create or replace function member_memberships()
returns table (
  member_id     uuid,
  member_code   text,
  member_name   text,
  member_status text,
  library_id    uuid,
  library_name  text,
  due_amount    numeric,
  expires_at    timestamptz,
  plan          text
)
language sql
stable
security definer
set search_path = public
as $$
  select m.id, m.member_code, m.name, m.status,
         l.id, l.name, coalesce(m.due_amount, 0), m.expires_at, m.plan
    from members m
    join libraries l on l.id = m.library_id
   where m.auth_user_id = auth.uid()
   order by l.name;
$$;

grant execute on function member_claim_all(text) to authenticated;
grant execute on function member_memberships()   to authenticated;

-- ---------------------------------------------------------------------
-- 4. Every member RPC now says WHICH membership it means.
--    The old signatures are dropped first, otherwise PostgREST sees two
--    candidates and refuses the call as ambiguous.
-- ---------------------------------------------------------------------
drop function if exists member_check_in(text, double precision, double precision);
drop function if exists member_check_out();
drop function if exists member_reserve_seat(date);
drop function if exists member_release_seat(date);
drop function if exists member_request_payment(numeric, text, text);
drop function if exists member_account_summary();

-- ---- check in --------------------------------------------------------
create or replace function member_check_in(
  p_qr        text,
  p_lat       double precision default null,
  p_lng       double precision default null,
  p_member_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member   members%rowtype;
  v_library  libraries%rowtype;
  v_lib_id   uuid;
  v_dist     double precision;
  v_existing attendance%rowtype;
  v_parts    text[];
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'code', 'no_member',
      'message', 'You are not signed in as a member.');
  end if;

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

  select * into v_library from libraries where id = v_lib_id;
  if v_library.id is null or coalesce(v_library.qr_secret, '') <> v_parts[3] then
    return jsonb_build_object('ok', false, 'code', 'bad_qr',
      'message', 'This QR code is not valid any more.');
  end if;

  -- Scanned a library the member does belong to, just not the one they are
  -- currently viewing? Switch to that membership rather than refusing.
  if v_library.id <> v_member.library_id then
    select * into v_member
      from members
     where auth_user_id = auth.uid() and library_id = v_library.id
     limit 1;
    if v_member.id is null then
      return jsonb_build_object('ok', false, 'code', 'wrong_library',
        'message', 'You are not a member of this library.');
    end if;
  end if;

  if v_member.status = 'inactive' then
    return jsonb_build_object('ok', false, 'code', 'inactive',
      'message', 'Your membership is inactive. Please contact the library.');
  end if;

  if v_library.latitude is not null and v_library.longitude is not null then
    if p_lat is null or p_lng is null then
      return jsonb_build_object('ok', false, 'code', 'no_location',
        'message', 'Location is required to mark attendance. Please turn on GPS and allow location access.');
    end if;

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

  select * into v_existing
    from attendance
   where member_id = v_member.id
     and marked_at >= date_trunc('day', now())
     and state = 'present'
   order by marked_at desc
   limit 1;

  if v_existing.id is not null then
    return jsonb_build_object('ok', true, 'code', 'already',
      'attendance_id', v_existing.id, 'marked_at', v_existing.marked_at,
      'member_id', v_member.id,
      'message', 'You are already checked in today.');
  end if;

  insert into attendance (library_id, member_id, member_name, marked_at, state, source)
  values (v_member.library_id, v_member.id, v_member.name, now(), 'present', 'self')
  returning * into v_existing;

  return jsonb_build_object('ok', true, 'code', 'marked',
    'attendance_id', v_existing.id, 'marked_at', v_existing.marked_at,
    'member_id', v_member.id,
    'distance_m', round(coalesce(v_dist, 0)),
    'message', 'Attendance marked. Have a good session!');
end;
$$;

-- ---- check out -------------------------------------------------------
create or replace function member_check_out(p_member_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_row    attendance%rowtype;
begin
  v_member := sl_resolve_member(p_member_id);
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

  update attendance set state = 'absent', checked_out_at = now()
   where id = v_row.id;

  return jsonb_build_object('ok', true, 'message', 'Checked out. See you next time!');
end;
$$;

-- ---- account summary -------------------------------------------------
create or replace function member_account_summary(p_member_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member  members%rowtype;
  v_paid    numeric := 0;
  v_pending numeric := 0;
  v_fine    numeric := 0;
  v_count   int     := 0;
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object('ok', false);
  end if;

  select coalesce(sum(amount), 0) into v_paid
    from payments where member_id = v_member.id and status = 'paid';
  select coalesce(sum(amount), 0) into v_pending
    from payments where member_id = v_member.id and status <> 'paid';
  select coalesce(sum(amount), 0) into v_fine
    from payments where member_id = v_member.id and type = 'fine';
  select count(*) into v_count
    from invoices
   where member_id = v_member.id
      or sl_phone10(phone) = sl_phone10(v_member.phone);

  return jsonb_build_object(
    'ok', true, 'paid', v_paid, 'pending', v_pending, 'fines', v_fine,
    'due', coalesce(v_member.due_amount, 0), 'invoice_count', v_count);
end;
$$;

-- ---- seat hold -------------------------------------------------------
create or replace function member_reserve_seat(
  p_date      date default null,
  p_member_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_seat   text;
  v_shift  text;
  v_date   date := coalesce(p_date, current_date);
  v_row    seat_reservations%rowtype;
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  if v_member.status <> 'active' then
    return jsonb_build_object('ok', false, 'code', 'inactive',
      'message', 'Your membership is not active. Please contact the library.');
  end if;

  select sa.seat_no::text, sa.shift into v_seat, v_shift
    from seat_allotments sa
   where sa.member_id = v_member.id
   limit 1;

  if v_seat is null then
    v_seat := nullif(trim(coalesce(v_member.seat_no, '')), '');
  end if;

  if v_seat is null then
    return jsonb_build_object('ok', false, 'code', 'no_seat',
      'message', 'No seat is allotted to you yet. Please ask the library to allot one.');
  end if;

  select * into v_row
    from seat_reservations
   where member_id = v_member.id and for_date = v_date and status = 'held'
   limit 1;
  if v_row.id is not null then
    return jsonb_build_object('ok', true, 'code', 'already', 'seat_no', v_row.seat_no,
      'message', 'Seat ' || v_row.seat_no || ' is already held for you.');
  end if;

  if exists (
      select 1 from seat_reservations
       where library_id = v_member.library_id
         and seat_no = v_seat
         and coalesce(shift, '') = coalesce(v_shift, '')
         and for_date = v_date
         and status = 'held') then
    return jsonb_build_object('ok', false, 'code', 'taken',
      'message', 'Seat ' || v_seat || ' is already held for that day.');
  end if;

  insert into seat_reservations
    (library_id, member_id, member_name, seat_no, shift, for_date)
  values
    (v_member.library_id, v_member.id, v_member.name, v_seat, v_shift, v_date)
  returning * into v_row;

  return jsonb_build_object('ok', true, 'code', 'held', 'seat_no', v_row.seat_no,
    'message', 'Seat ' || v_row.seat_no || ' is held for you.');
end;
$$;

create or replace function member_release_seat(
  p_date      date default null,
  p_member_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_date   date := coalesce(p_date, current_date);
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  update seat_reservations set status = 'released'
   where member_id = v_member.id and for_date = v_date and status = 'held';

  return jsonb_build_object('ok', true, 'message', 'Seat released.');
end;
$$;

-- ---- payment request -------------------------------------------------
create or replace function member_request_payment(
  p_amount    numeric default null,
  p_method    text default 'cash',
  p_note      text default null,
  p_member_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_open   int;
  v_amount numeric;
  v_row    payment_requests%rowtype;
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  select count(*) into v_open
    from payment_requests
   where member_id = v_member.id and status = 'pending';
  if v_open > 0 then
    return jsonb_build_object('ok', false, 'code', 'already',
      'message', 'You already have a payment request waiting with the library.');
  end if;

  v_amount := coalesce(p_amount, v_member.due_amount, 0);
  if v_amount <= 0 then
    return jsonb_build_object('ok', false, 'code', 'no_due',
      'message', 'You have no dues to pay right now.');
  end if;

  insert into payment_requests
    (library_id, member_id, member_name, member_code, amount, method, note)
  values
    (v_member.library_id, v_member.id, v_member.name, v_member.member_code,
     v_amount, coalesce(p_method, 'cash'), p_note)
  returning * into v_row;

  return jsonb_build_object('ok', true, 'id', v_row.id, 'amount', v_row.amount,
    'message', 'Request sent. The library will collect ' || v_amount || ' from you.');
end;
$$;

grant execute on function member_check_in(text, double precision, double precision, uuid) to authenticated;
grant execute on function member_check_out(uuid)                                          to authenticated;
grant execute on function member_account_summary(uuid)                                    to authenticated;
grant execute on function member_reserve_seat(date, uuid)                                 to authenticated;
grant execute on function member_release_seat(date, uuid)                                 to authenticated;
grant execute on function member_request_payment(numeric, text, text, uuid)               to authenticated;
