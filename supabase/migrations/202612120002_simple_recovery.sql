begin;

create table ichess_private.recovery_history (
  id bigint generated always as identity primary key,
  center_id text not null,
  module text not null,
  relation regclass not null,
  key_column text not null,
  record_id text not null,
  kind text not null,
  actor_id uuid,
  actor_name text,
  changed_at timestamptz not null default clock_timestamp(),
  transaction_id bigint not null default txid_current(),
  operation text not null check (operation in ('INSERT','UPDATE','DELETE','RESTORE','PURGE')),
  before_state jsonb,
  after_state jsonb,
  previous_enrollments jsonb,
  purged_at timestamptz,
  purged_local_id text,
  purged_code text,
  restored_event_id bigint references ichess_private.recovery_history(id),
  unique (transaction_id, relation, center_id, record_id)
);
create index recovery_history_center_idx on ichess_private.recovery_history(center_id, id desc);
create index recovery_history_record_idx on ichess_private.recovery_history(center_id, relation, record_id, id desc);
create unique index recovery_purged_student_id_idx on ichess_private.recovery_history(center_id, purged_local_id)
  where operation = 'PURGE' and purged_local_id is not null;
alter table ichess_private.recovery_history enable row level security;
revoke all on ichess_private.recovery_history from public, anon, authenticated, service_role;

create function ichess_private.capture_recovery_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_before jsonb;
  v_after jsonb;
  v_row jsonb;
  v_module text := tg_argv[0];
  v_key text := tg_argv[1];
  v_kind text := tg_argv[2];
  v_fields text[] := string_to_array(nullif(tg_argv[3], ''), ',');
  v_record_id text;
  v_center text;
  v_actor uuid := auth.uid();
  v_actor_name text;
  v_operation text := tg_op;
  v_enrollments jsonb;
begin
  if tg_op <> 'INSERT' then v_before := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then v_after := to_jsonb(new); end if;
  v_row := coalesce(v_after, v_before);
  v_center := v_row->>'center_id';
  v_record_id := case when v_key = 'occurrence' then
    jsonb_build_array(v_row->>'schedule_session_local_id', v_row->>'occurrence_date')::text
    else v_row->>v_key end;
  if v_kind = 'core' then
    v_kind := v_row->>'entity_type';
    v_module := case v_kind
      when 'student' then 'hoc-vien'
      when 'class_session' then 'thoi-khoa-bieu'
      when 'schedule_session' then 'thoi-khoa-bieu'
      when 'attendance_record' then 'bang-diem-danh'
      when 'tuition_record_package' then 'hoc-phi'
      when 'session_report' then 'thoi-khoa-bieu'
    end;
    if v_module is null then return null; end if;
    if v_kind = 'student' and v_before is not null then
      select coalesce(jsonb_agg(jsonb_build_object('class_session_id', e.class_session_local_id,
        'weekdays', e.weekdays) order by e.class_session_local_id), '[]'::jsonb)
      into v_enrollments from public.center_student_recurring_enrollments e
      where e.center_id = v_center and e.student_local_id = v_row->>'local_id' and e.ended_at is null;
    end if;
  end if;

  if v_fields is not null then
    select jsonb_object_agg(key, value) into v_before from jsonb_each(v_before) where key = any(v_fields);
    select jsonb_object_agg(key, value) into v_after from jsonb_each(v_after) where key = any(v_fields);
  end if;
  if v_before is not distinct from v_after then return null; end if;
  if tg_op = 'UPDATE' then
    if (v_before->>'deleted_at' is null and v_after->>'deleted_at' is not null)
       or (v_kind in ('enrollment','enrollment_link') and v_before->>'ended_at' is null and v_after->>'ended_at' is not null)
       or (v_before->>'status' is distinct from v_after->>'status' and lower(v_after->>'status') in ('archived','voided'))
       or (v_before->>'is_active' = 'true' and v_after->>'is_active' = 'false') then
      v_operation := 'DELETE';
    elsif v_before->>'deleted_at' is not null and v_after->>'deleted_at' is null then
      v_operation := 'INSERT';
    end if;
  end if;
  select coalesce(nullif(to_jsonb(m)->>'display_name',''), nullif(to_jsonb(m)->>'member_label','')) into v_actor_name
  from public.center_members m where m.center_id = v_center and m.user_id = v_actor
  order by (m.status = 'active') desc, m.id limit 1;

  -- Some existing commands update a row more than once (e.g. profile and
  -- receipt settings). Keep the original preimage and the final postimage.
  insert into ichess_private.recovery_history as h
    (center_id,module,relation,key_column,record_id,kind,actor_id,actor_name,operation,before_state,after_state,previous_enrollments)
  values (v_center,v_module,tg_relid,v_key,v_record_id,v_kind,v_actor,v_actor_name,v_operation,v_before,v_after,v_enrollments)
  on conflict (transaction_id,relation,center_id,record_id) do update
    set after_state = excluded.after_state,
        operation = case when excluded.operation = 'UPDATE' then h.operation else excluded.operation end;
  return null;
end $$;

