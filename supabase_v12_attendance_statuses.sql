-- =====================================================================
-- SuperLibrary — v12 attendance statuses
-- Run in Supabase Dashboard -> SQL Editor.
-- Safe to re-run.
--
-- Separates a member being absent or on leave from checking out after
-- attending. Absent rows with a check-out time were check-outs in the old app.
-- Superseded by supabase_v13_attendance_fixes.sql.
-- =====================================================================

alter table attendance
  add column if not exists checked_out_at timestamptz;

alter table attendance
  drop constraint if exists attendance_state_check;

update attendance
   set state = 'checked_out'
 where state = 'absent'
   and checked_out_at is not null;

alter table attendance
  add constraint attendance_state_check
  check (state in ('present', 'absent', 'leave', 'checked_out', 'pending'));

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
