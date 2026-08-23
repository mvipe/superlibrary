-- =====================================================================
-- SuperLibrary — Member Portal, part 2
--
-- Run this AFTER supabase_member_portal.sql, in:
--   Supabase Dashboard -> SQL Editor -> New query -> Run
--
-- Additive and safe to re-run. Adds what the member's profile, ID card and
-- membership bill need:
--   1. libraries.address                 — printed on the member's bill
--   2. member read access to their seat  — seat number + shift on the profile
--   3. member_account_summary()          — billed / paid / pending / due,
--                                          totalled on the server
-- =====================================================================

alter table libraries add column if not exists address text;

-- A member may read the seat row that belongs to them.
drop policy if exists "member reads own seat" on seat_allotments;
create policy "member reads own seat" on seat_allotments for select
  using (member_id = sl_member_id());

-- ---------------------------------------------------------------------
-- member_account_summary
--
-- Totals are computed on the server, so a member is never shown a figure
-- their own device could have altered, and a long payment history is not
-- downloaded to the phone just to be added up.
-- ---------------------------------------------------------------------
create or replace function member_account_summary()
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
  select * into v_member from members where auth_user_id = auth.uid() limit 1;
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
    'ok', true,
    'paid', v_paid,
    'pending', v_pending,
    'fines', v_fine,
    'due', coalesce(v_member.due_amount, 0),
    'invoice_count', v_count
  );
end;
$$;

grant execute on function member_account_summary() to authenticated;