-- Restricted CRM and document snapshots store the business preview only;
-- protected evidence, cryptographic material and document snapshots stay in their own tables.
do $$
declare t record;
begin
  for t in select * from (values
    ('center_cloud_entities','','id','core',null),
    ('center_student_enrollment_sets','hoc-vien','student_local_id','enrollment','center_id,student_local_id,version,ended_at'),
    ('center_student_recurring_enrollments','hoc-vien','id','enrollment_link','id,student_local_id,class_session_local_id,weekdays,enrollment_set_version,ended_at'),
    ('center_schedule_occurrences','thoi-khoa-bieu','occurrence','occurrence',null),
    ('center_class_teacher_assignments','thoi-khoa-bieu','id','assignment',null),
    ('center_calendar_items_authoritative','thoi-khoa-bieu','id','calendar',null),
    ('center_calendar_tags_authoritative','thoi-khoa-bieu','id','calendar_tag',null),
    ('center_operational_attendance_notes','bang-diem-danh','id','attendance_note',null),
    ('center_attendance_occurrence_notes','bang-diem-danh','id','occurrence_note',null),
    ('center_attendance_cycle_checkpoints','bang-diem-danh','cycle_id','attendance_checkpoint',null),
    ('center_makeup_bookings','bang-diem-danh','id','makeup',null),
    ('center_tuition_package_cycles','hoc-phi','id','cycle',null),
    ('center_tuition_package_catalog','hoc-phi','id','package',null),
    ('center_tuition_receipts','hoc-phi','id','receipt','id,receipt_number,receipt_status,version,student_local_id,business_date,finance_transaction_id,amount_received_minor,tuition_allocation_minor,invalidated_at'),
    ('center_tuition_receipt_revisions','hoc-phi','id','receipt_revision','id,receipt_id,revision_number,created_at'),
    ('center_tuition_notices','hoc-phi','id','notice','id,student_local_id,target_cycle_id,status,version,created_at'),
    ('finance_transaction','so-quy-thu-chi','id','finance',null),
    ('finance_category','so-quy-thu-chi','id','finance_category',null),
    ('finance_cashbook_settings','so-quy-thu-chi','center_id','cashbook',null),
    ('finance_reconciliation','so-quy-thu-chi','id','reconciliation',null),
    ('finance_transaction_attachment_binding','so-quy-thu-chi','id','finance_attachment',null),
    ('center_inventory_items','kho-hang','id','inventory',null),
    ('center_inventory_movements','kho-hang','id','stock_movement',null),
    ('center_inventory_requests','kho-hang','id','inventory_request',null),
    ('center_inventory_cycle_counts','kho-hang','id','inventory_count',null),
    ('crm_case_appointment','khach-hang','appointment_id','appointment',null),
    ('crm_case_shared_state','khach-hang','consultation_case_id','crm_state','consultation_case_id,local_source_id,safe_state,state_version,updated_at'),
    ('consultation_case','khach-hang','consultation_case_id','crm_case','consultation_case_id,primary_contact_id,status,case_version,safe_case_summary,interest_summary,updated_at'),
    ('consultation_case_candidate_student','khach-hang','candidate_student_id','crm_candidate','candidate_student_id,consultation_case_id,display_name_evidence,candidate_version,candidate_status,learning_need_summary,updated_at'),
    ('crm_contact','khach-hang','crm_contact_id','crm_contact','crm_contact_id,display_name,contact_version,contact_status,updated_at'),
    ('crm_care_log','khach-hang','care_log_id','care_log','care_log_id,consultation_case_id,care_action_code,contact_outcome,safe_summary,created_at'),
    ('crm_contact_student_operational_link','khach-hang','link_id','crm_student_link','link_id,crm_contact_id,student_local_id,link_status,link_version'),
    ('center_operational_profiles','cai-dat-co-so','center_id','profile',null)
  ) as target(table_name,module,key_column,kind,fields) loop
    execute format('create trigger capture_recovery_change after insert or update or delete on public.%I '
      || 'for each row execute function ichess_private.capture_recovery_change(%L,%L,%L,%L)',
      t.table_name,t.module,t.key_column,t.kind,coalesce(t.fields,''));
  end loop;
end $$;

