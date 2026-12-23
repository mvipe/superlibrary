-- =====================================================================
-- SuperLibrary — v13 attendance fixes
--   Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
--   Run after v7. Safe to re-run, and works whether or not v12 was run.
--
--   1. Allows the Leave and Checked Out statuses
--   2. A member marked Absent / Leave who then checks in becomes Present
--   3. Check-out uses the Indian day, so check-ins before 5:30 AM work
-- =====================================================================

alter table attendance add column if not exists checked_out_at timestamptz;

alter table attendance drop constraint if exists attendance_state_check;

-- Older versions saved a check-out as 'absent' plus a check-out time.
-- Real absences have no check-out time and are left alone.
update attendance
   set state = 'checked_out'
 where state = 'absent'
   and checked_out_at is not null;

alter table attendance
  add constraint attendance_state_check
  check (state in ('present', 'absent', 'leave', 'checked_out', 'pending'));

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

  -- Marked Absent or Leave earlier today, but they came: that row becomes
  -- the check-in, so the member is never both on leave and present.
  update attendance
     set state = 'present', marked_at = now(), checked_out_at = null,
         source = 'self'
   where id = (
     select id from attendance
      where member_id = v_member.id
        and marked_at >= sl_ist_day_start()
        and state in ('absent', 'leave')
        and checked_out_at is null
      order by marked_at desc
      limit 1)
  returning * into v_existing;

  if v_existing.id is null then
  insert into attendance (library_id, member_id, member_name, marked_at, state, source)
  values (v_member.library_id, v_member.id, v_member.name, now(), 'present', 'self')
  returning * into v_existing;
  end if;

  return jsonb_build_object('ok', true, 'code', 'marked',
    'attendance_id', v_existing.id, 'marked_at', v_existing.marked_at,
    'member_id', v_member.id,
    'distance_m', round(coalesce(v_dist, 0)),
    'message', 'Attendance marked. Have a good session!');
end;
$$;

grant execute on function member_check_in(text, double precision, double precision, uuid) to authenticated;

create or replace function member_check_out(p_member_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member members%rowtype;
  v_row attendance%rowtype;
begin
  v_member := sl_resolve_member(p_member_id);
  if v_member.id is null then
    return jsonb_build_object(
      'ok', false,
      'message', 'You are not signed in as a member.'
    );
  end if;

  select * into v_row
    from attendance
   where member_id = v_member.id
     and marked_at >= sl_ist_day_start()
     and state = 'present'
   order by marked_at desc
   limit 1;

  if v_row.id is null then
    return jsonb_build_object(
      'ok', false,
      'message', 'You have not checked in today.'
    );
  end if;

  update attendance
     set state = 'checked_out',
         checked_out_at = now()
   where id = v_row.id;

  return jsonb_build_object(
    'ok', true,
    'message', 'Checked out. See you next time!'
  );
end;
$$;

grant execute on function member_check_out(uuid) to authenticated;

-- Done.
