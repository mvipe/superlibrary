-- =====================================================================
-- SuperLibrary — v7 fixes (run AFTER every earlier script, incl. v6)
--
--   Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
--   Additive and safe to re-run.
--
--   1. Attendance "today" now starts at midnight IST (was 05:30 AM IST)
--   2. Library logo                     — libraries.logo_url
--   3. Student self-join                — libraries.join_code + RPCs
--   4. Students buy their own seat      — seat_orders + seat map RPC
--      (paid online into the OWNER's Razorpay, verified on the server)
--   5. Owner subscription               — subscription_payments, and the
--      plan can no longer be switched on from the app without a verified
--      payment (server-side guard)
--   6. Members' stored due amount re-synced with their unpaid fees
--   7. Receipt times saved 5h30m late by older app versions corrected
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1. Indian-time day boundaries
-- ---------------------------------------------------------------------
create or replace function sl_ist_today()
returns date
language sql
stable
as $$ select (now() at time zone 'Asia/Kolkata')::date $$;

create or replace function sl_ist_day_start()
returns timestamptz
language sql
stable
as $$ select (date_trunc('day', now() at time zone 'Asia/Kolkata')) at time zone 'Asia/Kolkata' $$;

grant execute on function sl_ist_today()     to anon, authenticated;
grant execute on function sl_ist_day_start() to anon, authenticated;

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
     and marked_at >= sl_ist_day_start()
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
     and marked_at >= sl_ist_day_start()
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
  v_date   date := coalesce(p_date, sl_ist_today());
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
  v_date   date := coalesce(p_date, sl_ist_today());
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

grant execute on function member_check_in(text, double precision, double precision, uuid) to authenticated;
grant execute on function member_check_out(uuid)                                          to authenticated;
grant execute on function member_reserve_seat(date, uuid)                                 to authenticated;
grant execute on function member_release_seat(date, uuid)                                 to authenticated;

-- ---------------------------------------------------------------------
-- 2. Library logo
-- ---------------------------------------------------------------------
alter table libraries add column if not exists logo_url text;

-- ---------------------------------------------------------------------
-- 3. Student self-join
--
-- Every library gets a short public join code (shown on the owner's
-- "Library QR Code" screen). A new student enters it on the login screen,
-- verifies their mobile by OTP and becomes a member — no visit needed.
-- ---------------------------------------------------------------------
alter table libraries add column if not exists join_code text;

create or replace function sl_new_join_code()
returns text
language plpgsql
as $$
declare
  v_code text;
begin
  loop
    v_code := upper(substr(translate(encode(gen_random_bytes(8), 'base64'), '+/=0O1Il', ''), 1, 6));
    exit when length(v_code) = 6
          and not exists (select 1 from libraries where join_code = v_code);
  end loop;
  return v_code;
end;
$$;

update libraries set join_code = sl_new_join_code() where join_code is null;
create unique index if not exists idx_libraries_join_code on libraries(join_code);

create or replace function set_library_join_code()
returns trigger
language plpgsql
as $$
begin
  if new.join_code is null then
    new.join_code := sl_new_join_code();
  end if;
  return new;
end;
$$;

drop trigger if exists trg_library_join_code on libraries;
create trigger trg_library_join_code
  before insert on libraries
  for each row execute function set_library_join_code();

-- anon: check a join code before an OTP is spent
create or replace function library_by_join_code(p_code text)
returns table (library_id uuid, library_name text, address text, logo_url text)
language sql
stable
security definer
set search_path = public
as $$
  select l.id, l.name, l.address, l.logo_url
    from libraries l
   where l.join_code = upper(trim(p_code))
   limit 1;
$$;

-- authenticated (after OTP): create — or re-use — the member row
create or replace function member_self_join(p_code text, p_name text, p_phone text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_lib    libraries%rowtype;
  v_member members%rowtype;
  v_email  text := coalesce(auth.jwt() ->> 'email', '');
  v_digits text := right(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'), 10);
  v_next   int;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'message', 'Please verify your mobile number first.');
  end if;
  -- the member login e-mail is built from the OTP-verified phone, so this
  -- stops anyone joining with somebody else's number
  if length(v_digits) <> 10 or position(v_digits in v_email) = 0 then
    return jsonb_build_object('ok', false, 'message', 'This mobile number is not the one you verified.');
  end if;
  if length(trim(coalesce(p_name, ''))) < 2 then
    return jsonb_build_object('ok', false, 'message', 'Please enter your full name.');
  end if;

  select * into v_lib from libraries where join_code = upper(trim(p_code));
  if v_lib.id is null then
    return jsonb_build_object('ok', false, 'message', 'No library has that join code.');
  end if;

  select * into v_member
    from members
   where library_id = v_lib.id and sl_phone10(phone) = v_digits
   limit 1;

  if v_member.id is null then
    select coalesce(max(nullif(regexp_replace(member_code, '[^0-9]', '', 'g'), '')::bigint), 0) + 1
      into v_next
      from members where library_id = v_lib.id;

    insert into members (library_id, member_code, name, email, phone, status,
                         joined_at, auth_user_id, remark)
    values (v_lib.id, v_next::text, trim(p_name), '', '+91 ' || v_digits, 'inactive',
            now(), auth.uid(), 'Joined from the app')
    returning * into v_member;
  else
    update members set auth_user_id = auth.uid() where id = v_member.id
    returning * into v_member;
  end if;

  return jsonb_build_object('ok', true,
    'member_id', v_member.id, 'member_code', v_member.member_code,
    'member_name', v_member.name, 'library_id', v_lib.id,
    'library_name', v_lib.name);
end;
$$;

grant execute on function library_by_join_code(text)            to anon, authenticated;
grant execute on function member_self_join(text, text, text)     to authenticated;

-- ---------------------------------------------------------------------
-- 4. Students buy their own seat
-- ---------------------------------------------------------------------
-- The owner's Razorpay KEY SECRET. Needed so the server can create the
-- order and verify the payment signature. RLS is on with NO policies, so
-- no app user can ever read it back — only the Edge Function (service
-- role) can.
create table if not exists library_payment_secrets (
  library_id  uuid primary key references libraries(id) on delete cascade,
  key_secret  text not null,
  updated_at  timestamptz default now()
);
alter table library_payment_secrets enable row level security;

create or replace function set_razorpay_secret(p_library_id uuid, p_secret text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from libraries where id = p_library_id and owner_id = auth.uid()) then
    return jsonb_build_object('ok', false, 'message', 'Only the library owner can do this.');
  end if;
  if coalesce(trim(p_secret), '') = '' then
    delete from library_payment_secrets where library_id = p_library_id;
    return jsonb_build_object('ok', true, 'message', 'Key secret removed.');
  end if;
  insert into library_payment_secrets (library_id, key_secret, updated_at)
  values (p_library_id, trim(p_secret), now())
  on conflict (library_id) do update set key_secret = excluded.key_secret, updated_at = now();
  return jsonb_build_object('ok', true, 'message', 'Key secret saved.');
end;
$$;

-- true when this library can take online payments end-to-end
create or replace function library_online_payments(p_library_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
      from libraries l
      join library_payment_secrets s on s.library_id = l.id
     where l.id = p_library_id
       and coalesce(l.razorpay_key_id, '') like 'rzp\_%');
$$;

grant execute on function set_razorpay_secret(uuid, text)  to authenticated;
grant execute on function library_online_payments(uuid)    to authenticated;

create table if not exists seat_orders (
  id              uuid primary key default gen_random_uuid(),
  library_id      uuid references libraries(id) on delete cascade,
  member_id       uuid references members(id) on delete cascade,
  member_name     text,
  seat_no         int,
  shifts          text[] not null default '{}',
  months          int not null default 1,
  amount          numeric(10,2) not null,
  rzp_order_id    text unique,
  rzp_payment_id  text,
  status          text not null default 'created'
                  check (status in ('created','paid','paid_seat_taken','failed')),
  created_at      timestamptz default now(),
  paid_at         timestamptz
);
create index if not exists idx_seat_orders_lib on seat_orders(library_id, created_at desc);
alter table seat_orders enable row level security;

drop policy if exists "owner reads seat orders" on seat_orders;
create policy "owner reads seat orders" on seat_orders for select
  using (sl_can_access(library_id));
drop policy if exists "member reads own seat orders" on seat_orders;
create policy "member reads own seat orders" on seat_orders for select
  using (member_id in (select sl_member_ids()));

-- Who holds [p_seat] in a slot that clashes with any of [p_shifts]?
-- "Full Day" clashes with every slot; two different timed slots share.
create or replace function sl_seat_holder(
  p_library uuid, p_seat int, p_shifts text[], p_except_member uuid default null)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select sa.member_name || ' (' || sa.shift || ')'
    from seat_allotments sa
   where sa.library_id = p_library
     and sa.seat_no = p_seat
     and (p_except_member is null or sa.member_id <> p_except_member)
     and (sa.shift = any(p_shifts) or sa.shift = 'Full Day' or 'Full Day' = any(p_shifts))
   limit 1;
$$;

-- Everything the "Buy seat" screen needs, without exposing other
-- members' names.
create or replace function member_seat_map(p_member_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_lib    libraries%rowtype;
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;
  select * into v_lib from libraries where id = v_member.library_id;

  return jsonb_build_object(
    'ok', true,
    'total_seats', coalesce(v_lib.total_seats, 0),
    'seat_limit',
      case
        when v_lib.plan = 'professional' then 150
        when v_lib.plan = 'business' then -1
        else 50
      end,
    'online', library_online_payments(v_lib.id),
    'shifts', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', s.id, 'name', s.name, 'start_time', s.start_time,
                 'end_time', s.end_time, 'fee', s.fee) order by s.fee, s.name)
          from shifts s where s.library_id = v_lib.id), '[]'::jsonb),
    'taken', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'seat_no', sa.seat_no, 'shift', sa.shift,
                 'mine', sa.member_id = v_member.id))
          from seat_allotments sa where sa.library_id = v_lib.id), '[]'::jsonb),
    'floors', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'name', f.name, 'seat_from', f.seat_from, 'seat_to', f.seat_to)
                 order by f.sort_order, f.seat_from)
          from floors f where f.library_id = v_lib.id), '[]'::jsonb)
  );