create function ichess_private.recovery_limit(e ichess_private.recovery_history) returns text
language sql immutable set search_path = '' as $$
  select case
    when e.purged_at is not null then 'PURGED'
    when e.operation = 'RESTORE' and not coalesce(
      (e.kind = 'student' and e.after_state->>'deleted_at' is not null)
      or (e.kind = 'calendar' and e.after_state->>'status' = 'ARCHIVED'), false) then 'RESTORE_EVENT'
    when e.after_state is null then 'PHYSICAL_DELETE'
    when e.operation = 'DELETE' and e.before_state is null then 'BUSINESS_RULE'
    when e.kind = 'finance' and (e.after_state->>'source_module' <> 'manual' or e.after_state->>'status' <> 'POSTED') then 'FINANCIAL_DOCUMENT'
    when e.kind = 'inventory' and e.before_state is not null
        and e.before_state->'quantity' is distinct from e.after_state->'quantity' then 'STOCK_MOVEMENT'
    when e.kind = 'attendance_record' and (e.after_state#>>'{payload,attendanceAuthority}' is distinct from 'v2.3-occurrence-v1'
        or (e.before_state is not null and e.before_state->>'deleted_at' is null
          and coalesce(e.before_state#>>'{payload,attendanceStatus}','') not in ('present','absent','makeup'))) then 'ATTENDANCE_CONTEXT'
    when e.kind in ('profile','attendance_note','crm_state') and e.before_state is null then 'BUSINESS_RULE'
    when e.kind in ('student','class_session','schedule_session','attendance_record','calendar','attendance_note',
      'finance','inventory','appointment','crm_state','profile','package') then null
    when e.kind in ('receipt','receipt_revision','notice','reconciliation','cycle','tuition_record_package') then 'FINANCIAL_DOCUMENT'
    when e.kind in ('stock_movement','inventory_count','inventory_request') then 'STOCK_MOVEMENT'
    else 'BUSINESS_RULE'
  end
$$;

create function ichess_private.student_recovery_range(e ichess_private.recovery_history, latest ichess_private.recovery_history) returns boolean
language sql stable set search_path = '' as $$
  select e.kind = 'student' and e.operation = 'UPDATE' and e.actor_id is not null
    and e.before_state->>'deleted_at' is null and e.after_state->>'deleted_at' is null
    and exists (select 1 from jsonb_each((e.before_state->'payload') - 'updatedAt') f
      where (e.after_state->'payload')->f.key is distinct from f.value)
    and not exists (
      select 1 from ichess_private.recovery_history h
      where h.center_id = e.center_id and h.relation = e.relation and h.record_id = e.record_id
        and h.id > e.id and h.id <= latest.id
        and (h.operation <> 'UPDATE' or h.actor_id is distinct from e.actor_id
          or h.previous_enrollments is distinct from e.previous_enrollments
          or exists (select 1 from jsonb_object_keys((h.before_state->'payload') || (h.after_state->'payload')) k(key)
            where k.key <> 'updatedAt'
              and (h.before_state->'payload')->k.key is distinct from (h.after_state->'payload')->k.key
              and (e.before_state->'payload')->k.key is not distinct from (e.after_state->'payload')->k.key))
    )
    and coalesce(e.previous_enrollments,'[]'::jsonb) = (
      select coalesce(jsonb_agg(jsonb_build_object('class_session_id',r.class_session_local_id,'weekdays',r.weekdays)
        order by r.class_session_local_id),'[]'::jsonb)
      from public.center_student_recurring_enrollments r
      where r.center_id = e.center_id and r.student_local_id = e.after_state->>'local_id' and r.ended_at is null
    )
$$;

create function public.list_recovery_history(
  p_center_id text, p_module text default null, p_actor_id uuid default null,
  p_operation text default null, p_from timestamptz default null, p_until timestamptz default null,
  p_before_id bigint default null
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_events jsonb; v_actors jsonb;
begin
  if not ichess_private.owner_control_is_owner() or not ichess_private.owner_control_center_visible(p_center_id) then
    raise exception using errcode = '42501', message = 'recovery_owner_required';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', h.id::text, 'module', h.module, 'record_id', h.record_id, 'kind', h.kind,
    'changed_at', h.changed_at, 'operation', h.operation, 'actor_id', h.actor_id, 'actor_name', h.actor_name,
    'before', h.before_state, 'after', h.after_state, 'previous_enrollments', h.previous_enrollments,
    'restored_event_id', h.restored_event_id::text, 'purged_code', h.purged_code,
    'review_id', case when eligible.historical then (latest.event).id::text end,
    'current', case when eligible.historical then (latest.event).after_state end,
    'limit', coalesce(ichess_private.recovery_limit(h), case when (latest.event).id > h.id and not eligible.historical then 'NEWER_CHANGE' end)
  ) order by h.id desc), '[]'::jsonb) into v_events
  from (select * from ichess_private.recovery_history
    where center_id = p_center_id and (p_before_id is null or id < p_before_id)
      and (p_module is null or module = p_module) and (p_actor_id is null or actor_id = p_actor_id)
      and (p_operation is null or operation = p_operation)
      and (p_from is null or changed_at >= p_from) and (p_until is null or changed_at < p_until)
    order by id desc limit 100) h
  cross join lateral (select newer as event from ichess_private.recovery_history newer
    where newer.center_id = h.center_id and newer.relation = h.relation and newer.record_id = h.record_id
    order by newer.id desc limit 1) latest
  cross join lateral (select case when (latest.event).id > h.id and ichess_private.recovery_limit(h) is null
    then coalesce(ichess_private.student_recovery_range(h, latest.event),false) else false end historical) eligible;
  select coalesce(jsonb_agg(jsonb_build_object('id', a.actor_id, 'name', a.actor_name) order by a.actor_name, a.actor_id), '[]'::jsonb)
  into v_actors from (select distinct on (actor_id) actor_id, actor_name
    from ichess_private.recovery_history where center_id = p_center_id and actor_id is not null
    order by actor_id, id desc) a;
  return jsonb_build_object('events', v_events, 'actors', v_actors);
end $$;

create function ichess_private.reverse_recovery_event(e ichess_private.recovery_history, p_review_id text) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_current jsonb;
  v_old jsonb := e.before_state;
  v_change jsonb;
  v_command jsonb;
  v_request uuid := gen_random_uuid();
  v_local text := e.after_state->>'local_id';
  v_payload jsonb := coalesce(v_old, e.after_state)->'payload';
  v_version bigint := coalesce((e.after_state->>'version')::bigint, (e.after_state->>'entity_version')::bigint);
  v_enrollment_version bigint;
  v_undo_insert boolean := e.operation = 'INSERT';
  v_member uuid;
  v_case_version integer;
  v_case_history ichess_private.recovery_history;
  v_candidate_version integer;
  v_latest ichess_private.recovery_history;
begin
  if e.operation = 'RESTORE' then e.operation := 'DELETE'; end if;
  if e.kind = 'student' then
    perform pg_advisory_xact_lock(hashtextextended('v2.2.student|' || e.center_id || '|' || v_local, 0));
  end if;
  execute format('select to_jsonb(t) from %s t where center_id = $1 and %I = %L for update', e.relation, e.key_column, e.record_id)
    into v_current using e.center_id;
  if p_review_id is not null then
    select * into v_latest from ichess_private.recovery_history h where h.center_id = e.center_id
      and h.relation = e.relation and h.record_id = e.record_id order by h.id desc limit 1;
    if v_latest.id::text is distinct from p_review_id or v_latest.id <= e.id
        or not coalesce(ichess_private.student_recovery_range(e,v_latest),false) then
      return jsonb_build_object('ok',false,'limit','NEWER_CHANGE');
    end if;
    e.id := v_latest.id;
    e.transaction_id := v_latest.transaction_id;
    e.after_state := v_latest.after_state;
    v_version := (e.after_state->>'entity_version')::bigint;
  end if;
  if (select jsonb_object_agg(key, value) from jsonb_each(v_current) where e.after_state ? key)
      is distinct from e.after_state or exists (
    select 1 from ichess_private.recovery_history h where h.center_id = e.center_id and h.relation = e.relation
      and h.record_id = e.record_id and h.id > e.id
  ) then return jsonb_build_object('ok',false,'limit','NEWER_CHANGE'); end if;

  v_command := coalesce(v_old, v_current) || jsonb_build_object('expected_version', v_version);
  case e.kind
    when 'student' then
      if exists (select 1 from ichess_private.recovery_history h where h.center_id = e.center_id
          and h.kind = 'enrollment' and h.record_id = v_local and h.id > e.id and h.transaction_id <> e.transaction_id) then
        return jsonb_build_object('ok',false,'limit','NEWER_CHANGE');
      end if;
      select s.version into v_enrollment_version from public.center_student_enrollment_sets s
        where s.center_id = e.center_id and s.student_local_id = v_local;
      if v_undo_insert and (
        exists (select 1 from public.center_cloud_entities r where r.center_id = e.center_id and r.deleted_at is null
          and ((r.entity_type in ('attendance_record','tuition_record_package') and r.payload->>'studentId' = v_local)
            or (r.entity_type = 'schedule_session' and (r.payload->'studentIds') ? v_local)))
        or exists (select 1 from public.center_tuition_package_cycles c where c.center_id = e.center_id and c.student_local_id = v_local)
        or exists (select 1 from public.finance_transaction f where f.center_id = e.center_id and f.source_student_id = v_local)
        or exists (select 1 from public.crm_contact_student_operational_link l where l.center_id = e.center_id and l.student_local_id = v_local)
        or exists (select 1 from public.center_makeup_bookings b where b.center_id = e.center_id and b.student_local_id = v_local)
        or exists (select 1 from public.center_inventory_requests r where r.center_id = e.center_id and r.linked_student_id = v_local)
        or exists (select 1 from public.center_operational_attendance_notes n where n.center_id = e.center_id and n.student_local_id = v_local)
        or exists (select 1 from public.center_attendance_occurrence_notes n where n.center_id = e.center_id and n.student_local_id = v_local)
        or exists (select 1 from public.center_schedule_occurrences o where o.center_id = e.center_id and v_local = any(o.roster_student_ids))
      ) then return jsonb_build_object('ok',false,'limit','DEPENDENCY'); end if;
      -- Rows created before canonical enrollments may still carry their roster in the payload.
      if not v_undo_insert and exists (select 1 where coalesce(e.previous_enrollments,'[]'::jsonb) = '[]'::jsonb
        and (coalesce(v_payload->'classSessionIds','[]'::jsonb) <> '[]'::jsonb
          or coalesce(v_payload->'recurringEnrollments','[]'::jsonb) <> '[]'::jsonb)) then
        return jsonb_build_object('ok',false,'limit','DEPENDENCY');
      end if;
      return public.v2_2_mutate_student_with_enrollments(e.center_id, v_local, v_version,
        v_payload, coalesce(v_enrollment_version,0), coalesce(e.previous_enrollments,'[]'::jsonb), v_request,
        case when v_undo_insert then 'DELETE' else 'UPSERT' end);
    when 'class_session', 'schedule_session' then
      if (e.kind = 'schedule_session' and exists (select 1 from public.center_cloud_entities a
        where a.center_id = e.center_id and a.entity_type in ('attendance_record','session_report')
          and coalesce(a.payload->>'scheduleSessionId', a.payload->>'sessionId') = v_local))
        or exists (select 1 from public.center_schedule_occurrences o where o.center_id = e.center_id
          and case e.kind when 'class_session' then o.class_session_local_id else o.schedule_session_local_id end = v_local) then
        return jsonb_build_object('ok',false,'limit','DEPENDENCY');
      end if;
      return public.c5_1_mutate_core_entity(e.center_id, e.kind, v_local, v_version, v_payload, v_request,
        case when v_undo_insert then 'DELETE' else 'UPSERT' end);
    when 'attendance_record' then
      v_change := jsonb_build_object('studentId', v_payload->>'studentId',
        'scheduleSessionId', v_payload->>'scheduleSessionId', 'occurrenceDate', v_payload->>'date',
        'action', case when v_undo_insert then 'UNMARK' else 'SET' end,
        'expectedRecords', case when v_current->>'deleted_at' is null
          then jsonb_build_array(jsonb_build_object('localId', v_local, 'version', v_version)) else '[]'::jsonb end);
      if not v_undo_insert then
        v_change := v_change || jsonb_build_object('attendanceStatus', v_payload->>'attendanceStatus',
          'absenceReason', v_payload->>'absenceReason', 'makeupForAttendanceLocalId', v_payload->>'makeupForAttendanceLocalId');
      end if;
      return public.v2_9_mutate_attendance_batch(e.center_id,
        jsonb_build_object('operation','SAVE_ATTENDANCE','changes',jsonb_build_array(v_change)),v_request);
    when 'profile' then
      return public.v2_1_mutate_center_settings(e.center_id,v_command || jsonb_build_object('operation','UPDATE_CENTER_PROFILE'),v_request);
    when 'package' then
      return public.v2_1_mutate_center_settings(e.center_id,v_command || jsonb_build_object(
        'operation',case when v_undo_insert or e.operation = 'DELETE' then 'SET_TUITION_PACKAGE_STATUS' else 'UPDATE_TUITION_PACKAGE' end,
        'package_id',e.record_id,'is_active',not v_undo_insert and (v_old->>'is_active')::boolean),v_request);
    when 'finance' then
      if exists (select 1 from public.finance_transaction_attachment_binding b where b.center_id = e.center_id
          and b.transaction_id = e.record_id::uuid and b.unbound_at is null) then
        return jsonb_build_object('ok',false,'limit','DEPENDENCY');
      end if;
      return public.c5_4_mutate_finance_shared_truth(e.center_id,v_command || jsonb_build_object(
        'operation',case when v_undo_insert then 'VOID_TRANSACTION' else 'UPDATE_TRANSACTION' end,
        'transaction_id',e.record_id,'attachment_action','KEEP'),v_request);
    when 'inventory' then
      if v_undo_insert and exists (select 1 from public.center_inventory_movements m where m.center_id = e.center_id and m.item_id = e.record_id::uuid) then
        return jsonb_build_object('ok',false,'limit','DEPENDENCY');
      end if;
      if e.operation <> 'DELETE' then
        return public.c5_6_mutate_inventory_shared_truth(e.center_id,v_command || jsonb_build_object(
          'operation',case when v_undo_insert then 'ARCHIVE_ITEM' else 'UPDATE_ITEM' end,'item_id',e.record_id),v_request);
      end if;
      select m.id into strict v_member from public.v2_2_internal_active_membership(e.center_id,auth.uid()) m;
      update public.center_inventory_items set status = 'active', archived_at = null,
        version = version + 1, updated_by_user_id = auth.uid(), updated_by_membership_id = v_member, updated_at = clock_timestamp()
      where center_id = e.center_id and id = e.record_id::uuid;
    when 'calendar' then
      if e.operation <> 'DELETE' then
        return public.c5_7_mutate_calendar_notes_shared_truth(e.center_id,v_command || jsonb_build_object(
          'operation',case when v_undo_insert then 'ARCHIVE_CALENDAR_ITEM' else 'UPDATE_CALENDAR_ITEM' end,'item_id',e.record_id),v_request);
      end if;
      if v_old->>'tag_id' is not null then
        perform 1 from public.center_calendar_tags_authoritative t where t.center_id = e.center_id
          and t.id = (v_old->>'tag_id')::uuid and t.status = 'ACTIVE' for share;
        if not found then return jsonb_build_object('ok',false,'limit','DEPENDENCY'); end if;
      end if;
      select m.id into strict v_member from public.v2_2_internal_active_membership(e.center_id,auth.uid()) m;
      update public.center_calendar_items_authoritative set status = 'ACTIVE', archived_at = null,
        version = version + 1, updated_by_user_id = auth.uid(), updated_by_membership_id = v_member,
        updated_by_role = 'owner', updated_at = clock_timestamp()
      where center_id = e.center_id and id = e.record_id::uuid;
    when 'attendance_note' then
      return public.c5_7_mutate_calendar_notes_shared_truth(e.center_id,v_command || jsonb_build_object(
        'operation',case v_old->>'note_kind' when 'ATTENDANCE_ADVISORY' then 'UPSERT_ATTENDANCE_ADVISORY_NOTE' else 'UPSERT_ATTENDANCE_BOARD_NOTE' end,
        'note_id',e.record_id),v_request);
    when 'appointment' then
      select c.case_version into v_case_version from public.consultation_case c
        where c.center_id = e.center_id and c.consultation_case_id = (v_current->>'consultation_case_id')::uuid;
      return public.c5_3_mutate_crm_shared_truth(e.center_id,jsonb_build_object('operation','UPSERT_APPOINTMENT',
        'case_id',v_current->>'consultation_case_id','expected_case_version',v_case_version,
        'appointment',v_command || jsonb_build_object('expected_version',v_current->'appointment_version',
          'status',case when v_undo_insert then 'CANCELLED' else v_old->>'appointment_status' end,
          'location',v_command->>'safe_location','note',v_command->>'safe_note')),v_request);
    when 'crm_state' then
      select * into v_case_history from ichess_private.recovery_history h
        where h.center_id = e.center_id and h.kind = 'crm_case' and h.record_id = e.record_id
          and h.transaction_id = e.transaction_id;
      select c.case_version into v_case_version from public.consultation_case c
        where c.center_id = e.center_id and c.consultation_case_id = e.record_id::uuid;
      if v_case_history.before_state is null or v_case_version is distinct from (v_case_history.after_state->>'case_version')::integer then
        return jsonb_build_object('ok',false,'limit','NEWER_CHANGE');
      end if;
      select c.candidate_version into v_candidate_version from public.consultation_case_candidate_student c
        where c.center_id = e.center_id and c.consultation_case_id = e.record_id::uuid and c.candidate_status <> 'DISCARDED'
        order by c.created_at, c.candidate_student_id limit 1;
      return public.c5_3_mutate_crm_shared_truth(e.center_id,jsonb_build_object('operation','SAVE_CASE',
        'case_id',e.record_id,'expected_case_version',v_case_version,'expected_state_version',v_current->'state_version',
        'expected_candidate_version',coalesce(v_candidate_version,0),'local_source_id',v_old->>'local_source_id',
        'safe_state',v_old->'safe_state','safe_summary',v_case_history.before_state->>'safe_case_summary',
        'interest_summary',v_case_history.before_state->>'interest_summary'),v_request);
    else return jsonb_build_object('ok',false,'limit','BUSINESS_RULE');
  end case;
  return jsonb_build_object('ok',true);
end $$;

create function public.restore_recovery_events(p_center_id text, p_event_ids bigint[], p_reviewed jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = '' set lock_timeout = '1500ms' as $$
declare
  v_id bigint;
  v_event ichess_private.recovery_history;
  v_result jsonb;
  v_limit text;
  v_items jsonb := '[]'::jsonb;
begin
  if not ichess_private.owner_control_is_owner() or not ichess_private.owner_control_center_visible(p_center_id) then
    raise exception using errcode = '42501', message = 'recovery_owner_required';
  end if;
  if coalesce(cardinality(p_event_ids),0) not between 1 and 100 then
    raise exception using errcode = '22023', message = 'recovery_invalid_selection';
  end if;
  for v_id in select distinct selected from unnest(p_event_ids) as selection(selected) order by selected desc loop
    select * into v_event from ichess_private.recovery_history h where h.id = v_id and h.center_id = p_center_id;
    v_limit := case when not found then 'UNAVAILABLE' else ichess_private.recovery_limit(v_event) end;
    if v_limit is null then
      begin
        v_result := ichess_private.reverse_recovery_event(v_event,p_reviewed->>v_id::text);
        if coalesce(v_result->>'ok','false') <> 'true' then
          v_limit := coalesce(v_result->>'limit', case v_result->>'outcome_code'
            when 'VERSION_STALE' then 'NEWER_CHANGE'
            when 'VERSION_CONFLICT' then 'NEWER_CHANGE'
            when 'CLOSED_PERIOD' then 'CLOSED_PERIOD'
            when 'PROTECTED_TRANSACTION' then 'FINANCIAL_DOCUMENT'
            when 'TAG_REFERENCE_DENIED' then 'DEPENDENCY'
            when 'STUDENT_REFERENCE_DENIED' then 'DEPENDENCY'
            else 'BUSINESS_RULE' end);
          raise exception using errcode = 'P0001', message = 'recovery_command_rejected';
        end if;
        update ichess_private.recovery_history h set operation = 'RESTORE', restored_event_id = v_id
          where h.transaction_id = txid_current() and h.center_id = p_center_id
            and h.id > v_id and h.restored_event_id is null;
        if not found then raise exception 'recovery_no_change'; end if;
      exception
        when lock_not_available or deadlock_detected or serialization_failure then v_limit := 'NEWER_CHANGE';
        when check_violation or foreign_key_violation or unique_violation then v_limit := 'DEPENDENCY';
        when raise_exception or insufficient_privilege or invalid_parameter_value or invalid_text_representation
          then v_limit := coalesce(v_limit,'BUSINESS_RULE');
      end;
    end if;
    v_items := v_items || jsonb_build_array(jsonb_build_object('id',v_id::text,'ok',v_limit is null,'limit',v_limit));
  end loop;
  return v_items;
end $$;

create function ichess_private.student_purge_limit(p_center text, p_id uuid, p_local text, p_payload jsonb) returns text
language sql stable set search_path = '' as $$
  select case
    when nullif(p_payload->>'code','') is not null or nullif(p_payload->>'internalCode','') is not null
      or (nullif(p_payload->>'studentCode','') is not null and not exists (
        select 1 from ichess_private.business_code_counters c where c.center_id = p_center and c.code_type = 'HV'
          and p_payload->>'studentCode' = upper(p_center) || '-HV-' || split_part(p_payload->>'studentCode','-HV-',2)
          and case when split_part(p_payload->>'studentCode','-HV-',2) ~ '^[0-9]{4,19}$'
            then split_part(p_payload->>'studentCode','-HV-',2)::numeric between 1 and c.last_number else false end
      )) then 'LEGACY_CODE'
    when exists (select 1 from public.center_cloud_entities x where x.center_id = p_center and x.id <> p_id
      and jsonb_path_exists(x.payload, '$.** ? (@ == $student)', jsonb_build_object('student',p_local)))
      or exists (select 1 from public.center_student_recurring_enrollments x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_student_enrollment_sets x where x.center_id = p_center and x.student_local_id = p_local and x.ended_at is null)
      or exists (select 1 from public.crm_contact_student_operational_link x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_tuition_package_cycles x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_tuition_initial_import_baselines x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_tuition_receipts x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.finance_transaction x where x.center_id = p_center and x.source_student_id = p_local)
      or exists (select 1 from public.center_schedule_occurrences x where x.center_id = p_center and p_local = any(x.roster_student_ids))
      or exists (select 1 from public.center_makeup_bookings x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_operational_attendance_notes x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_attendance_occurrence_notes x where x.center_id = p_center and x.student_local_id = p_local)
      or exists (select 1 from public.center_inventory_requests x where x.center_id = p_center and x.linked_student_id = p_local)
      then 'DEPENDENCY'
  end
$$;

create function ichess_private.recovery_trash(p_center text)
returns table (event_id bigint, record_id uuid, kind text, name text, deleted_at timestamptz,
  actor_id uuid, actor_name text, purge_limit text)
language sql stable set search_path = '' as $$
  select h.id, s.id, 'student', s.payload->>'fullName', s.deleted_at, coalesce(h.actor_id,s.updated_by), h.actor_name,
    case when h.id is null then 'NO_SNAPSHOT' else ichess_private.student_purge_limit(s.center_id,s.id,s.local_id,s.payload) end
  from public.center_cloud_entities s
  left join lateral (select r.* from ichess_private.recovery_history r where r.center_id = p_center
    and r.relation = 'public.center_cloud_entities'::regclass and r.record_id = s.id::text order by r.id desc limit 1) h
    on h.operation in ('DELETE','RESTORE') and h.after_state = to_jsonb(s)
  where s.center_id = p_center and s.entity_type = 'student' and s.deleted_at is not null
  union all
  select h.id, c.id, 'calendar', c.title, c.archived_at, h.actor_id, h.actor_name,
    case when nullif(c.recurrence_rule,'null'::jsonb) is not null then 'DEPENDENCY' end
  from public.center_calendar_items_authoritative c
  cross join lateral (select r.* from ichess_private.recovery_history r where r.center_id = p_center
    and r.relation = 'public.center_calendar_items_authoritative'::regclass and r.record_id = c.id::text order by r.id desc limit 1) h
  where c.center_id = p_center and c.status = 'ARCHIVED' and h.operation in ('DELETE','RESTORE') and h.after_state = to_jsonb(c)
$$;

create function public.list_recovery_trash(p_center_id text, p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not ichess_private.owner_control_is_owner() or not ichess_private.owner_control_center_visible(p_center_id) then
    raise exception using errcode = '42501', message = 'recovery_owner_required';
  end if;
  return (select jsonb_build_object('events',coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('event_id',t.event_id::text)
    order by t.deleted_at desc,t.record_id),'[]'::jsonb)) from (select * from ichess_private.recovery_trash(p_center_id)
    order by deleted_at desc,record_id limit 100 offset greatest(p_offset,0)) t);
end $$;

create function ichess_private.prevent_purged_identity_reuse() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from ichess_private.recovery_history h where h.center_id = new.center_id and h.operation = 'PURGE'
    and h.relation = tg_relid and (h.record_id = (to_jsonb(new)->>'id') or h.purged_local_id = (to_jsonb(new)->>'local_id'))) then
    raise exception 'recovery_retired_identity';
  end if;
  return new;
