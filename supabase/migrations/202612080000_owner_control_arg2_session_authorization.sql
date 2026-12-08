-- Phase 1: ARG-2 session gate adapted to the CH4 production catalog.
-- Use INSTEAD OF 202612050001; the preserved CHB candidate is not deployed.
begin;

do $arg2_session_preflight$
begin
  if not exists (select 1 from pg_roles where rolname=current_user and (rolsuper or rolbypassrls))
     or not has_table_privilege(current_user,'auth.sessions','SELECT')
     or to_regclass('public.account_initial_credential_attempts') is null
     or has_schema_privilege('authenticated','public','CREATE') then
    raise exception 'arg2_session_authorization_prerequisite_missing';
  end if;
end;
$arg2_session_preflight$;

-- ARG-2: only the caller's Center Admin authority is gated. No Auth mutation,
-- session TTL change, claim abandonment, membership or business-data mutation.
create function public.arg2_current_session_is_valid()
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  u uuid := auth.uid();
  sid text := auth.jwt() ->> 'session_id';
begin
  if u is null or sid is null or sid !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or (auth.jwt() ->> 'role') is distinct from 'authenticated' then return false; end if;
  return exists (select 1 from auth.sessions s where s.id = sid::uuid and s.user_id = u
    and s.created_at is not null and s.created_at <= statement_timestamp()
    and (s.not_after is null or s.not_after > statement_timestamp()));
end;
$$;
revoke all on function public.arg2_current_session_is_valid() from public,anon,authenticated,service_role;

create function public.arg2_center_admin_session_allowed()
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); role_name text := auth.jwt() ->> 'role';
begin
  -- Server credentials/internal operations retain their existing authority.
  -- These claims are supplied by the trusted JWT verifier, not request JSON.
  if role_name = 'service_role' then return true; end if;
  if u is null then return role_name is distinct from 'authenticated'; end if;
  if not exists (select 1 from public.center_members m where m.user_id=u
    and lower(replace(replace(btrim(m.role),'-','_'),' ','_')) in ('admin','center_admin','qtv')) then
    return true; -- Owner-only and other roles keep their original predicates.
  end if;
  if not public.arg2_current_session_is_valid() then return false; end if;
  -- Initial Admin is dedicated to one membership. Its pending state never grants
  -- business authority, including inherited policies that only check user_id.
  return exists (select 1 from public.center_members m where m.user_id=u and m.status='active');
end;
$$;
revoke all on function public.arg2_center_admin_session_allowed() from public,anon,authenticated,service_role;
grant execute on function public.arg2_center_admin_session_allowed() to anon,authenticated,service_role;

create function public.arg2_business_uid()
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.arg2_center_admin_session_allowed() then
    raise exception using errcode='42501',message='arg2_center_admin_session_required';
  end if;
  return auth.uid();
end;
$$;
revoke all on function public.arg2_business_uid() from public,anon,authenticated,service_role;
grant execute on function public.arg2_business_uid() to anon,authenticated,service_role;

