begin;

-- Candidate only; review docs/arg-2-initial-credential-reissue.md before rollout.
-- No Auth passwords are read/written here. No existing business RLS is changed.
do $$
begin
  if to_regclass('auth.sessions') is null or not exists (
    select 1 from pg_attribute where attrelid = 'auth.users'::regclass
      and attname = 'raw_app_meta_data' and not attisdropped
  ) or not exists (
    select 1 from pg_proc where oid = 'public.arg2_internal_enforce_governed_membership()'::regprocedure
      and prosecdef
  ) then raise exception 'arg2_initial_credential_prerequisite_missing'; end if;
end;
$$;

create table public.account_initial_credential_attempts (
  id uuid primary key default gen_random_uuid(),
  command_id uuid not null references public.account_governance_commands(id),
  request_id text not null check (length(request_id) between 8 and 200),
  operation text not null check (operation in ('reissue', 'complete')),
  actor_user_id uuid not null,
  intent jsonb not null,
  generation bigint not null check (generation > 0),
  state text not null default 'claimed' check (state in ('claimed', 'applied')),
  receipt_hash text check (receipt_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default clock_timestamp(),
  applied_at timestamptz,
  unique (command_id, request_id)
);
create unique index account_initial_credential_one_claim
  on public.account_initial_credential_attempts(command_id) where state = 'claimed';
alter table public.account_initial_credential_attempts enable row level security;
alter table public.account_initial_credential_attempts force row level security;
revoke all on public.account_initial_credential_attempts from public, anon, authenticated, service_role;

-- Keep the exact installed implementations, including ARG-3B recovery fixes.
alter function public.arg2_list_center_account_lifecycle(text[], uuid) rename to arg2_initial_private_list;
alter function public.arg2_prepare_lifecycle_command(text,text,text,text,uuid,bigint,uuid,integer,text,text,timestamptz,jsonb) rename to arg2_initial_private_prepare;
alter function public.arg2_register_created_identity(uuid,uuid,text,text) rename to arg2_initial_private_register;
alter function public.arg2_complete_credential_change(uuid,uuid,text) rename to arg2_initial_private_complete;
revoke all on function public.arg2_initial_private_list(text[],uuid) from public,anon,authenticated,service_role;
revoke all on function public.arg2_initial_private_prepare(text,text,text,text,uuid,bigint,uuid,integer,text,text,timestamptz,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.arg2_initial_private_register(uuid,uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.arg2_initial_private_complete(uuid,uuid,text) from public,anon,authenticated,service_role;

create function public.arg2_finish_initial_credential(p_attempt_id uuid, p_actor_user_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a public.account_initial_credential_attempts%rowtype;
  c public.account_governance_commands%rowtype;
  receipt text;
  result jsonb;
begin
  perform public.arg2_internal_require_service_role();
  select * into a from public.account_initial_credential_attempts where id = p_attempt_id;
  if not found then raise exception 'arg2_attempt_not_found'; end if;
  select * into c from public.account_governance_commands where id = a.command_id for update;
  if p_actor_user_id is distinct from c.target_user_id then
    perform public.arg2_internal_assert_owner(c.center_id, p_actor_user_id);
  end if;
  select * into a from public.account_initial_credential_attempts where id = p_attempt_id for update;
  if a.state = 'applied' then
    return jsonb_build_object('ok',true,'replayed',true,'operation',a.operation,'center_id',c.center_id);
  end if;
  -- Auth's server-only marker must have committed with the password. No TTL,
  -- user_metadata, client-supplied receipt or observation of absence can release.
  if not exists (select 1 from auth.users where id = c.target_user_id
    and raw_app_meta_data ->> 'ichess_initial_credential_attempt' = a.id::text) then
    return jsonb_build_object('ok',false,'code','initial_credential_in_progress');
  end if;
  if c.action <> 'provision_admin' or c.stage <> 'awaiting_credential'
     or c.state not in ('prepared','repair_required') then
    raise exception 'arg2_initial_credential_not_eligible';
  end if;
  -- 64 hex characters; identifies the operation, never hashes any secret.
  receipt := encode(sha256(convert_to(c.id::text || ':' || a.id::text || ':' || a.generation::text, 'UTF8')), 'hex');
  if a.operation = 'complete' then
    result := public.arg2_initial_private_complete(c.id,c.target_user_id,receipt);
    if not coalesce((result ->> 'ok')::boolean,false) then raise exception 'arg2_initial_finalize_failed'; end if;
  else
    if not exists (select 1 from public.center_members m
      join public.center_access_governance g on g.center_id = m.center_id
      where m.id = c.target_membership_id and m.user_id = c.target_user_id and m.center_id = c.center_id
        and m.role = 'center_admin' and m.status = 'pending_credential'
        and g.status = 'active' and g.canonical_admin_membership_id is null
        and g.governance_version = c.expected_governance_version) then
      raise exception 'arg2_initial_credential_not_eligible';
    end if;
    if not exists (select 1 from public.account_credential_gates
      where command_id = c.id and membership_id = c.target_membership_id
        and user_id = c.target_user_id and credential_state = 'temporary'
        and credential_version = a.generation) then
      raise exception 'arg2_initial_credential_not_eligible';
    end if;
    update public.account_credential_gates set updated_at = clock_timestamp()
      where membership_id = c.target_membership_id;
    update public.account_governance_commands
      set state = 'prepared', repair_code = null, external_receipt_hash = receipt,
          external_attempt_count = external_attempt_count + 1, updated_at = clock_timestamp()
      where id = c.id;
  end if;
  update public.account_initial_credential_attempts set state = 'applied',
    receipt_hash = receipt, applied_at = clock_timestamp() where id = a.id;
  perform public.arg2_internal_append_event(c.id,
    case when a.operation = 'reissue' then 'CANDIDATE_CREDENTIAL_REISSUED' else 'INITIAL_CREDENTIAL_COMPLETED' end,
    a.actor_user_id,c.target_user_id,jsonb_build_object('attempt_id',a.id,'generation',a.generation,'receipt_hash',receipt));
  return jsonb_build_object('ok',true,'replayed',false,'operation',a.operation,'center_id',c.center_id);
end;
$$;

create function public.arg2_claim_initial_credential(
  p_command_id uuid, p_actor_user_id uuid, p_operation text, p_request_id text,
  p_center_id text default null, p_target_membership_id uuid default null,
  p_governance_version bigint default null, p_membership_version integer default null,
  p_credential_version bigint default null, p_session_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.account_governance_commands%rowtype;
  g public.center_access_governance%rowtype;
  m public.center_members%rowtype;
  gate public.account_credential_gates%rowtype;
  a public.account_initial_credential_attempts%rowtype;
  pending public.account_initial_credential_attempts%rowtype;
  intent jsonb;
  repaired jsonb;
begin
  perform public.arg2_internal_require_service_role();
  if p_operation is null or p_operation not in ('reissue','complete')
     or p_actor_user_id is null or p_request_id is null
     or length(p_request_id) not between 8 and 200 then raise exception 'arg2_invalid_request'; end if;
  select * into c from public.account_governance_commands where id = p_command_id for update;
  if not found or c.action <> 'provision_admin' then raise exception 'arg2_initial_credential_not_eligible'; end if;
  if p_operation = 'reissue' then
    if p_center_id is distinct from c.center_id or p_target_membership_id is distinct from c.target_membership_id then
      raise exception 'arg2_target_mismatch';
    end if;
    g := public.arg2_internal_assert_owner(c.center_id,p_actor_user_id);
  else
    if p_actor_user_id is distinct from c.target_user_id then raise exception 'arg2_target_mismatch'; end if;
    select * into g from public.center_access_governance where center_id = c.center_id for update;
  end if;
  intent := jsonb_build_array(p_operation,p_actor_user_id,p_center_id,p_target_membership_id,
    p_governance_version,p_membership_version,p_credential_version,p_session_id);
  select * into a from public.account_initial_credential_attempts
    where command_id = c.id and request_id = p_request_id;
  if found then
    if a.intent is distinct from intent then raise exception 'arg2_idempotency_intent_conflict'; end if;
    repaired := public.arg2_finish_initial_credential(a.id,p_actor_user_id);
    return jsonb_build_object('ok',true,'replayed',true,'attempt_id',a.id,
      'state',case when (repaired ->> 'ok')::boolean then 'applied' else 'claimed' end,
      'target_user_id',c.target_user_id,'center_id',c.center_id);
  end if;
  select * into pending from public.account_initial_credential_attempts where command_id = c.id and state = 'claimed';
  if found then
    repaired := public.arg2_finish_initial_credential(pending.id,p_actor_user_id);
    if not (repaired ->> 'ok')::boolean then
      return jsonb_build_object('ok',false,'code','initial_credential_in_progress');
    end if;
    if pending.operation = 'complete' then
      -- Preserve the database-only completion repair; do not raise/roll it back
      -- just because this concurrent Owner request is no longer eligible.
      return jsonb_build_object('ok',false,'code','initial_credential_not_eligible');
    end if;
    select * into c from public.account_governance_commands where id = p_command_id;
    select * into g from public.center_access_governance where center_id = c.center_id;
  end if;
  select * into m from public.center_members where id = c.target_membership_id for update;
  select * into gate from public.account_credential_gates where membership_id = c.target_membership_id for update;
  if g.status is distinct from 'active' or g.canonical_admin_membership_id is not null
     or g.governance_version is distinct from c.expected_governance_version
     or c.state <> 'prepared' or c.stage <> 'awaiting_credential'
     or (c.expires_at is not null and c.expires_at <= clock_timestamp())
     or m.center_id is distinct from c.center_id or m.user_id is distinct from c.target_user_id
     or m.role is distinct from 'center_admin' or m.status is distinct from 'pending_credential'
     or gate.center_id is distinct from c.center_id or gate.user_id is distinct from c.target_user_id
     or gate.command_id is distinct from c.id or gate.credential_state is distinct from 'temporary'
     or (select count(*) from public.center_members where user_id = c.target_user_id) <> 1
     or (select count(*) from public.account_governance_commands where center_id = c.center_id
         and action = 'provision_admin' and state in ('prepared','repair_required')) <> 1 then
    raise exception 'arg2_initial_credential_not_eligible';
  end if;
  if p_operation = 'reissue' then
    if p_governance_version is distinct from g.governance_version
       or p_membership_version is distinct from m.membership_version
       or p_credential_version is distinct from gate.credential_version then
      raise exception 'arg2_credential_version_stale';
    end if;
    update public.account_credential_gates set credential_version = credential_version + 1
      where membership_id = m.id returning * into gate;
  else
    -- Signed session ID comes from an Auth-verified JWT, never the request body.
    -- Session creation, not refreshed JWT iat, proves login after the last issue.
    if p_session_id is null or not exists (select 1 from auth.sessions
      where id = p_session_id and user_id = c.target_user_id and created_at > gate.updated_at) then
      raise exception 'arg2_initial_credential_fresh_login_required';
    end if;
  end if;
  insert into public.account_initial_credential_attempts(command_id,request_id,operation,actor_user_id,intent,generation)
    values(c.id,p_request_id,p_operation,p_actor_user_id,intent,gate.credential_version) returning * into a;
  perform public.arg2_internal_append_event(c.id,'INITIAL_CREDENTIAL_CLAIMED',p_actor_user_id,c.target_user_id,
    jsonb_build_object('attempt_id',a.id,'operation',a.operation,'generation',a.generation));
  return jsonb_build_object('ok',true,'replayed',false,'attempt_id',a.id,
    'target_user_id',c.target_user_id,'center_id',c.center_id,'generation',a.generation);
end;
$$;

create function public.arg2_list_center_account_lifecycle(p_center_ids text[],p_actor_user_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  base jsonb; row jsonb; rows jsonb := '[]'::jsonb; candidate jsonb; n integer;
begin
  perform public.arg2_internal_require_service_role();
  base := public.arg2_initial_private_list(p_center_ids,p_actor_user_id);
  for row in select value from jsonb_array_elements(base -> 'centers') loop
    if row ->> 'capability' = 'ready' and not (row -> 'admin' ->> 'exists')::boolean then
      select count(*) into n from public.account_governance_commands
        where center_id = row ->> 'center_id' and action = 'provision_admin' and state in ('prepared','repair_required');
      candidate := null;
      if n = 1 then
        select jsonb_build_object('exists',true,'state',m.status,'membership_status',m.status,
          'user_id',m.user_id,'membership_id',m.id,'membership_version',m.membership_version,
          'credential_state',gate.credential_state,'credential_version',gate.credential_version,
          'command_id',c.id,'command_state',c.state,'command_stage',c.stage,'command_action',c.action,
          'initial_credential_attempt_state',coalesce(a.state,'none'),
          'can_reissue_initial_credential',c.state = 'prepared' and c.stage = 'awaiting_credential'
            and (c.expires_at is null or c.expires_at > clock_timestamp())
            and c.expected_governance_version = (row ->> 'governance_version')::bigint
            and (select count(*) from public.center_members where user_id = m.user_id) = 1
            and (a.id is null or exists (select 1 from auth.users u where u.id = m.user_id
                 and u.raw_app_meta_data ->> 'ichess_initial_credential_attempt' = a.id::text)))
        into candidate from public.account_governance_commands c
        join public.center_members m on m.id = c.target_membership_id and m.center_id = c.center_id
          and m.user_id = c.target_user_id and m.role = 'center_admin' and m.status = 'pending_credential'
        join public.account_credential_gates gate on gate.membership_id = m.id and gate.command_id = c.id
          and gate.center_id = c.center_id and gate.user_id = m.user_id and gate.credential_state = 'temporary'
        left join public.account_initial_credential_attempts a on a.command_id = c.id and a.state = 'claimed'
        where c.center_id = row ->> 'center_id' and c.action = 'provision_admin' and c.state in ('prepared','repair_required');
      end if;
      if n > 0 or exists (select 1 from public.center_members where center_id = row ->> 'center_id'
        and role = 'center_admin' and status = 'pending_credential') then
        row := jsonb_set(row,'{admin}',coalesce(candidate,jsonb_build_object(
          'exists',true,'state','initial_credential_review_required','can_reissue_initial_credential',false)));
      end if;
    end if;
    rows := rows || jsonb_build_array(row);
  end loop;
  return jsonb_build_object('ok',true,'centers',rows);
end;
$$;

create function public.arg2_prepare_lifecycle_command(
  p_center_id text,p_request_id text,p_action text,p_intent_hash text,p_actor_user_id uuid,
  p_expected_governance_version bigint,p_target_membership_id uuid default null,
  p_expected_membership_version integer default null,p_target_email_hash text default null,
  p_target_email_masked text default null,p_expires_at timestamptz default null,p_safe_context jsonb default '{}'::jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.arg2_internal_require_service_role();
  if p_action = 'provision_admin' then
    perform public.arg2_internal_assert_owner(p_center_id,p_actor_user_id);
    if exists (select 1 from public.account_governance_commands where center_id = p_center_id
      and action = 'provision_admin' and state in ('prepared','repair_required')
      and request_id <> btrim(p_request_id)) then raise exception 'arg2_initial_provision_already_open'; end if;
    if exists (select 1 from public.center_members where center_id = p_center_id and role = 'center_admin'
      and status = 'pending_credential') and not exists (select 1 from public.account_governance_commands
      where center_id = p_center_id and request_id = btrim(p_request_id) and action = 'provision_admin') then
      raise exception 'arg2_initial_provision_already_open';
    end if;
  end if;
  return public.arg2_initial_private_prepare(p_center_id,p_request_id,p_action,p_intent_hash,p_actor_user_id,
    p_expected_governance_version,p_target_membership_id,p_expected_membership_version,p_target_email_hash,
    p_target_email_masked,p_expires_at,p_safe_context);
end;
$$;

create function public.arg2_register_created_identity(p_command_id uuid,p_target_user_id uuid,p_target_email_hash text,p_external_receipt_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.account_governance_commands%rowtype;
begin
  perform public.arg2_internal_require_service_role();
  select * into c from public.account_governance_commands where id = p_command_id for update;
  if c.action = 'provision_admin' and c.target_user_id is not null then
    raise exception 'arg2_use_initial_credential_reissue';
  end if;
  return public.arg2_initial_private_register(p_command_id,p_target_user_id,p_target_email_hash,p_external_receipt_hash);
end;
$$;

create function public.arg2_complete_credential_change(p_command_id uuid,p_target_user_id uuid,p_external_receipt_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.arg2_internal_require_service_role();
  if exists (select 1 from public.account_governance_commands where id = p_command_id and action = 'provision_admin') then
    raise exception 'arg2_initial_credential_claim_required';
  end if;
  return public.arg2_initial_private_complete(p_command_id,p_target_user_id,p_external_receipt_hash);
end;
$$;

revoke all on function public.arg2_claim_initial_credential(uuid,uuid,text,text,text,uuid,bigint,integer,bigint,uuid) from public,anon,authenticated;
revoke all on function public.arg2_finish_initial_credential(uuid,uuid) from public,anon,authenticated;
revoke all on function public.arg2_list_center_account_lifecycle(text[],uuid) from public,anon,authenticated;
revoke all on function public.arg2_prepare_lifecycle_command(text,text,text,text,uuid,bigint,uuid,integer,text,text,timestamptz,jsonb) from public,anon,authenticated;
revoke all on function public.arg2_register_created_identity(uuid,uuid,text,text) from public,anon,authenticated;
revoke all on function public.arg2_complete_credential_change(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.arg2_claim_initial_credential(uuid,uuid,text,text,text,uuid,bigint,integer,bigint,uuid) to service_role;
grant execute on function public.arg2_finish_initial_credential(uuid,uuid) to service_role;
grant execute on function public.arg2_list_center_account_lifecycle(text[],uuid) to service_role;
grant execute on function public.arg2_prepare_lifecycle_command(text,text,text,text,uuid,bigint,uuid,integer,text,text,timestamptz,jsonb) to service_role;
grant execute on function public.arg2_register_created_identity(uuid,uuid,text,text) to service_role;
grant execute on function public.arg2_complete_credential_change(uuid,uuid,text) to service_role;

commit;