end $$;
create trigger prevent_purged_student_reuse before insert on public.center_cloud_entities
  for each row when (new.entity_type = 'student') execute function ichess_private.prevent_purged_identity_reuse();
create trigger prevent_purged_calendar_reuse before insert on public.center_calendar_items_authoritative
  for each row execute function ichess_private.prevent_purged_identity_reuse();

create function public.purge_recovery_trash(p_center_id text, p_event_ids bigint[]) returns jsonb
language plpgsql security definer set search_path = '' set lock_timeout = '1500ms' as $$
declare
  v_id bigint;
  v_event ichess_private.recovery_history;
  v_current jsonb;
  v_limit text;
  v_local text;
  v_results jsonb := '[]'::jsonb;
begin
  if not ichess_private.owner_control_is_owner() or not ichess_private.owner_control_center_visible(p_center_id) then
    raise exception using errcode = '42501', message = 'recovery_owner_required';
  end if;
  if coalesce(cardinality(p_event_ids),0) not between 1 and 100 or array_position(p_event_ids,null) is not null then
    raise exception using errcode = '22023', message = 'recovery_invalid_selection';
  end if;
  for v_id in select distinct id from unnest(p_event_ids) id order by id loop
    v_limit := null;
    select * into v_event from ichess_private.recovery_history where id = v_id and center_id = p_center_id;
    if not found or v_event.kind not in ('student','calendar') or v_event.operation not in ('DELETE','RESTORE') or v_event.purged_at is not null then
      v_limit := 'UNAVAILABLE';
    else
      begin
        if v_event.kind = 'student' then
          v_local := v_event.after_state->>'local_id';
          perform pg_advisory_xact_lock(hashtextextended('v2.2.student|' || p_center_id || '|' || v_local,0));
          -- Protect references that are stored as business keys instead of SQL foreign keys.
          lock table public.center_cloud_entities,public.center_student_enrollment_sets,public.center_student_recurring_enrollments,
            public.crm_contact_student_operational_link,public.center_tuition_package_cycles,public.center_tuition_initial_import_baselines,
            public.center_tuition_receipts,public.finance_transaction,public.center_schedule_occurrences,public.center_makeup_bookings,
            public.center_operational_attendance_notes,public.center_attendance_occurrence_notes,public.center_inventory_requests in share row exclusive mode nowait;
          select to_jsonb(s) into v_current from public.center_cloud_entities s where s.center_id = p_center_id
            and s.id = v_event.record_id::uuid and s.entity_type = 'student' and s.deleted_at is not null for update;
          if v_current is not null then
            v_limit := ichess_private.student_purge_limit(p_center_id,v_event.record_id::uuid,v_local,v_current->'payload');
          end if;
        else
          select to_jsonb(c) into v_current from public.center_calendar_items_authoritative c where c.center_id = p_center_id
            and c.id = v_event.record_id::uuid and c.status = 'ARCHIVED' for update;
          if nullif(v_current->'recurrence_rule','null'::jsonb) is not null then v_limit := 'DEPENDENCY'; end if;
        end if;
        if v_current is null or v_current is distinct from v_event.after_state then v_limit := 'NEWER_CHANGE'; end if;
        if v_limit is not null then raise exception 'recovery_purge_protected'; end if;
        if v_event.kind = 'student' then
          delete from public.center_student_enrollment_sets where center_id = p_center_id and student_local_id = v_local;
          delete from public.center_cloud_entities where center_id = p_center_id and id = v_event.record_id::uuid;
        else
          delete from public.center_calendar_items_authoritative where center_id = p_center_id and id = v_event.record_id::uuid;
        end if;
        update ichess_private.recovery_history h set before_state = null,after_state = null,previous_enrollments = null,
          purged_at = clock_timestamp(),
          operation = case when h.transaction_id = txid_current() and h.relation = v_event.relation then 'PURGE' else h.operation end,
          purged_local_id = case when v_event.kind = 'student' and h.transaction_id = txid_current() and h.relation = v_event.relation then v_local end,
          purged_code = case when v_event.kind = 'student' and h.transaction_id = txid_current() and h.relation = v_event.relation
            then v_current#>>'{payload,studentCode}' end
        where h.center_id = p_center_id and ((h.relation = v_event.relation and h.record_id = v_event.record_id)
          or (v_event.kind = 'student' and h.kind = 'enrollment' and h.record_id = v_local));
      exception
        when lock_not_available or deadlock_detected then v_limit := 'NEWER_CHANGE';
        when foreign_key_violation or check_violation then v_limit := 'DEPENDENCY';
        when raise_exception then v_limit := coalesce(v_limit,'BUSINESS_RULE');
      end;
    end if;
    v_results := v_results || jsonb_build_array(jsonb_build_object('id',v_id::text,'ok',v_limit is null,'limit',v_limit));
  end loop;
  return v_results;
end $$;

revoke all on function ichess_private.capture_recovery_change(),
  ichess_private.student_purge_limit(text,uuid,text,jsonb),ichess_private.recovery_trash(text),
  ichess_private.prevent_purged_identity_reuse(),public.list_recovery_trash(text,integer),public.purge_recovery_trash(text,bigint[]),
  ichess_private.recovery_limit(ichess_private.recovery_history),
  ichess_private.student_recovery_range(ichess_private.recovery_history,ichess_private.recovery_history),
  ichess_private.reverse_recovery_event(ichess_private.recovery_history,text),
  public.list_recovery_history(text,text,uuid,text,timestamptz,timestamptz,bigint),
  public.restore_recovery_events(text,bigint[],jsonb) from public, anon, authenticated, service_role;
grant execute on function public.list_recovery_history(text,text,uuid,text,timestamptz,timestamptz,bigint),
  public.restore_recovery_events(text,bigint[],jsonb),public.list_recovery_trash(text,integer),public.purge_recovery_trash(text,bigint[]) to authenticated;
notify pgrst, 'reload schema';
commit;
