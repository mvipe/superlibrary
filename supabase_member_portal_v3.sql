-- =====================================================================
-- SuperLibrary — Member Portal, part 3
--
-- Run AFTER supabase_member_portal.sql and _v2.sql, in:
--   Supabase Dashboard -> SQL Editor -> New query -> Run
--
-- Additive and safe to re-run. Adds:
--   1. libraries.timings / about          — the member's "About your library"
--   2. floors + floor shifts              — Floor Management
--   3. member_slides                      — the banner members see on Home
--   4. payment_requests                   — "I want to pay my dues"
--   5. seat_reservations                  — a member holding their seat
--   6. RPCs the member app calls, and the RLS that keeps each member to
--      their own rows
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Library details members can see
-- ---------------------------------------------------------------------
alter table libraries add column if not exists timings text;
alter table libraries add column if not exists about   text;

-- ---------------------------------------------------------------------
-- 2. Floors
--
-- A floor owns a contiguous range of seat numbers, its own capacity, and
-- the shifts that run on it. Seat -> floor is derived from the range, so
-- nothing about existing seat allotments has to change.
-- ---------------------------------------------------------------------
create table if not exists floors (
  id           uuid primary key default gen_random_uuid(),
  library_id   uuid references libraries(id) on delete cascade,
  name         text not null,
  seat_from    int  not null default 1,
  seat_to      int  not null default 1,
  shifts       text[] not null default '{}',
  note         text,
  sort_order   int  not null default 0,
  created_at   timestamptz default now()
);
create index if not exists idx_floors_library on floors(library_id);

-- ---------------------------------------------------------------------
-- 3. Slides shown on the member's home screen
-- ---------------------------------------------------------------------
create table if not exists member_slides (
  id           uuid primary key default gen_random_uuid(),
  library_id   uuid references libraries(id) on delete cascade,
  image_url    text not null,
  title        text,
  subtitle     text,
  link_url     text,
  active       boolean not null default true,
  sort_order   int not null default 0,
  created_at   timestamptz default now()
);
create index if not exists idx_slides_library on member_slides(library_id);

-- ---------------------------------------------------------------------
-- 4. Payment requests — a member telling the library they want to pay.
--    No money moves through the app; this is an intent the admin acts on.
-- ---------------------------------------------------------------------
create table if not exists payment_requests (
  id           uuid primary key default gen_random_uuid(),
  library_id   uuid references libraries(id) on delete cascade,
  member_id    uuid references members(id) on delete cascade,
  member_name  text,
  member_code  text,
  amount       numeric(10,2) not null default 0,
  method       text not null default 'cash',
  note         text,
  status       text not null default 'pending'
               check (status in ('pending','collected','cancelled')),
  created_at   timestamptz default now(),
  settled_at   timestamptz
);
create index if not exists idx_payreq_library on payment_requests(library_id, status);
create index if not exists idx_payreq_member  on payment_requests(member_id);

-- ---------------------------------------------------------------------
-- 5. Seat reservations — a member holding their allotted seat for a day
-- ---------------------------------------------------------------------
create table if not exists seat_reservations (
  id           uuid primary key default gen_random_uuid(),
  library_id   uuid references libraries(id) on delete cascade,
  member_id    uuid references members(id) on delete cascade,
  member_name  text,
  seat_no      text not null,
  shift        text,
  for_date     date not null default current_date,
  status       text not null default 'held'
               check (status in ('held','released')),
  created_at   timestamptz default now()
);
create unique index if not exists idx_seatres_unique
  on seat_reservations(library_id, seat_no, coalesce(shift, ''), for_date)
  where status = 'held';
create index if not exists idx_seatres_member on seat_reservations(member_id, for_date);

-- =====================================================================
-- Row level security
-- =====================================================================
alter table floors            enable row level security;
alter table member_slides     enable row level security;
alter table payment_requests  enable row level security;
alter table seat_reservations enable row level security;