-- The explicit inventory below is generated from the reviewed application
-- catalog. Preserve each original body/ACL/owner/signature; substitute only the
-- caller-identity primitive. A missing or unexpected UID call aborts deployment.
-- ARG-2 control-plane RPCs remain service-only, except the caller-only credential
-- gate, which must still work while pending. Those are intentionally excluded.
do $arg2_bind_business_identity$
declare target text; fn regprocedure; definition text; changed text;
  targets text[] := array[
    'a2_list_occurrences(text,date,date)',
    'a2_manage_occurrence(text,text,date,text)',
    'a3_change_class_teacher(text,text,uuid,date,uuid)',
    'a3_list_teacher_context(text,date,date)',
    'a3_set_occurrence_actual_teacher(text,text,date,text,uuid,uuid)',
    'a4_list_eligible_missed_occurrences(text,text,date)',
    'approve_staff_document_attachment_deletion(text,uuid,text)',
    'c5_1_internal_mutate_core_entity_pre_v26(text,text,text,bigint,jsonb,uuid,text)',
    'c5_3_audit_candidate_shared_truth_write()',
    'c5_3_internal_assert_access(text,boolean,boolean)',
    'c5_3_list_crm_shared_truth_pre_f5b_b1(text)',
    'c5_3_mutate_crm_shared_truth(text,jsonb,uuid)',
    'c5_3_mutate_crm_shared_truth_v1_internal(text,jsonb,uuid)',
    'c5_4_internal_has_finance_access(text)',
    'c5_4_list_finance_shared_truth_pre_f5b_receipt(text)',
    'c5_4_mutate_finance_shared_truth(text,jsonb,uuid)',
    'c5_4_void_tuition_payment(text,uuid,text,text,bigint,text,uuid)',
    'c5_4_void_tuition_payment_pre_f5b_receipt(text,uuid,text,text,bigint,text,uuid)',
    'c5_5_list_staff_hr_shared_truth_v1(text)',
    'c5_5_mutate_staff_hr_shared_truth(text,jsonb,uuid)',
    'c5_5_record_staff_hr_access_audit(text,text,text,text,text,uuid)',
    'c5_5_staff_hr_access_role(text)',
    'c5_6_inventory_access_role(text)',
    'c5_6_list_inventory_shared_truth(text)',
    'c5_6_mutate_inventory_shared_truth(text,jsonb,uuid)',
    'c5_7_calendar_notes_access_role(text)',
    'c5_7_list_calendar_notes_shared_truth(text)',
    'c5_7_mutate_calendar_notes_shared_truth(text,jsonb,uuid)',
    'can_manage_staff_document_attachments(text)',
    'can_manage_transaction_attachments(text)',
    'can_write_center(text)',
    'cancel_staff_document_attachment_deletion(text,uuid,text)',
    'f4b_convert_crm_case_to_student(text,uuid,uuid,integer,integer,text,text,bigint,jsonb,text,text,uuid)',
    'f5b_list_tuition_receipts(text)',
    'f5b_list_tuition_receipts_pre_tuition_business_correction(text)',
    'f5b_mutate_tuition_receipt(text,jsonb,uuid)',
    'f5b_mutate_tuition_receipt_pre_final_business_alignment(text,jsonb,uuid)',
    'f5b_mutate_tuition_receipt_pre_tuition_business_correction(text,jsonb,uuid)',
    'fail_staff_document_attachment_upload(text,uuid,text)',
    'finalize_staff_document_attachment_replacement(text,uuid,uuid)',
    'finalize_staff_document_attachment_upload(text,uuid)',
    'guard_center_staff_document_attachment_update()',
    'guard_staff_document_attachment_legal_hold_update()',
    'hr_1_read_staff_administrative_profile(text,text,text,uuid)',
    'is_center_member(text)',
    'is_staff_document_attachment_owner(text)',
    'n2_internal_append_business_audit_event(jsonb)',
    'n2_internal_mutate_attendance_tuition_entities(text,jsonb,uuid)',
    'n3_list_makeup_booking_context(text,date,date)',
    'n3_mutate_makeup_booking(text,jsonb,uuid)',
    'n6_1_internal_require_checklist_member(text)',
    'n6_1_set_daily_checklist_item(text,date,text,text,boolean)',
    'ph_1_internal_begin_command(text,uuid,text,jsonb)',
    'place_staff_document_attachment_legal_hold(text,uuid,text)',
    'prepare_staff_document_attachment_replacement(text,text,text,text,uuid,text,text,bigint)',
    'prepare_staff_document_attachment_upload(text,text,text,text,text,text,bigint)',
    'provision_center_for_owner(text)',
    'reject_staff_document_attachment_deletion(text,uuid,text)',
    'release_staff_document_attachment_legal_hold(text,uuid,text)',
    'remove_staff_document_attachment_from_document(text,uuid,uuid,text)',
    'request_staff_document_attachment_deletion(text,uuid,text)',
    'staff_document_attachment_governance_snapshot(text,text)',
    'tbc_stop_tuition_continuation(text,jsonb,uuid)',
    'tbhp_get_printable_document(text,uuid)',
    'tbhp_list_tuition_notices(text)',
    'tbhp_mutate_tuition_notice(text,jsonb,uuid)',
    'v2_1_can_manage_shared_wallpaper(uuid)',
    'v2_1_list_center_settings_pre_f5b_receipt(text)',
    'v2_1_mutate_center_settings_pre_f5b_receipt(text,jsonb,uuid)',
    'v2_2_list_student_enrollments(text)',
    'v2_2_mutate_student_with_enrollments(text,text,bigint,jsonb,bigint,jsonb,uuid,text)',
    'v2_3_get_attendance_capability(text)',
    'v2_4_internal_reconcile_attendance_trigger()',
    'v2_4_list_package_cycle_state_pre_tuition_business_correction(text)',
    'v2_4_mutate_package_cycle(text,jsonb,uuid)',
    'v2_4_mutate_package_cycle_pre_definitive_initial_setup(text,jsonb,uuid)',
    'v2_4_mutate_package_cycle_pre_final_business_alignment(text,jsonb,uuid)',
    'v2_4_mutate_package_cycle_pre_initial_import(text,jsonb,uuid)',
    'v2_6_list_teacher_registry(text)',
    'v2_6_mutate_teacher_assignment(text,jsonb,uuid)',
    'v2_6_mutate_teacher_registry(text,jsonb,uuid)',
    'v2_7a_list_inventory_cycle_counts(text)',
    'v2_7a_mutate_inventory_cycle_count(text,jsonb,uuid)',
    'v2_8a_list_attendance_operations(text)',
    'v2_8a_mutate_attendance_operation(text,jsonb,uuid)',
    'v2_9_list_attendance_audit_events(text,integer,text,text,uuid,integer,integer)',
    'v2_9_mutate_attendance_batch(text,jsonb,uuid)',
    'write_staff_document_attachment_governance_audit(text,uuid,uuid,text,text)'
  ];