end;
$$;
grant execute on function member_seat_map(uuid) to authenticated;

-- Called ONLY by the Edge Function after the Razorpay signature checked
-- out. Books the seat, extends the membership and records the fee.
create or replace function sl_complete_seat_order(p_order_id text, p_payment_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_o      seat_orders%rowtype;
  v_m      members%rowtype;
  v_holder text;
  v_start  timestamptz;
  v_end    timestamptz;
  v_shifts text[];
  v_s      text;
begin
  select * into v_o from seat_orders where rzp_order_id = p_order_id for update;
  if v_o.id is null then
    return jsonb_build_object('ok', false, 'message', 'Order not found.');
  end if;
  if v_o.status <> 'created' then
    return jsonb_build_object('ok', true, 'status', v_o.status, 'message', 'Already processed.');
  end if;

  select * into v_m from members where id = v_o.member_id for update;

  -- a "Full Day" booking covers every slot on its own
  v_shifts := case when 'Full Day' = any(v_o.shifts) then array['Full Day'] else v_o.shifts end;

  v_start := greatest(now(), coalesce(v_m.expires_at, now()));
  v_end   := v_start + make_interval(months => v_o.months);

  update members
     set plan        = array_to_string(v_o.shifts, ' + '),
         status      = 'active',
         start_date  = v_start,
         expires_at  = v_end,
         bill_date   = now(),
         payment_method = 'Razorpay'
   where id = v_m.id;

  insert into payments (library_id, member_id, member_name, member_code, type,
                        amount, status, method, paid_at)
  values (v_o.library_id, v_m.id, v_m.name, v_m.member_code, 'membership',
          v_o.amount, 'paid', 'razorpay', now());

  v_holder := case when v_o.seat_no is null then null
                   else sl_seat_holder(v_o.library_id, v_o.seat_no, v_shifts, v_m.id) end;

  if v_o.seat_no is not null and v_holder is null then
    delete from seat_allotments where member_id = v_m.id;
    foreach v_s in array v_shifts loop
      insert into seat_allotments (library_id, seat_no, shift, member_id, member_name)
      values (v_o.library_id, v_o.seat_no, v_s, v_m.id, v_m.name);
    end loop;
    update members set seat_no = v_o.seat_no::text where id = v_m.id;
  end if;

  update seat_orders
     set status = case when v_o.seat_no is not null and v_holder is not null
                       then 'paid_seat_taken' else 'paid' end,
         rzp_payment_id = p_payment_id,
         paid_at = now()
   where id = v_o.id;

  return jsonb_build_object('ok', true,
    'status', case when v_o.seat_no is not null and v_holder is not null then 'paid_seat_taken' else 'paid' end,
    'seat_no', v_o.seat_no, 'expires_at', v_end,
    'message', case when v_o.seat_no is not null and v_holder is not null
                    then 'Payment received. Seat ' || v_o.seat_no || ' was taken a moment ago — the library will give you another seat.'
                    else 'Payment received. Your seat is booked till ' || to_char(v_end at time zone 'Asia/Kolkata', 'DD Mon YYYY') || '.' end);
end;
$$;
revoke all on function sl_complete_seat_order(text, text) from public, anon, authenticated;
grant execute on function sl_complete_seat_order(text, text) to service_role;

-- ---------------------------------------------------------------------
-- 5. Owner subscription — only a verified payment can change the plan
-- ---------------------------------------------------------------------
create table if not exists subscription_payments (
  id              uuid primary key default gen_random_uuid(),
  library_id      uuid references libraries(id) on delete cascade,
  plan            text not null,
  cycle           text not null,
  months          int not null,
  amount          numeric(10,2) not null,
  rzp_order_id    text unique,
  rzp_payment_id  text,
  status          text not null default 'created'
                  check (status in ('created','paid','failed')),
  created_at      timestamptz default now(),
  paid_at         timestamptz
);
create index if not exists idx_subpay_lib on subscription_payments(library_id, created_at desc);
alter table subscription_payments enable row level security;
drop policy if exists "owner reads subscription payments" on subscription_payments;
create policy "owner reads subscription payments" on subscription_payments for select
  using (library_id in (select id from libraries where owner_id = auth.uid()));

-- App users (anon / authenticated) can never set plan or plan expiry
-- themselves. A new library always starts on the 14-day trial; on update
-- the old values are silently kept. The Edge Function, the admin panel
-- (service role) and the SQL editor are not affected.
create or replace function sl_guard_library_plan()
returns trigger
language plpgsql
as $$
begin
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'INSERT' then
      new.plan := 'trial';
      new.plan_expires_at := now() + interval '14 days';
    else
      new.plan := old.plan;
      new.plan_expires_at := old.plan_expires_at;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_library_plan on libraries;
create trigger trg_guard_library_plan
  before insert or update on libraries
  for each row execute function sl_guard_library_plan();

-- ---------------------------------------------------------------------
-- 6. members.due_amount had drifted (older app versions reset it to the
--    full plan price whenever a member was edited). Unpaid payments are
--    the real record — make the stored due match them.
-- ---------------------------------------------------------------------
update members m
   set due_amount = coalesce(o.owed, 0)
  from (select mm.id,
               (select sum(p.amount) from payments p
                 where p.member_id = mm.id and p.status <> 'paid') owed
          from members mm) o
 where o.id = m.id
   and coalesce(m.due_amount, 0) >= 0          -- negative = advance credit, keep it
   and abs(coalesce(m.due_amount, 0) - coalesce(o.owed, 0)) > 0.5;

-- ---------------------------------------------------------------------
-- 7. Older app versions saved the phone's clock time as if it were UTC,
--    so receipts made in the app showed a time 5h30m late. Fix those rows
--    (recognised by a paid time exactly ~5h30m after the row was created,
--    or a paid time in the future). Safe to re-run.
-- ---------------------------------------------------------------------
update payments
   set paid_at = paid_at - interval '5 hours 30 minutes'
 where paid_at is not null
   and (   (paid_at - created_at) between interval '5 hours 29 minutes' and interval '5 hours 31 minutes'
        or paid_at > now() + interval '1 minute');

-- Done.