-- --- admin (library owner) owns everything under their library --------
drop policy if exists "own floors" on floors;
create policy "own floors" on floors for all
  using (library_id in (select id from libraries where owner_id = auth.uid()))
  with check (library_id in (select id from libraries where owner_id = auth.uid()));

drop policy if exists "own slides" on member_slides;
create policy "own slides" on member_slides for all
  using (library_id in (select id from libraries where owner_id = auth.uid()))
  with check (library_id in (select id from libraries where owner_id = auth.uid()));

drop policy if exists "own payreq" on payment_requests;
create policy "own payreq" on payment_requests for all
  using (library_id in (select id from libraries where owner_id = auth.uid()))
  with check (library_id in (select id from libraries where owner_id = auth.uid()));

drop policy if exists "own seatres" on seat_reservations;
create policy "own seatres" on seat_reservations for all
  using (library_id in (select id from libraries where owner_id = auth.uid()))
  with check (library_id in (select id from libraries where owner_id = auth.uid()));

-- --- member: read only, and only what concerns them -------------------
drop policy if exists "member reads floors" on floors;
create policy "member reads floors" on floors for select
  using (library_id = sl_member_library_id());

drop policy if exists "member reads slides" on member_slides;
create policy "member reads slides" on member_slides for select
  using (active and library_id = sl_member_library_id());

drop policy if exists "member reads own payreq" on payment_requests;
create policy "member reads own payreq" on payment_requests for select
  using (member_id = sl_member_id());

drop policy if exists "member reads own seatres" on seat_reservations;
create policy "member reads own seatres" on seat_reservations for select
  using (member_id = sl_member_id());

-- Members never INSERT directly; the two functions below do it for them,
-- after re-checking who they are and what they are allowed to ask for.

-- =====================================================================
-- 6. Member RPCs
-- =====================================================================

-- ---- "I want to pay my dues" ----------------------------------------
create or replace function member_request_payment(
  p_amount numeric default null,
  p_method text default 'cash',
  p_note   text default null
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
  select * into v_member from members where auth_user_id = auth.uid() limit 1;
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  -- One open request at a time, so the admin's inbox cannot be flooded.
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

-- ---- "Hold my seat for today" ---------------------------------------
create or replace function member_reserve_seat(p_date date default null)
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
  select * into v_member from members where auth_user_id = auth.uid() limit 1;
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  if v_member.status <> 'active' then
    return jsonb_build_object('ok', false, 'code', 'inactive',
      'message', 'Your membership is not active. Please contact the library.');
  end if;

  -- The seat the library allotted them wins; fall back to members.seat_no.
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

  -- Already held by this member?
  select * into v_row
    from seat_reservations
   where member_id = v_member.id and for_date = v_date and status = 'held'
   limit 1;
  if v_row.id is not null then
    return jsonb_build_object('ok', true, 'code', 'already', 'seat_no', v_row.seat_no,
      'message', 'Seat ' || v_row.seat_no || ' is already held for you.');
  end if;

  -- Held by somebody else?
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

-- ---- "Release it again" ----------------------------------------------
create or replace function member_release_seat(p_date date default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_date   date := coalesce(p_date, current_date);
begin
  select * into v_member from members where auth_user_id = auth.uid() limit 1;
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'message', 'You are not signed in as a member.');
  end if;

  update seat_reservations
     set status = 'released'
   where member_id = v_member.id and for_date = v_date and status = 'held';

  return jsonb_build_object('ok', true, 'message', 'Seat released.');
end;
$$;

grant execute on function member_request_payment(numeric, text, text) to authenticated;
grant execute on function member_reserve_seat(date)                   to authenticated;
grant execute on function member_release_seat(date)                   to authenticated;

-- =====================================================================
-- Done.
--   Admin: Drawer -> Floor Management, Member Slides, Member Requests,
--          Today (follow-ups / birthdays / anniversaries)
--   Member: slides on Home, Hold my seat, Request to pay, About the library
-- =====================================================================