begin
  foreach target in array targets loop
    fn := to_regprocedure('public.' || target);
    if fn is null then raise exception 'arg2_session_inventory_missing: %',target; end if;
    definition := pg_get_functiondef(fn);
    changed := regexp_replace(definition,'auth\s*\.\s*uid\s*\(\s*\)','public.arg2_business_uid()','gi');
    if changed=definition then raise exception 'arg2_session_inventory_drift: %',target; end if;
    execute changed;
  end loop;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.prokind='f' and p.proname not like 'arg2\_%' escape '\'
      and p.prosrc ~* 'auth\s*\.\s*uid\s*\(\s*\)') then
    raise exception 'arg2_session_uninventoried_identity_reader';
  end if;
end;
$arg2_bind_business_identity$;

-- An AND-only restrictive policy closes direct table/Storage paths, including
-- policies which bypass the shared business helpers. Existing permissive
-- policies, center checks, object paths and grants are left intact.
do $arg2_guard_rls$
declare t record;
begin
  for t in select distinct n.nspname,c.relname from pg_class c
    join pg_namespace n on n.oid=c.relnamespace join pg_policy p on p.polrelid=c.oid
    where n.nspname in ('public','storage') and c.relrowsecurity
      and (0=any(p.polroles) or 'authenticated'::regrole::oid=any(p.polroles))
  loop
    execute format('create policy arg2_center_admin_live_session on %I.%I as restrictive for all to authenticated using ((select public.arg2_center_admin_session_allowed())) with check ((select public.arg2_center_admin_session_allowed()))',t.nspname,t.relname);
  end loop;
end;
$arg2_guard_rls$;

comment on function public.arg2_center_admin_session_allowed() is
  'Caller-only Center Admin session gate; AND with existing authorization. No session rows or arbitrary-user probe exposed.';
notify pgrst, 'reload schema';
commit;
