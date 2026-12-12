begin;
set local lock_timeout = '5s';

-- Take the same lock first as the existing Owner provisioning and lifecycle RPCs.
select 1 from ichess_private.installation_owner_control where singleton for update;

alter table public.centers add column business_code text unique
  check (business_code ~ '^[A-Z0-9]{2,16}$');

-- A retired prefix stays with its original center. A null owner reserves a
-- prefix found in the pre-existing technical namespace or legacy records.
create table ichess_private.center_code_reservations (
  code text primary key,
  center_id text
);
alter table ichess_private.center_code_reservations enable row level security;
revoke all on ichess_private.center_code_reservations from public, anon, authenticated, service_role;

insert into ichess_private.center_code_reservations (code)
select upper(id) from public.centers
union
select distinct prefix from (
  select substring(upper(btrim(raw_code)) from '^([A-Z0-9]{2,16})-(HV|PT|PC)-[0-9]+$') as prefix
  from (
    select code.raw_code
    from public.center_cloud_entities e
    cross join lateral unnest(array[e.payload->>'studentCode', e.payload->>'code', e.payload->>'internalCode']) as code(raw_code)
    where e.entity_type = 'student'
    union all
    select document_code from public.finance_transaction
    union all
    select code.raw_code
    from ichess_private.recovery_history h
    cross join lateral unnest(array[h.purged_code, h.before_state#>>'{payload,studentCode}', h.after_state#>>'{payload,studentCode}',
      h.before_state#>>'{payload,code}', h.after_state#>>'{payload,code}', h.before_state#>>'{payload,internalCode}',
      h.after_state#>>'{payload,internalCode}', h.before_state->>'document_code', h.after_state->>'document_code']) as code(raw_code)
    where h.kind in ('student', 'finance')
  ) issued_codes
) prefixes where prefix is not null;

create function ichess_private.allocate_center_business_code(p_center_id text, p_name text) returns text
language plpgsql set search_path = '' as $$
declare base text; candidate text; suffix integer := 1;
begin
  base := left(upper(public.ichess_slugify_center_name_compact(p_name)), 16);
  if coalesce(length(base),0) < 2 then base := 'CS' || coalesce(base,''); end if;
  candidate := base;
  loop
    insert into ichess_private.center_code_reservations(code, center_id) values(candidate, p_center_id)
    on conflict (code) do nothing;
    if found then return candidate; end if;
    suffix := suffix + 1;
    candidate := left(base, 16 - length(suffix::text)) || suffix::text;
  end loop;
end $$;
revoke all on function ichess_private.allocate_center_business_code(text,text) from public, anon, authenticated, service_role;

do $$
declare c record;
begin
  for c in select id, name from public.centers order by created_at, id loop
    update public.centers set business_code = ichess_private.allocate_center_business_code(c.id, c.name)
    where id = c.id;
  end loop;
end $$;

alter table public.centers alter column business_code set not null;

create function ichess_private.reserve_center_business_code(p_center_id text, p_code text) returns text
language plpgsql set search_path = '' as $$
declare normalized text := upper(btrim(p_code));
begin
  if normalized is null or normalized !~ '^[A-Z0-9]{2,16}$' then
    raise exception 'owner_control_business_code_invalid';
  end if;
  insert into ichess_private.center_code_reservations(code, center_id) values(normalized, p_center_id)
  on conflict (code) do nothing;
  if not exists (select 1 from ichess_private.center_code_reservations where code = normalized and center_id = p_center_id) then
    raise exception 'owner_control_business_code_reserved';
  end if;
  return normalized;
end $$;
revoke all on function ichess_private.reserve_center_business_code(text,text) from public, anon, authenticated, service_role;

-- Keep the one-argument Phase 4 RPC and all other existing insertion paths valid.
create function ichess_private.assign_center_business_code() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into ichess_private.center_code_reservations(code) values(upper(new.id))
  on conflict (code) do nothing;
  if new.business_code is null then
    new.business_code := ichess_private.allocate_center_business_code(new.id, new.name);
  else
    new.business_code := ichess_private.reserve_center_business_code(new.id, new.business_code);
  end if;
  return new;
end $$;
revoke all on function ichess_private.assign_center_business_code() from public, anon, authenticated, service_role;
create trigger assign_center_business_code before insert on public.centers
for each row execute function ichess_private.assign_center_business_code();

-- Reuse the existing provisioning transaction, including its Owner guard and
-- all center setup. An invalid or reserved code rolls back the entire creation.
create function public.provision_center_for_owner(p_center_name text, p_business_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare created_id text; provisioned_code text; result jsonb;
begin
  select c.id into strict created_id from public.provision_center_for_owner(p_center_name) c;
  select business_code into strict provisioned_code from public.centers where id = created_id;
  update public.centers c set business_code = ichess_private.reserve_center_business_code(created_id, p_business_code)
  where c.id = created_id returning to_jsonb(c) into result;
  -- This automatic suggestion was never visible or used outside this transaction.
  if provisioned_code <> result->>'business_code' then
    delete from ichess_private.center_code_reservations where code = provisioned_code and center_id = created_id;
  end if;
  return result;
end $$;
revoke all on function public.provision_center_for_owner(text,text) from public, anon, service_role;
grant execute on function public.provision_center_for_owner(text,text) to authenticated;

create function public.owner_control_mutate_center(p_center_id text,p_action text,p_confirmation text,
  p_expected_updated_at timestamptz,p_name text,p_business_code text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.centers%rowtype; before_state jsonb; after_state jsonb; new_code text;
begin
 perform 1 from ichess_private.installation_owner_control where singleton for update;
 if not ichess_private.owner_control_is_owner() then raise exception 'installation_owner_required'; end if;
 if p_confirmation is distinct from p_center_id or p_action not in ('rename','archive','delete','restore') or p_action is null then
   raise exception 'owner_control_confirmation_required'; end if;
 select * into c from public.centers where id=p_center_id for update;
 if not found then raise exception 'owner_control_center_missing'; end if;
 if c.updated_at is distinct from p_expected_updated_at then raise exception 'owner_control_stale'; end if;
 perform 1 from public.center_access_governance where center_id=p_center_id for update;
 if exists(select 1 from public.account_governance_commands where center_id=p_center_id
   and state not in ('finalized','cancelled')) then raise exception 'owner_control_account_command_pending'; end if;
 if p_action='rename' and (p_name is null or length(btrim(p_name))<2 or length(btrim(p_name))>160) then
   raise exception 'owner_control_name_invalid'; end if;
 if p_action<>'restore' and exists(select 1 from ichess_private.owner_center_lifecycle where center_id=p_center_id and deleted_at is not null) then
   raise exception 'owner_control_restore_first'; end if;
 new_code:=c.business_code;
 if p_action='rename' and p_business_code is not null then
   new_code:=ichess_private.reserve_center_business_code(p_center_id,p_business_code);
 end if;
 before_state:=to_jsonb(c);
 insert into ichess_private.owner_center_lifecycle(center_id) values(p_center_id) on conflict do nothing;
 update public.centers set name=case when p_action='rename' then btrim(p_name) else name end,
   business_code=new_code,
   status=case when p_action in ('archive','delete') then 'archived' when p_action='restore' then 'active' else status end,
   updated_at=clock_timestamp() where id=p_center_id;
 update ichess_private.owner_center_lifecycle set
   deleted_at=case when p_action='delete' then clock_timestamp() when p_action='restore' then null else deleted_at end,
   deleted_by=case when p_action='delete' then auth.uid() when p_action='restore' then null else deleted_by end
   where center_id=p_center_id;
 select to_jsonb(x)||jsonb_build_object('deleted_at',l.deleted_at) into after_state
   from public.centers x join ichess_private.owner_center_lifecycle l on l.center_id=x.id where x.id=p_center_id;
 insert into ichess_private.owner_control_events(actor_user_id,center_id,action,before_state,after_state)
 values(auth.uid(),p_center_id,p_action,before_state,after_state);
 return jsonb_build_object('ok',true,'center',after_state);
end $$;
revoke all on function public.owner_control_mutate_center(text,text,text,timestamptz,text,text) from public, anon, service_role;
grant execute on function public.owner_control_mutate_center(text,text,text,timestamptz,text,text) to authenticated;

create or replace function public.owner_control_mutate_center(p_center_id text,p_action text,p_confirmation text,
  p_expected_updated_at timestamptz,p_name text default null) returns jsonb
language sql set search_path='' as $$
 select public.owner_control_mutate_center(p_center_id,p_action,p_confirmation,p_expected_updated_at,p_name,null);
$$;

create or replace function ichess_private.next_business_code(p_center_id text,p_code_type text) returns text
language plpgsql set search_path = '' as $$
declare v_number text; v_prefix text;
begin
  insert into ichess_private.business_code_counters as counter (center_id, code_type, last_number)
  values (p_center_id, p_code_type, 1)
  on conflict (center_id, code_type) do update set last_number = counter.last_number + 1
  returning last_number::text into v_number;

  select c.business_code into v_prefix from public.centers c where c.id = p_center_id;
  return coalesce(v_prefix, upper(p_center_id)) || '-' || p_code_type || '-'
    || lpad(v_number, greatest(4, length(v_number)), '0');
end $$;

-- Apply the original Phase 2 checks to the same number for an issued prefix
-- owned by this center. The comparison copy never replaces the stored code.
alter function ichess_private.student_purge_limit(text,uuid,text,jsonb) rename to student_purge_limit_technical_prefix;
create function ichess_private.student_purge_limit(p_center text,p_id uuid,p_local text,p_payload jsonb) returns text
language sql stable set search_path = '' as $$
  select ichess_private.student_purge_limit_technical_prefix(p_center,p_id,p_local,
    case when exists (
      select 1 from ichess_private.center_code_reservations r
      where r.center_id = p_center and r.code = split_part(p_payload->>'studentCode','-HV-',1)
        and p_payload->>'studentCode' = r.code || '-HV-' || split_part(p_payload->>'studentCode','-HV-',2)
    ) then jsonb_set(p_payload, '{studentCode}', to_jsonb(upper(p_center) || '-HV-' || split_part(p_payload->>'studentCode','-HV-',2)))
    else p_payload end
  );
$$;
revoke all on function ichess_private.student_purge_limit(text,uuid,text,jsonb) from public, anon, authenticated, service_role;

-- Combine the existing center and Admin events behind the same Owner read.
alter function public.owner_console_center_review(text,bigint) set schema ichess_private;
revoke all on function ichess_private.owner_console_center_review(text,bigint) from public, anon, authenticated, service_role;
create function public.owner_console_center_review(p_center_id text,p_governance_version bigint) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare review jsonb;
begin
  review := ichess_private.owner_console_center_review(p_center_id,p_governance_version);
  return jsonb_set(review, '{history}', coalesce((
    select jsonb_agg(event order by changed_at desc, source_order, position) from (
      select event, (event->>'created_at')::timestamptz as changed_at, 0 as source_order, position
      from jsonb_array_elements(review->'history') with ordinality as admin(event,position)
      union all
      select jsonb_build_object('event_type','CENTER_' || upper(action),'created_at',created_at), created_at, 1,
        row_number() over (order by created_at desc, id)
      from ichess_private.owner_control_events where center_id = p_center_id
      order by changed_at desc, source_order, position limit 20
    ) history
  ), '[]'::jsonb));
end $$;
revoke all on function public.owner_console_center_review(text,bigint) from public, anon, service_role;
grant execute on function public.owner_console_center_review(text,bigint) to authenticated;

notify pgrst,'reload schema';
commit;
