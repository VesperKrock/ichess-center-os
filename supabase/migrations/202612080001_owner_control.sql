-- Forward-only Phase 1 candidate. Requires CH4 installation authority and ARG-2.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('ichess_private.installation_owner_control') is null
     or to_regprocedure('public.arg2_business_uid()') is null then
    raise exception 'owner_control_prerequisite_missing';
  end if;
end $$;

-- Cut over only from the verified clean CH4 baseline. Every deployed legacy
-- Edge path to an Auth write first commits a command or reads an existing one.
-- An exclusive table lock waits for earlier admissions and prevents new ones
-- until the old RPC entry points have been replaced in the same transaction.
lock table ichess_private.installation_owner_control, public.centers,
  public.center_members, public.account_governance_commands in access exclusive mode;
do $$ begin
  if exists(select 1 from public.centers)
     or exists(select 1 from public.center_members)
     or exists(select 1 from public.account_governance_commands)
     or exists(select 1 from ichess_private.installation_owner_recovery where state in ('requested','approved')) then
    raise exception 'owner_control_cutover_requires_clean_baseline';
  end if;
end $$;

create function ichess_private.owner_control_is_owner() returns boolean
language sql stable security definer set search_path='' as $$
  select public.arg2_current_session_is_valid() and exists (
    select 1 from ichess_private.installation_owner_control c
    join auth.users u on u.id=c.owner_user_id
    where c.singleton and c.owner_user_id=auth.uid() and not c.maintenance
      and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now()));
$$;
revoke all on function ichess_private.owner_control_is_owner() from public,anon,authenticated,service_role;

create function public.owner_control_authorize_actor(p_actor_user_id uuid,p_session_id uuid,p_owner_required boolean)
returns boolean language plpgsql stable security definer set search_path='' as $$
begin
 perform public.arg2_internal_require_service_role();
 return exists(select 1 from auth.sessions s join auth.users u on u.id=s.user_id
   where s.id=p_session_id and s.user_id=p_actor_user_id and s.created_at<=statement_timestamp()
     and (s.not_after is null or s.not_after>statement_timestamp())
     and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now()))
   and exists(select 1 from ichess_private.installation_owner_control
     where singleton and not maintenance and (not p_owner_required or owner_user_id=p_actor_user_id));
