begin;
set local lock_timeout = '5s';

-- Caller-only projections. No new table privileges and no lifecycle writes.
create function public.owner_console_center_review(p_center_id text, p_governance_version bigint)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  g public.center_access_governance%rowtype;
  result jsonb;
begin
  if not ichess_private.owner_control_is_owner() then
    raise exception using errcode='42501', message='owner_console_read_denied';
  end if;
  select g0.* into g from public.center_access_governance g0
  join public.center_members owner on owner.id=g0.canonical_owner_membership_id
    and owner.center_id=g0.center_id and owner.user_id=auth.uid()
    and owner.role='owner' and owner.status='active'
  where g0.center_id=p_center_id and g0.status='active';
  if not found then raise exception using errcode='42501', message='owner_console_read_denied'; end if;
  if g.governance_version is distinct from p_governance_version then
    raise exception using errcode='40001', message='owner_console_review_stale';
  end if;

  with members as (
    select id,status from public.center_members where center_id=g.center_id and role='center_admin'
  ), current_members as (
    select * from members where status in ('active','pending_credential','restore_pending','reset_required','revoke_pending')
  ), open_commands as (
    select action,state,target_membership_id,predecessor_membership_id,expected_governance_version
    from public.account_governance_commands where center_id=g.center_id and state in ('prepared','repair_required')
  ), review as (
    select count(*) filter(where status='active') active_count,
           count(*) filter(where status<>'active') pending_count,
      array_remove(array[
        case when count(*) filter(where status='active')>1 then 'multiple_active' end,
        case when g.canonical_admin_membership_id is not null and not exists(select 1 from members where id=g.canonical_admin_membership_id) then 'canonical_missing' end,
        case when exists(select 1 from current_members where status='active' and id is distinct from g.canonical_admin_membership_id) then 'canonical_mismatch' end,
        case when exists(select 1 from open_commands where expected_governance_version is distinct from g.governance_version) then 'stale_command' end,
        case when g.canonical_admin_membership_id is not null and exists(select 1 from open_commands where action='provision_admin' and target_membership_id is distinct from g.canonical_admin_membership_id) then 'canonical_pending_conflict' end,
        case when count(*)>1 and not exists(
          select 1 from open_commands c where c.action='replace_admin'
          and c.predecessor_membership_id=g.canonical_admin_membership_id and not exists(
            select 1 from current_members m where m.id is distinct from c.predecessor_membership_id
              and m.id is distinct from c.target_membership_id)) then 'multiple_candidates' end,
        case when exists(select 1 from open_commands where state='repair_required') then 'repair_required' end
      ],null) reasons from current_members
  )
  select jsonb_build_object('status',case when cardinality(reasons)=0 then 'ready' else 'support' end,
    'reasons',reasons,'active_count',active_count,'pending_count',pending_count,
    'canonical_status',coalesce((select status from members where id=g.canonical_admin_membership_id),'none'),
    'history',coalesce((select jsonb_agg(jsonb_build_object('event_type',h.event_type,'created_at',h.created_at)
                       order by h.created_at desc,h.event_sequence desc) from (
      select event_type,created_at,event_sequence from public.account_governance_events
      where center_id=g.center_id order by created_at desc,event_sequence desc limit 20
    ) h),'[]'::jsonb)) into result from review;
  return result;
end $$;

create function public.owner_console_recovery_custodians()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not ichess_private.owner_control_is_owner() then
    raise exception using errcode='42501', message='owner_console_read_denied';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('email',u.email,'status',c.status)
    order by u.email nulls last, c.auth_user_id)
    from public.account_recovery_custodians c join auth.users u on u.id=c.auth_user_id
    where c.status in ('active','disabled')),'[]'::jsonb);
end $$;

revoke all on function public.owner_console_center_review(text,bigint), public.owner_console_recovery_custodians()
from public,anon,authenticated,service_role;
grant execute on function public.owner_console_center_review(text,bigint), public.owner_console_recovery_custodians()
to authenticated;
notify pgrst,'reload schema';
commit;
