-- CH4 only. Apply together with approved reset/release, never replay ARG-2 candidates.
begin;
create schema if not exists ichess_private;
revoke all on schema ichess_private from public, anon;
grant usage on schema ichess_private to authenticated;

create table ichess_private.installation_owner_control (
  singleton boolean primary key default true check (singleton),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  owner_version bigint not null default 1 check (owner_version > 0),
  data_epoch uuid not null default gen_random_uuid(),
  maintenance boolean not null default false,
  created_at timestamptz not null default now()
);
alter table ichess_private.installation_owner_control enable row level security;
alter table ichess_private.installation_owner_control force row level security;
revoke all on ichess_private.installation_owner_control from public, anon, authenticated, service_role;

-- No claim endpoint, email matching or metadata-based promotion. Fail closed
-- unless all canonical active Owner pointers resolve to exactly one identity.
do $seed$
declare v_owner uuid; v_count integer;
begin
  select count(distinct m.user_id), min(m.user_id::text)::uuid into v_count, v_owner
  from public.center_access_governance g
  join public.center_members m on m.id=g.canonical_owner_membership_id and m.center_id=g.center_id
  join public.centers c on c.id=g.center_id
  join auth.users u on u.id=m.user_id
  where g.status='active' and m.status='active' and m.role='owner' and c.status='active'
    and u.deleted_at is null and (u.banned_until is null or u.banned_until <= now());
  if v_count <> 1 then raise exception 'installation_exactly_one_canonical_owner_required'; end if;
  if (select count(*) from public.account_recovery_custodians where status='active') <> 2
     or exists(select 1 from public.account_recovery_custodians where auth_user_id=v_owner and status='active') then
    raise exception 'installation_two_independent_custodians_required';
  end if;
  insert into ichess_private.installation_owner_control(owner_user_id) values(v_owner);
end $seed$;

-- The original center is provenance, not global subject authority. Cleanup
-- nulls only the preserved Owner's provenance after the approved snapshot.
alter table public.account_governance_subjects alter column first_center_id drop not null;

create table ichess_private.installation_owner_recovery (
  id uuid primary key default gen_random_uuid(),
  predecessor_user_id uuid not null references auth.users(id) on delete restrict,
  target_user_id uuid not null references auth.users(id) on delete restrict,
  owner_version bigint not null,
  requester_user_id uuid not null references public.account_recovery_custodians(auth_user_id) on delete restrict,
  requester_version bigint not null,
  approver_user_id uuid references public.account_recovery_custodians(auth_user_id) on delete restrict,
  approver_version bigint,
  evidence_digest text not null check(evidence_digest ~ '^[0-9a-f]{64}$'),
  state text not null default 'requested' check(state in ('requested','approved','completed')),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  check (requester_user_id <> target_user_id and predecessor_user_id <> target_user_id),
  check (approver_user_id is null or (approver_user_id <> requester_user_id and approver_user_id <> target_user_id))
);
create index installation_owner_recovery_pending on ichess_private.installation_owner_recovery(state,expires_at)
  where state in ('requested','approved');
alter table ichess_private.installation_owner_recovery enable row level security;
alter table ichess_private.installation_owner_recovery force row level security;
revoke all on ichess_private.installation_owner_recovery from public, anon, authenticated, service_role;

create function ichess_private.get_my_installation_access() returns jsonb
language sql stable security definer set search_path='' as $fn$
  select jsonb_build_object(
    'is_system_owner', auth.uid() is not null and owner_user_id=auth.uid(),
    'data_epoch', data_epoch, 'maintenance', maintenance)
  from ichess_private.installation_owner_control
  where singleton and auth.uid() is not null
    and exists(select 1 from auth.users u where u.id=auth.uid() and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now()));
$fn$;
revoke all on function ichess_private.get_my_installation_access() from public, anon;
grant execute on function ichess_private.get_my_installation_access() to authenticated;
create function public.get_my_installation_access() returns jsonb
language sql stable security invoker set search_path='' as $fn$
  select ichess_private.get_my_installation_access();
$fn$;
revoke all on function public.get_my_installation_access() from public, anon;
grant execute on function public.get_my_installation_access() to authenticated;