end $$;
revoke all on function public.owner_control_authorize_actor(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.owner_control_authorize_actor(uuid,uuid,boolean) to service_role;

create or replace function ichess_private.get_my_installation_access() returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('is_system_owner',ichess_private.owner_control_is_owner(),
   'data_epoch',data_epoch,'maintenance',maintenance)
 from ichess_private.installation_owner_control where singleton and public.arg2_current_session_is_valid();
$$;

create table ichess_private.owner_center_lifecycle (
  center_id text primary key references public.centers(id) on delete restrict,
  deleted_at timestamptz,
  deleted_by uuid references auth.users(id) on delete restrict
);
create table ichess_private.owner_control_events (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  actor_role text not null default 'owner' check(actor_role='owner'),
  center_id text references public.centers(id) on delete restrict,
  action text not null,
  before_state jsonb not null,
  after_state jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table ichess_private.owner_center_lifecycle enable row level security;
alter table ichess_private.owner_center_lifecycle force row level security;
alter table ichess_private.owner_control_events enable row level security;
alter table ichess_private.owner_control_events force row level security;
revoke all on ichess_private.owner_center_lifecycle,ichess_private.owner_control_events from public,anon,authenticated,service_role;

-- Shared caller gate also covers Owner sessions and maintenance. Memberships
-- remain provenance for business audit; installation ownership is independent.
create or replace function public.arg2_center_admin_session_allowed() returns boolean
language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
  if auth.jwt()->>'role'='service_role' then return true; end if;
  if not public.arg2_current_session_is_valid() then return false; end if;
  if exists(select 1 from ichess_private.installation_owner_control where maintenance)
     or not exists(select 1 from auth.users where id=u and deleted_at is null
       and (banned_until is null or banned_until<=now())) then return false; end if;
  if ichess_private.owner_control_is_owner() then return true; end if;
  return exists(select 1 from public.center_members m
    join public.center_access_governance g on g.center_id=m.center_id
      and g.canonical_admin_membership_id=m.id and g.status='active'
    join public.centers c on c.id=m.center_id and c.status='active'
    where m.user_id=u and m.role='center_admin' and m.status='active');
end $$;

create function ichess_private.owner_control_business_uid(p_center_id text) returns uuid
language plpgsql stable security definer set search_path='' as $$
begin
  if not exists(select 1 from public.centers where id=p_center_id and status='active') then
    raise exception using errcode='42501',message='owner_control_center_inactive';
  end if;
  return public.arg2_business_uid();
end $$;
revoke all on function ichess_private.owner_control_business_uid(text) from public,anon;
grant execute on function ichess_private.owner_control_business_uid(text) to authenticated,service_role;

-- Preserve business predicates, actors and ACLs; bind existing identity reads
-- to their explicit center argument. Trigger helpers retain the caller gate.
do $$ declare f record; definition text; argument text;
begin
  for f in select p.oid,p.proargnames from pg_proc p
    where p.pronamespace='public'::regnamespace and p.prokind='f'
      and p.prosrc like '%public.arg2_business_uid()%'
  loop
    argument:=case when 'p_center_id'=any(f.proargnames) then 'p_center_id'
      when 'requested_center_id'=any(f.proargnames) then 'requested_center_id' end;
    if argument is not null then
      definition:=replace(pg_get_functiondef(f.oid),'public.arg2_business_uid()',
        'ichess_private.owner_control_business_uid('||argument||')');
      execute definition;
    end if;
  end loop;
end $$;

create function ichess_private.owner_control_center_visible(p_center_id text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.centers where id=p_center_id and status='active');
$$;
revoke all on function ichess_private.owner_control_center_visible(text) from public,anon;
grant execute on function ichess_private.owner_control_center_visible(text) to authenticated,service_role;
do $$ declare t record;
begin
 for t in select c.relname from pg_class c join pg_attribute a on a.attrelid=c.oid
   where c.relnamespace='public'::regnamespace and c.relkind='r' and c.relrowsecurity
     and a.attname='center_id' and not a.attisdropped
     and c.relname not in ('center_members','center_access_governance')
 loop
   execute format('create policy owner_control_active_center on public.%I as restrictive for all to authenticated using (ichess_private.owner_control_center_visible(center_id)) with check (ichess_private.owner_control_center_visible(center_id))',t.relname);
 end loop;
end $$;

create function public.owner_control_list_centers() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not ichess_private.owner_control_is_owner() then raise exception 'installation_owner_required'; end if;
 return coalesce((select jsonb_agg(to_jsonb(c)||jsonb_build_object('deleted_at',l.deleted_at) order by c.name)
   from public.centers c left join ichess_private.owner_center_lifecycle l on l.center_id=c.id),'[]'::jsonb);
end $$;

create function public.owner_control_mutate_center(p_center_id text,p_action text,p_confirmation text,
  p_expected_updated_at timestamptz,p_name text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.centers%rowtype; before_state jsonb; after_state jsonb;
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
 before_state:=to_jsonb(c);
 insert into ichess_private.owner_center_lifecycle(center_id) values(p_center_id) on conflict do nothing;
 update public.centers set name=case when p_action='rename' then btrim(p_name) else name end,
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
revoke all on function public.owner_control_list_centers(),public.owner_control_mutate_center(text,text,text,timestamptz,text) from public,anon;
grant execute on function public.owner_control_list_centers(),public.owner_control_mutate_center(text,text,text,timestamptz,text) to authenticated;

-- CH4 provision is replaced after ARG-2 in production ordering: restore the
-- session check without replaying CH4's one-time seed migration.
do $$ declare d text;
begin
 d:=pg_get_functiondef('public.provision_center_for_owner(text)'::regprocedure);
 d:=replace(d,'auth.uid()','public.arg2_business_uid()');
 execute d;
end $$;

-- Normal handoff must never leave a split canonical Owner. Keep the existing
-- target activation / credential / audit protocol and extend its atomic swap.
alter function public.arg2_execute_owner_swap(uuid,uuid) rename to owner_control_execute_owner_swap_previous;
revoke all on function public.owner_control_execute_owner_swap_previous(uuid,uuid) from public,anon,authenticated,service_role;
create function public.arg2_execute_owner_swap(p_command_id uuid,p_executor_user_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare cmd public.account_governance_commands%rowtype; g record; target_id uuid; result jsonb;
begin
 perform public.arg2_internal_require_service_role();
 perform 1 from ichess_private.installation_owner_control where singleton for update;
 select * into strict cmd from public.account_governance_commands where id=p_command_id for update;
 if cmd.action<>'owner_handoff' or cmd.state='finalized' then
   return public.owner_control_execute_owner_swap_previous(p_command_id,p_executor_user_id);
 end if;
 if not exists(select 1 from ichess_private.installation_owner_control
   where singleton and owner_user_id=cmd.predecessor_user_id and not maintenance)
   or (select count(*) from public.account_recovery_custodians where status='active')<>2
   or exists(select 1 from public.account_recovery_custodians where auth_user_id=cmd.target_user_id) then
   raise exception 'owner_control_handoff_authority_invalid'; end if;
 perform 1 from public.center_access_governance order by center_id for update;
 if exists(select 1 from public.center_access_governance ctl join public.center_members m on m.id=ctl.canonical_owner_membership_id
   where m.user_id<>cmd.predecessor_user_id)
   or exists(select 1 from public.account_governance_commands where id<>cmd.id and state not in ('finalized','cancelled')) then
   raise exception 'owner_control_handoff_conflicting_authority'; end if;
 result:=public.owner_control_execute_owner_swap_previous(p_command_id,p_executor_user_id);
 for g in select ctl.* from public.center_access_governance ctl where ctl.center_id<>cmd.center_id order by ctl.center_id loop
   if exists(select 1 from public.center_members where center_id=g.center_id and user_id=cmd.target_user_id) then
     raise exception 'owner_control_target_membership_conflict'; end if;
   insert into public.center_members(center_id,user_id,role,status)
     values(g.center_id,cmd.target_user_id,'owner','active') returning id into target_id;
   update public.center_members set role='former_owner',status='revoked' where id=g.canonical_owner_membership_id;
   update public.center_access_governance set canonical_owner_membership_id=target_id,
     governance_version=governance_version+1,updated_at=clock_timestamp() where center_id=g.center_id;
   insert into ichess_private.owner_control_events(actor_user_id,center_id,action,before_state,after_state)
   values(p_executor_user_id,g.center_id,'owner_handoff',jsonb_build_object('user_id',cmd.predecessor_user_id),jsonb_build_object('user_id',cmd.target_user_id));
 end loop;
 update ichess_private.installation_owner_control set owner_user_id=cmd.target_user_id,owner_version=owner_version+1 where singleton;
 return result;
end $$;
revoke all on function public.arg2_execute_owner_swap(uuid,uuid) from public,anon,authenticated;
grant execute on function public.arg2_execute_owner_swap(uuid,uuid) to service_role;
-- Existing CH4 definers are owned by postgres. Keep helper ownership consistent
-- even when an authorized deployment administrator executes this migration.
alter table ichess_private.owner_center_lifecycle owner to postgres;
alter table ichess_private.owner_control_events owner to postgres;
do $$ declare f record;
begin
 for f in select p.oid::regprocedure signature from pg_proc p
   join pg_namespace n on n.oid=p.pronamespace
   where p.prokind='f' and (
     (n.nspname='ichess_private' and p.proname like 'owner_control_%') or
     (n.nspname='public' and (p.proname like 'owner_control_%' or p.proname in
       ('arg2_current_session_is_valid','arg2_center_admin_session_allowed','arg2_business_uid','arg2_execute_owner_swap'))))
 loop execute format('alter function %s owner to postgres',f.signature); end loop;
end $$;
-- Use separate function OIDs. The original OIDs remain as rejecting stubs so
-- even a legacy cached query cannot reach the release command entry points.
create function ichess_private.owner_control_fence_command_insert() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if current_setting('app.owner_control_admission',true) is distinct from 'phase1'
    or not exists(select 1 from ichess_private.installation_owner_control where singleton and not maintenance) then
   raise exception using errcode='42501',message='owner_control_command_admission_closed';
 end if;
 return new;
end $$;
revoke all on function ichess_private.owner_control_fence_command_insert() from public,anon,authenticated,service_role;
create trigger owner_control_fence_command_insert before insert on public.account_governance_commands
for each row execute function ichess_private.owner_control_fence_command_insert();

do $$
declare target text; old_oid regprocedure; name text; args text; declaration text; definition text;
begin
 foreach target in array array[
   'arg2_prepare_lifecycle_command(text,text,text,text,uuid,bigint,uuid,integer,text,text,timestamptz,jsonb)',
   'arg2_prepare_owner_recovery(text,text,text,uuid,bigint,text,text,text,timestamptz)',
   'arg2_get_command_execution_context(uuid,uuid)',
   'arg2_validate_credential_change(uuid,uuid)'
 ] loop
   old_oid := ('public.'||target)::regprocedure;
   select proname, pg_get_function_identity_arguments(oid), pg_get_function_arguments(oid)
     into strict name,args,declaration from pg_proc where oid=old_oid;
   definition := replace(pg_get_functiondef(old_oid), 'FUNCTION public.'||name||'(', 'FUNCTION public.owner_control_'||name||'(');
   definition := regexp_replace(definition, E'\nbegin\s*\n',
     E'\nbegin\n  perform 1 from ichess_private.installation_owner_control where singleton and not maintenance for share;\n  if not found then raise exception ''owner_control_command_admission_closed''; end if;\n'
     || case when name in ('arg2_prepare_lifecycle_command','arg2_prepare_owner_recovery')
          then E'  perform set_config(''app.owner_control_admission'',''phase1'',true);\n' else '' end,'i');
   if position('owner_control_command_admission_closed' in definition)=0 then raise exception 'owner_control_admission_signature_drift'; end if;
   execute definition;
   execute format('revoke all on function public.owner_control_%I(%s) from public, anon, authenticated, service_role',name,args);
   execute format('grant execute on function public.owner_control_%I(%s) to service_role',name,args);
   execute format('create or replace function public.%I(%s) returns jsonb language plpgsql security invoker set search_path='''' as $stub$ begin raise exception using errcode=''42501'', message=''owner_control_legacy_edge_fenced''; end $stub$', name,declaration);
   execute format('revoke all on function public.%I(%s) from public, anon, authenticated',name,args);
 end loop;
end $$;
notify pgrst,'reload schema';
commit;