-- Reuse the existing two recovery custodians. This narrow recovery path is
-- only for an installation with zero centers. With centers, the existing
-- coordinated ARG3 recovery remains the sole path and updates the singleton.
-- The target is an already authenticated, verified Auth identity; no password,
-- user_metadata, arbitrary actor parameter, or service key is accepted here.
create function ichess_private.recover_zero_center_owner(
  p_action text, p_request_id uuid default null, p_target_user_id uuid default null,
  p_expected_owner_version bigint default null, p_evidence_digest text default null
) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  v_actor uuid := auth.uid();
  v_control ichess_private.installation_owner_control%rowtype;
  v_request ichess_private.installation_owner_recovery%rowtype;
  v_custodian public.account_recovery_custodians%rowtype;
begin
  if v_actor is null or not exists(select 1 from auth.users u where u.id=v_actor
      and u.deleted_at is null and u.email_confirmed_at is not null
      and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until <= now())) then
    raise exception 'verified_authenticated_identity_required';
  end if;
  select * into strict v_control from ichess_private.installation_owner_control where singleton for update;
  if v_control.maintenance or exists(select 1 from public.centers) then
    raise exception 'zero_center_recovery_only';
  end if;
  perform 1 from public.account_recovery_custodians where status='active' order by auth_user_id for share;
  if (select count(*) from public.account_recovery_custodians where status='active') <> 2 then
    raise exception 'two_active_custodians_required';
  end if;

  if p_action='request' then
    select * into v_custodian from public.account_recovery_custodians
    where auth_user_id=v_actor and status='active' for share;
    if not found then raise exception 'active_custodian_required'; end if;
    if p_expected_owner_version is distinct from v_control.owner_version then
      raise exception 'owner_version_stale';
    end if;
    if p_evidence_digest is null or p_evidence_digest !~ '^[0-9a-f]{64}$' then
      raise exception 'recovery_evidence_required';
    end if;
    if p_target_user_id is null or p_target_user_id=v_control.owner_user_id
       or exists(select 1 from public.account_recovery_custodians where auth_user_id=p_target_user_id)
       or not exists(select 1 from auth.users u where u.id=p_target_user_id and u.deleted_at is null
          and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
          and (u.banned_until is null or u.banned_until <= now())) then
      raise exception 'independent_verified_target_required';
    end if;
    if exists(select 1 from ichess_private.installation_owner_recovery
        where state in ('requested','approved') and expires_at>now()) then
      raise exception 'recovery_already_pending';
    end if;
    insert into ichess_private.installation_owner_recovery(
      predecessor_user_id,target_user_id,owner_version,requester_user_id,requester_version,evidence_digest,expires_at)
    values(v_control.owner_user_id,p_target_user_id,v_control.owner_version,v_actor,
      v_custodian.authority_version,p_evidence_digest,now()+interval '1 hour') returning * into v_request;
    return jsonb_build_object('ok',true,'request_id',v_request.id,'state',v_request.state,
      'expires_at',v_request.expires_at,'owner_version',v_control.owner_version);
  end if;

  select * into v_request from ichess_private.installation_owner_recovery where id=p_request_id for update;
  if not found or v_actor not in (v_request.requester_user_id,v_request.target_user_id)
      and not exists(select 1 from public.account_recovery_custodians where auth_user_id=v_actor and status='active') then
    raise exception 'recovery_access_denied';
  end if;
  if p_action='inspect' then
    return jsonb_build_object('ok',true,'request_id',v_request.id,'state',v_request.state,
      'target_user_id',v_request.target_user_id,'evidence_digest',v_request.evidence_digest,
      'owner_version',v_request.owner_version,'expires_at',v_request.expires_at);
  end if;
  if v_request.state='completed' or v_request.expires_at<=now()
      or v_request.owner_version<>v_control.owner_version
      or v_request.predecessor_user_id<>v_control.owner_user_id then
    raise exception 'recovery_expired_or_stale';
  end if;
  if not exists(select 1 from public.account_recovery_custodians where auth_user_id=v_request.requester_user_id
      and status='active' and authority_version=v_request.requester_version) then
    raise exception 'requester_authority_stale';
  end if;
  if p_action='approve' then
    select * into v_custodian from public.account_recovery_custodians
    where auth_user_id=v_actor and status='active' for share;
    if not found or v_actor in (v_request.requester_user_id,v_request.target_user_id)
      or p_expected_owner_version is distinct from v_request.owner_version
      or p_evidence_digest is distinct from v_request.evidence_digest then
      raise exception 'independent_approval_and_evidence_required';
    end if;
    update ichess_private.installation_owner_recovery
    set state='approved',approver_user_id=v_actor,approver_version=v_custodian.authority_version
    where id=v_request.id;
    return jsonb_build_object('ok',true,'state','approved','request_id',v_request.id);
  end if;
  if p_action='accept' then
    if v_actor<>v_request.target_user_id or v_request.state<>'approved'
       or not exists(select 1 from public.account_recovery_custodians where auth_user_id=v_request.approver_user_id
          and status='active' and authority_version=v_request.approver_version) then
      raise exception 'target_acceptance_and_two_custodians_required';
    end if;
    update ichess_private.installation_owner_control
    set owner_user_id=v_actor,owner_version=owner_version+1 where singleton;
    insert into public.account_governance_subjects(auth_user_id,first_center_id) values(v_actor,null)
    on conflict(auth_user_id) do nothing;
    update ichess_private.installation_owner_recovery set state='completed',completed_at=now() where id=v_request.id;
    return jsonb_build_object('ok',true,'state','completed','request_id',v_request.id);
  end if;
  raise exception 'invalid_recovery_action';
end $fn$;
revoke all on function ichess_private.recover_zero_center_owner(text,uuid,uuid,bigint,text) from public, anon;
grant execute on function ichess_private.recover_zero_center_owner(text,uuid,uuid,bigint,text) to authenticated;
create function public.recover_zero_center_owner(
 p_action text, p_request_id uuid default null, p_target_user_id uuid default null,
 p_expected_owner_version bigint default null, p_evidence_digest text default null
) returns jsonb language sql security invoker set search_path='' as $fn$
 select ichess_private.recover_zero_center_owner(p_action,p_request_id,p_target_user_id,p_expected_owner_version,p_evidence_digest);
$fn$;
revoke all on function public.recover_zero_center_owner(text,uuid,uuid,bigint,text) from public, anon;
grant execute on function public.recover_zero_center_owner(text,uuid,uuid,bigint,text) to authenticated;

CREATE OR REPLACE FUNCTION public.provision_center_for_owner(p_center_name text)
 RETURNS TABLE(id text, name text, slug text, environment text, status text, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  current_user_id uuid;
  normalized_name text;
  generated_slug text;
  generated_center_id text;
  created_center public.centers%rowtype;
  created_owner public.center_members%rowtype;
  crm_control public.center_crm_control%rowtype;
  lookup_control public.crm_contact_lookup_control%rowtype;
  owner_count integer;
  admin_count integer;
  membership_count integer;
begin
  current_user_id := auth.uid();

  if current_user_id is null then
    raise exception 'not_authenticated';
  end if;

  -- The singleton is seeded once from canonical server-side Owner truth.
  -- Lock also serializes center creation with zero-center recovery and reset.
  perform 1 from ichess_private.installation_owner_control
  where singleton and owner_user_id = current_user_id and not maintenance
    and exists(select 1 from auth.users u where u.id=current_user_id and u.deleted_at is null
      and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now()))
  for update;
  if not found then raise exception 'installation_owner_required_or_maintenance'; end if;
  if exists (select 1 from ichess_private.installation_owner_recovery
             where state in ('requested','approved') and expires_at > pg_catalog.now()) then
    raise exception 'installation_owner_recovery_pending';
  end if;

  normalized_name := pg_catalog.btrim(coalesce(p_center_name, ''));

  if pg_catalog.length(normalized_name) < 2 then
    raise exception 'center_name_too_short';
  end if;

  generated_slug := public.ichess_slugify_center_name_compact(normalized_name);

  if generated_slug = '' then
    raise exception 'center_slug_empty';
  end if;

  generated_center_id := generated_slug || '_prod';

  if exists (
    select 1
    from public.centers center_record
    where center_record.id = generated_center_id
  ) then
    raise exception 'center_id_already_exists';
  end if;

  if exists (
    select 1
    from public.centers center_record
    where center_record.slug = generated_slug
      and center_record.environment = 'production'
  ) then
    raise exception 'center_slug_environment_already_exists';
  end if;

  insert into public.centers (
    id,
    name,
    slug,
    environment,
    status
  ) values (
    generated_center_id,
    normalized_name,
    generated_slug,
    'production',
    'active'
  )
  returning * into created_center;

  -- The existing center triggers must have provisioned both protected roots.
  -- Lock and validate their frozen initial shape before any activation.
  select * into crm_control
  from public.center_crm_control crm_record
  where crm_record.center_id = generated_center_id
  for update;

  if not found
     or crm_control.crm_schema_version <> 1
     or crm_control.identity_policy_version <> 1
     or crm_control.conversion_policy_version <> 1
     or crm_control.relationship_policy_version <> 1
     or crm_control.student_profile_policy_version <> 1
     or crm_control.crm_state <> 'PLANNED'
     or crm_control.feature_flag_state <> 'DISABLED'
     or crm_control.control_version <> 1 then
    raise exception 'new_center_crm_control_prerequisite_invalid';
  end if;

  select * into lookup_control
  from public.crm_contact_lookup_control lookup_record
  where lookup_record.center_id = generated_center_id
  for share;

  if not found
     or lookup_control.payload_schema_version <> 1
     or lookup_control.phone_normalization_version <> 1
     or lookup_control.email_normalization_version <> 1
     or lookup_control.digest_contract_version <> 1
     or lookup_control.current_key_epoch <> 1
     or lookup_control.previous_key_epoch is not null
     or lookup_control.pending_key_epoch is not null
     or lookup_control.rotation_state <> 'ACTIVE'
     or lookup_control.control_version <> 1 then
    raise exception 'new_center_lookup_control_prerequisite_invalid';
  end if;

  insert into public.center_members (
    user_id,
    center_id,
    role,
    status
  ) values (
    current_user_id,
    generated_center_id,
    'owner',
    'active'
  )
  returning * into created_owner;

  select pg_catalog.count(*)::integer into owner_count
  from public.center_members membership_record
  where membership_record.center_id = generated_center_id
    and membership_record.role = 'owner'
    and membership_record.status = 'active';

  select pg_catalog.count(*)::integer into admin_count
  from public.center_members membership_record
  where membership_record.center_id = generated_center_id
    and membership_record.role in ('center_admin', 'admin')
    and membership_record.status = 'active';

  select pg_catalog.count(*)::integer into membership_count
  from public.center_members membership_record
  where membership_record.center_id = generated_center_id;

  if owner_count <> 1 then
    raise exception 'new_center_exactly_one_active_owner_required';
  end if;
  if admin_count <> 0 then
    raise exception 'new_center_admin_must_not_be_bootstrapped';
  end if;
  if membership_count <> 1 then
    raise exception 'new_center_unexpected_membership';
  end if;

  insert into public.account_governance_subjects (
    auth_user_id,
    first_center_id
  ) values (
    current_user_id,
    generated_center_id
  )
  on conflict (auth_user_id) do nothing;

  insert into public.account_credential_gates (
    membership_id,
    center_id,
    user_id,
    credential_state
  ) values (
    created_owner.id,
    generated_center_id,
    current_user_id,
    'ready'
  );

  insert into public.center_access_governance (
    center_id,
    status,
    canonical_owner_membership_id,
    canonical_admin_membership_id,
    activated_at
  ) values (
    generated_center_id,
    'active',
    created_owner.id,
    null,
    pg_catalog.transaction_timestamp()
  );

  update public.center_crm_control crm_record
  set crm_state = 'ACTIVE',
      feature_flag_state = 'ENABLED',
      control_version = control_version + 1,
      updated_at = pg_catalog.transaction_timestamp()
  where crm_record.center_id = generated_center_id
    and crm_record.crm_state = 'PLANNED'
    and crm_record.feature_flag_state = 'DISABLED'
    and crm_record.control_version = 1;

  if not found then
    raise exception 'new_center_crm_activation_failed';
  end if;

  return query
  select
    created_center.id,
    created_center.name,
    created_center.slug,
    created_center.environment,
    created_center.status,
    created_center.created_at,
    created_center.updated_at;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.arg2_execute_owner_swap(p_command_id uuid, p_executor_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_command public.account_governance_commands%rowtype;
  v_control public.center_access_governance%rowtype;
  v_target public.center_members%rowtype;
  v_predecessor public.center_members%rowtype;
  v_scope public.account_owner_recovery_scopes%rowtype;
  v_approval_count integer;
  v_scope_count integer;
  v_current_scope_count integer;
  v_changed_count integer;
begin
  perform public.arg2_internal_require_service_role();
  perform 1 from ichess_private.installation_owner_control where singleton for update;
  select * into v_command from public.account_governance_commands
  where id = p_command_id for update;
  if not found or v_command.action not in ('owner_handoff', 'owner_recovery') then
    raise exception 'arg2_owner_swap_command_not_found';
  end if;
  if v_command.state = 'finalized' and v_command.stage = 'complete' then
    return pg_catalog.jsonb_build_object(
      'ok', true, 'replayed', true, 'state', 'finalized', 'stage', 'complete',
      'affected_center_count', case when v_command.action = 'owner_recovery'
        then (v_command.safe_context ->> 'affected_center_count')::integer else 1 end,
      'affected_centers', case when v_command.action = 'owner_recovery'
        then public.arg3b_internal_recovery_scope_centers(v_command.id)
        else pg_catalog.jsonb_build_array(v_command.center_id) end
    );
  end if;
  if v_command.state <> 'prepared' or v_command.stage <> 'target_ready'
     or v_command.expires_at <= pg_catalog.transaction_timestamp() then
    raise exception 'arg2_owner_swap_not_ready';
  end if;

  if v_command.action = 'owner_handoff' then
    select * into v_control from public.center_access_governance
    where center_id = v_command.center_id and status = 'active' for update;
    if not found or v_control.governance_version <> v_command.expected_governance_version
       or v_control.canonical_owner_membership_id <> v_command.predecessor_membership_id then
      raise exception 'arg2_owner_swap_stale';
    end if;
    if not exists (
      select 1 from public.center_members
      where id = v_command.predecessor_membership_id
        and center_id = v_command.center_id
        and role = 'owner' and status = 'active'
        and membership_version = v_command.expected_membership_version
    ) then raise exception 'arg2_owner_predecessor_stale'; end if;
    if p_executor_user_id <> v_command.actor_user_id
       or p_executor_user_id = v_command.target_user_id then
      raise exception 'arg2_current_owner_must_finalize_handoff';
    end if;
    select * into v_target from public.center_members
    where id = v_command.target_membership_id
      and center_id = v_command.center_id
      and user_id = v_command.target_user_id
      and role = 'owner_candidate' and status = 'pending_credential'
    for update;
    if not found then raise exception 'arg2_owner_candidate_mismatch'; end if;
    update public.center_members set role = 'former_owner', status = 'revoked'
    where id = v_command.predecessor_membership_id;
    update public.center_members set role = 'owner', status = 'active'
    where id = v_target.id;
    update public.center_access_governance
    set canonical_owner_membership_id = v_target.id,
        governance_version = governance_version + 1,
        updated_at = pg_catalog.transaction_timestamp()
    where center_id = v_command.center_id;
    update public.account_governance_commands
    set stage = 'authority_swapped', state = 'repair_required',
        repair_code = 'predecessor_session_invalidation_required',
        updated_at = pg_catalog.transaction_timestamp()
    where id = v_command.id;
    perform public.arg2_internal_append_event(
      v_command.id, 'AUTHORITY_SWAPPED', p_executor_user_id, v_command.target_user_id,
      pg_catalog.jsonb_build_object(
        'former_owner_membership_id', v_command.predecessor_membership_id,
        'new_owner_membership_id', v_command.target_membership_id,
        'session_invalidation_required', true
      )
    );
    return pg_catalog.jsonb_build_object(
      'ok', true, 'state', 'repair_required', 'stage', 'authority_swapped',
      'predecessor_user_id', v_command.predecessor_user_id
    );
  end if;

  if not exists (
    select 1 from public.account_recovery_custodians
    where auth_user_id = p_executor_user_id and status = 'active'
  ) or p_executor_user_id = v_command.target_user_id then
    raise exception 'arg2_active_recovery_custodian_required';
  end if;
  if (select pg_catalog.count(*) from public.account_recovery_custodians where status = 'active') <> 2 then
    raise exception 'arg3b_exactly_two_active_recovery_custodians_required';
  end if;
  select pg_catalog.count(*)::integer into v_approval_count
  from public.account_recovery_approvals approvals
  join public.account_recovery_custodians custodians
    on custodians.auth_user_id = approvals.custodian_user_id
   and custodians.status = 'active'
   and custodians.authority_version = approvals.authority_version
  where approvals.command_id = v_command.id
    and approvals.custodian_user_id is distinct from v_command.target_user_id;
  if v_approval_count <> 2 or not exists (
    select 1 from public.account_recovery_approvals approvals
    join public.account_recovery_custodians custodians
      on custodians.auth_user_id = approvals.custodian_user_id
     and custodians.status = 'active'
     and custodians.authority_version = approvals.authority_version
    where approvals.command_id = v_command.id
      and approvals.custodian_user_id = v_command.actor_user_id
  ) then raise exception 'arg2_two_custodian_approvals_required'; end if;
  if public.arg3b_internal_recovery_scope_digest(v_command.id)
     is distinct from v_command.safe_context ->> 'recovery_scope_digest' then
    raise exception 'arg3b_recovery_scope_integrity_failed';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_command.predecessor_user_id::text, 730320260906)
  );
  select pg_catalog.count(*)::integer into v_scope_count
  from public.account_owner_recovery_scopes where command_id = v_command.id;
  select pg_catalog.count(*)::integer into v_current_scope_count
  from public.center_access_governance control
  join public.center_members owner_membership
    on owner_membership.id = control.canonical_owner_membership_id
   and owner_membership.center_id = control.center_id
  where control.status = 'active'
    and owner_membership.user_id = v_command.predecessor_user_id
    and owner_membership.role = 'owner'
    and owner_membership.status = 'active';
  if v_scope_count < 1 or v_scope_count <> v_current_scope_count
     or exists (
       select 1
       from public.center_access_governance control
       join public.center_members owner_membership
         on owner_membership.id = control.canonical_owner_membership_id
        and owner_membership.center_id = control.center_id
       where control.status = 'active'
         and owner_membership.user_id = v_command.predecessor_user_id
         and owner_membership.role = 'owner'
         and owner_membership.status = 'active'
         and not exists (
           select 1 from public.account_owner_recovery_scopes scope
           where scope.command_id = v_command.id and scope.center_id = control.center_id
         )
     ) then
    raise exception 'arg3b_recovery_scope_changed';
  end if;

  for v_scope in
    select * from public.account_owner_recovery_scopes
    where command_id = v_command.id order by scope_ordinal for update
  loop
    select * into v_control from public.center_access_governance
    where center_id = v_scope.center_id for update;
    if not found or v_control.status <> 'active'
       or v_control.governance_version <> v_scope.expected_governance_version
       or v_control.canonical_owner_membership_id <> v_scope.predecessor_membership_id then
      raise exception 'arg3b_recovery_scope_governance_stale';
    end if;
    select * into v_predecessor from public.center_members
    where id = v_scope.predecessor_membership_id and center_id = v_scope.center_id for update;
    if not found or v_predecessor.user_id <> v_command.predecessor_user_id
       or v_predecessor.role <> 'owner' or v_predecessor.status <> 'active'
       or v_predecessor.membership_version <> v_scope.expected_membership_version then
      raise exception 'arg3b_recovery_scope_predecessor_stale';
    end if;
    select * into v_target from public.center_members
    where id = v_scope.target_membership_id and center_id = v_scope.center_id for update;
    if not found or v_target.user_id <> v_command.target_user_id
       or v_target.role <> 'owner_candidate' or v_target.status <> 'pending_credential' then
      raise exception 'arg3b_recovery_scope_candidate_stale';
    end if;
    if not exists (
      select 1 from public.account_credential_gates gate
      where gate.membership_id = v_target.id
        and gate.center_id = v_scope.center_id
        and gate.user_id = v_command.target_user_id
        and gate.command_id = v_command.id
        and gate.credential_state = 'ready'
    ) then raise exception 'arg3b_recovery_scope_credential_not_ready'; end if;
  end loop;

  update public.center_members membership
  set role = 'former_owner', status = 'revoked'
  from public.account_owner_recovery_scopes scope
  where scope.command_id = v_command.id
    and membership.id = scope.predecessor_membership_id
    and membership.center_id = scope.center_id;
  get diagnostics v_changed_count = row_count;
  if v_changed_count <> v_scope_count then raise exception 'arg3b_recovery_predecessor_swap_incomplete'; end if;

  update public.center_members membership
  set role = 'owner', status = 'active'
  from public.account_owner_recovery_scopes scope
  where scope.command_id = v_command.id
    and membership.id = scope.target_membership_id
    and membership.center_id = scope.center_id;
  get diagnostics v_changed_count = row_count;
  if v_changed_count <> v_scope_count then raise exception 'arg3b_recovery_target_swap_incomplete'; end if;

  update public.center_access_governance control
  set canonical_owner_membership_id = scope.target_membership_id,
      governance_version = control.governance_version + 1,
      updated_at = pg_catalog.transaction_timestamp()
  from public.account_owner_recovery_scopes scope
  where scope.command_id = v_command.id and control.center_id = scope.center_id;
  get diagnostics v_changed_count = row_count;
  if v_changed_count <> v_scope_count then raise exception 'arg3b_recovery_governance_swap_incomplete'; end if;

  if exists (
    select 1 from public.account_owner_recovery_scopes scope
    where scope.command_id = v_command.id
      and (
        (select pg_catalog.count(*) from public.center_members membership
         where membership.center_id = scope.center_id
           and membership.role = 'owner' and membership.status = 'active') <> 1
        or not exists (
          select 1 from public.center_access_governance control
          join public.center_members owner_membership
            on owner_membership.id = control.canonical_owner_membership_id
           and owner_membership.center_id = control.center_id
          where control.center_id = scope.center_id
            and control.status = 'active'
            and owner_membership.user_id = v_command.target_user_id
            and owner_membership.role = 'owner'
            and owner_membership.status = 'active'
        )
      )
  ) then raise exception 'arg3b_exactly_one_owner_postcondition_failed'; end if;

  update ichess_private.installation_owner_control
  set owner_user_id = v_command.target_user_id, owner_version = owner_version + 1
  where singleton and owner_user_id = v_command.predecessor_user_id;
  if not found then raise exception 'installation_owner_predecessor_stale'; end if;

  update public.account_governance_commands
  set stage = 'authority_swapped', state = 'repair_required',
      repair_code = 'predecessor_session_invalidation_required',
      updated_at = pg_catalog.transaction_timestamp()
  where id = v_command.id;
  perform public.arg2_internal_append_event(
    v_command.id, 'AUTHORITY_SWAPPED', p_executor_user_id, v_command.target_user_id,
    pg_catalog.jsonb_build_object(
      'affected_center_count', v_scope_count,
      'recovery_scope_digest', v_command.safe_context ->> 'recovery_scope_digest',
      'session_invalidation_required', true,
      'atomic_scope_swap', true
    )
  );
  return pg_catalog.jsonb_build_object(
    'ok', true, 'state', 'repair_required', 'stage', 'authority_swapped',
    'predecessor_user_id', v_command.predecessor_user_id,
    'affected_center_count', v_scope_count,
    'affected_centers', public.arg3b_internal_recovery_scope_centers(v_command.id),
    'recovery_scope_digest', v_command.safe_context ->> 'recovery_scope_digest'
  );
end;
$function$
;
commit;
