import assert from 'node:assert/strict'
import { execFile, execFileSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { buildReportData } from '../src/report-module.js'
import { projectC54FinanceTransaction } from '../src/cloud-authoritative-finance.js'
import { buildC53CreateLeadCommand } from '../src/cloud-authoritative-crm.js'
import { createRecoveryHistory, renderRecoveryHistory } from '../src/recovery-history.js'

// Run against a dedicated network-isolated PostgreSQL container with Phase 3 and the recovery migration applied.
const container = 'ichess-simple-recovery-local-qa'
const info = JSON.parse(execFileSync('docker', ['inspect', container]))[0]
assert.equal(info.HostConfig.NetworkMode, 'none')
assert.equal(Object.keys(info.HostConfig.PortBindings || {}).length, 0)
assert.ok(info.HostConfig.Tmpfs?.['/var/lib/postgresql/data'])
assert.ok(info.Mounts.every(mount => mount.Type === 'tmpfs'))
const args = ['exec', '-i', container, 'psql', '-X', '-U', 'postgres', '-d', 'recovery', '-qAt', '-v', 'ON_ERROR_STOP=1']
const sql = (query) => new Promise((resolve, reject) => {
  const process = execFile('docker', args, { encoding: 'utf8' }, (error, out, err) => error ? reject(Error(err)) : resolve(out.trim()))
  process.stdin.end(query)
})
const lit = (value) => value === null ? 'null' : `'${String(typeof value === 'object' ? JSON.stringify(value) : value).replaceAll("'", "''")}'`
const json = async (query) => JSON.parse(await sql(query))
const row = (query) => json(`select to_jsonb(q) from (${query}) q;`)
const owner = '11111111-1111-4111-8111-111111111111'
const admin = randomUUID(), ownerSession = randomUUID(), adminSession = randomUUID()
const auth = (asAdmin = false) => {
  const sub = asAdmin ? admin : owner
  return `set request.jwt.claims=${lit({ sub, role: 'authenticated', session_id: asAdmin ? adminSession : ownerSession })};
    set request.jwt.claim.sub=${lit(sub)};set role authenticated;`
}
const call = (fn, ...values) => `public.${fn}(${values.map(lit).join(',')})`
const rpc = (asAdmin, fn, ...values) => json(`${auth(asAdmin)}select to_jsonb(${call(fn, ...values)});`)
const mutate = (fn, center, command, asAdmin = true) => rpc(asAdmin, fn, center, command, randomUUID())
const ok = (value) => { assert.equal(value.ok, true, JSON.stringify(value)); return value }
const suffix = randomUUID().slice(0, 8)

await sql(`insert into auth.users(id,email,email_confirmed_at) values (${lit(admin)},${lit(`${admin}@example.invalid`)},now());
  insert into auth.sessions(id,user_id,created_at,updated_at) values (${lit(ownerSession)},${lit(owner)},now(),now()),(${lit(adminSession)},${lit(admin)},now(),now());
  do $$ begin if to_regclass('public.installation_handoff_control') is not null then
    insert into public.installation_handoff_control (installation_state,janitor_state,bootstrap_state)
    values ('OPERATIONAL_LOCKED','LOCKED','LOCKED_EXISTING') on conflict do nothing;
  end if; end $$;
  create or replace function public.f23_3e_p4a_internal_lookup_key(p_key_epoch integer) returns bytea language plpgsql
    security definer set search_path='' as $$ begin return decode(repeat('01',32),'hex'); end $$;`)

async function provision(label) {
  // Legacy epoch fixtures are absent from the schema-only sandbox.
  return json(`begin;
    do $$ declare t record; begin for t in select tgrelid::regclass as rel,tgname from pg_trigger
      where tgname like 'chb1_epoch_write_fence_%' loop execute format('alter table %s disable trigger %I',t.rel,t.tgname); end loop; end $$;
    ${auth()} select to_jsonb(c.id) from public.provision_center_for_owner(${lit(label)}) c;
    reset role;
    do $$ begin if to_regclass('public.installation_center_epochs') is not null then
      insert into public.installation_center_epochs(center_id,installation_epoch,epoch_status)
        select id,1,'CURRENT' from public.centers on conflict do nothing;
    end if; end $$;
    do $$ declare t record; begin for t in select tgrelid::regclass as rel,tgname from pg_trigger
      where tgname like 'chb1_epoch_write_fence_%' loop execute format('alter table %s enable trigger %I',t.rel,t.tgname); end loop; end $$;
    commit;`)
}
const center = await provision(`Recovery ${suffix}`), other = await provision(`Other ${suffix}`)
await sql(`with member as (insert into public.center_members(center_id,user_id,role,status)
  values (${lit(center)},${lit(admin)},'center_admin','active') returning id)
  update public.center_access_governance set canonical_admin_membership_id=member.id from member where center_id=${lit(center)};`)

function studentQuery(id, version, operation = 'UPSERT', name = `Student ${id}`, enrollments = []) {
  return call('v2_2_mutate_student_with_enrollments', center, id, version,
    { id, fullName: name, birthDate: '2016-01-01', parentName: 'QA Parent', parentPhone: '0900000000' },
    version, enrollments, randomUUID(), operation)
}
async function studentBatch(first, last, version, operation) {
  const commands = Array.from({ length: last - first + 1 }, (_, index) => studentQuery(`student-${first + index}`, version, operation))
  const results = await json(`${auth(true)}select jsonb_build_array(${commands.slice(0, 100).join(',')});`)
  results.forEach(ok)
  if (commands.length > 100) await studentBatch(first + 100, last, version, operation)
}
const history = (module = null, operation = null, actor = null, scope = center, cursor = null) =>
  rpc(false, 'list_recovery_history', scope, module, actor, operation, null, null, cursor)
const restore = (items, scope = center, reviewed = {}) => json(`${auth()}select public.restore_recovery_events(${lit(scope)},array[${items.map(item => lit(item.id)).join(',')}]::bigint[],${lit(reviewed)});`)
const event = async (module, kind, match = () => true) => {
  const result = (await history(module)).events.find(item => item.kind === kind && match(item))
  assert.ok(result, `${module}/${kind} history missing`)
  return result
}
const countStudents = () => row(`select count(*)::int n from public.center_cloud_entities where center_id=${lit(center)} and entity_type='student' and deleted_at is null`)
const profile = (id) => row(`select id, payload - 'updatedAt' as payload from public.center_cloud_entities where center_id=${lit(center)} and local_id=${lit(id)}`)

await studentBatch(1, 200, 0, 'UPSERT')
const original = await profile('student-1')
await studentBatch(1, 80, 1, 'DELETE')
await studentBatch(201, 205, 0, 'UPSERT')
assert.equal((await countStudents()).n, 125)
const deletes = []
let cursor = null
for (;;) {
  const page = (await history('hoc-vien', 'DELETE', admin, center, cursor)).events
  deletes.push(...page.filter(item => item.kind === 'student'))
  if (page.length < 100) break
  cursor = page.at(-1).id
}
assert.equal(deletes.length, 80)
assert.deepEqual((await restore([deletes[0]], other)).map(item => item.limit), ['UNAVAILABLE'])
const restored = await restore(deletes)
assert.equal(restored.filter(item => item.ok).length, 80, JSON.stringify(restored.filter(item => !item.ok).slice(0, 2)))
assert.equal((await countStudents()).n, 205)
assert.deepEqual(await profile('student-1'), original)
assert.equal((await profile('student-205')).payload.fullName, 'Student student-205')
assert.equal((await history('hoc-vien', 'RESTORE')).events[0].actor_id, owner)
await assert.rejects(rpc(true, 'list_recovery_history', center), /recovery_owner_required/)
await assert.rejects(sql(`${auth(true)}select public.restore_recovery_events(${lit(center)},array[1]::bigint[]);`), /recovery_owner_required/)
for (const query of ['select * from ichess_private.recovery_history', 'delete from ichess_private.recovery_history',
  "update ichess_private.recovery_history set actor_name='Forged'", 'insert into ichess_private.recovery_history default values']) {
  await assert.rejects(sql(`${auth(true)}${query};`), /permission denied/)
}
assert.equal((await history(null, null, null, other)).events.some(item => item.actor_id === admin), false)

ok(await json(`${auth(true)}select ${studentQuery('trash', 0)};`))
const trash = await event('hoc-vien', 'student', item => item.after.payload.id === 'trash')
assert.equal((await restore([trash]))[0].ok, true)
ok(await json(`${auth(true)}select ${studentQuery('student-81', 1, 'UPSERT', 'Wrong')};`))
const wrong = await event('hoc-vien', 'student', item => item.after.payload.id === 'student-81')
assert.equal(wrong.before.payload.fullName, 'Student student-81')
assert.equal(wrong.after.payload.fullName, 'Wrong')
assert.equal((await restore([wrong]))[0].ok, true)
assert.equal((await profile('student-81')).payload.fullName, 'Student student-81')
ok(await json(`${auth(true)}select ${studentQuery('student-82', 1, 'UPSERT', 'Wrong')};`))
const stale = await event('hoc-vien', 'student', item => item.after.payload.id === 'student-82')
ok(await json(`${auth(true)}select ${studentQuery('student-82', 2, 'UPSERT', 'Correct later')};`))
assert.equal((await restore([stale]))[0].limit, 'NEWER_CHANGE')
assert.equal((await profile('student-82')).payload.fullName, 'Correct later')
ok(await json(`${auth(true)}select ${studentQuery('student-83', 1, 'UPSERT', 'Wrong first')};`))
const firstWrong = await event('hoc-vien', 'student', item => item.after.payload.id === 'student-83')
ok(await json(`${auth(true)}select ${studentQuery('student-83', 2, 'UPSERT', 'Wrong again')};`))
const reviewed = await event('hoc-vien', 'student', item => item.id === firstWrong.id)
assert.ok(reviewed.review_id)
assert.equal(reviewed.current.payload.fullName, 'Wrong again')
assert.equal((await restore([reviewed],center,{ [reviewed.id]: reviewed.review_id }))[0].ok,true)
assert.equal((await profile('student-83')).payload.fullName,'Student student-83')
ok(await json(`${auth(true)}select ${studentQuery('student-84', 1, 'UPSERT', 'Wrong first')};`))
const wrongBeforeOwner = await event('hoc-vien', 'student', item => item.after.payload.id === 'student-84')
ok(await json(`${auth(true)}select ${studentQuery('student-84', 2, 'UPSERT', 'Wrong again')};`))
const reviewBeforeOwner = await event('hoc-vien', 'student', item => item.id === wrongBeforeOwner.id)
ok(await json(`${auth()}select ${studentQuery('student-84', 3, 'UPSERT', 'Valid Owner edit')};`))
assert.equal((await restore([reviewBeforeOwner],center,{ [reviewBeforeOwner.id]: reviewBeforeOwner.review_id }))[0].limit,'NEWER_CHANGE')
assert.equal((await profile('student-84')).payload.fullName,'Valid Owner edit')
ok(await json(`${auth(true)}select ${studentQuery('student-85', 1, 'UPSERT', 'Wrong name')};`))
const nameError = await event('hoc-vien', 'student', item => item.after.payload.id === 'student-85')
const phoneUpdate = call('v2_2_mutate_student_with_enrollments', center, 'student-85', 2,
  { ...(await profile('student-85')).payload, parentPhone: '0900000003' }, 2, [], randomUUID(), 'UPSERT')
ok(await json(`${auth(true)}select ${phoneUpdate};`))
assert.equal((await event('hoc-vien', 'student', item => item.id === nameError.id)).limit,'NEWER_CHANGE')
assert.equal((await profile('student-85')).payload.parentPhone,'0900000003')
console.log('Students: create/edit/delete, 80 restored to 205, Admin access and cross-center isolation')

const settings = await rpc(false, 'v2_1_list_center_settings', center)
const profileCommand = { operation: 'UPDATE_CENTER_PROFILE', expected_version: settings.center.version,
  display_name: 'Changed QA', address: 'QA address', phone: '0900000000', note: 'QA', receipt_prefix: 'QA' }
ok(await mutate('v2_1_mutate_center_settings', center, profileCommand))
const profileChange = await event('cai-dat-co-so', 'profile')
assert.equal((await restore([profileChange]))[0].ok, true)
assert.equal((await rpc(false, 'v2_1_list_center_settings', center)).center.display_name, settings.center.display_name)

const pack = randomUUID()
const packageCommand = { operation: 'CREATE_TUITION_PACKAGE', package_id: pack, expected_version: 0,
  package_name: 'QA 12 lessons', program_name: 'Chess', total_sessions: 12, default_amount: 1200000, is_active: true, note: '' }
ok(await mutate('v2_1_mutate_center_settings', center, packageCommand))
ok(await mutate('v2_1_mutate_center_settings', center, { ...packageCommand, operation: 'UPDATE_TUITION_PACKAGE', expected_version: 1, default_amount: 1300000 }))
assert.equal((await restore([await event('hoc-phi', 'package')]))[0].ok, true)
assert.equal((await row(`select default_amount::int n from public.center_tuition_package_catalog where id=${lit(pack)}`)).n, 1200000)

const day = '2026-12-06'
const core = (type, id, payload) => rpc(true, 'c5_1_mutate_core_entity', center, type, id, 0, payload, randomUUID(), 'UPSERT')
ok(await core('class_session', 'qa-class', { id: 'qa-class', name: 'QA class', daysOfWeek: ['sun'], startTime: '09:00', endTime: '10:00', status: 'active' }))
ok(await json(`${auth(true)}select ${studentQuery('student-81', 3, 'UPSERT', 'Student student-81', [{ class_session_id: 'qa-class', weekdays: ['sun'] }])};`))
ok(await core('schedule_session', 'qa-schedule', { id: 'qa-schedule', scheduleType: 'recurring', classSessionId: 'qa-class',
  dayOfWeek: 'sun', startDate: day, endDate: '2026-12-27', startTime: '09:00', endTime: '10:00', status: 'scheduled' }))
const calendarId = randomUUID()
ok(await mutate('c5_7_mutate_calendar_notes_shared_truth', center, { operation: 'CREATE_CALENDAR_ITEM', item_id: calendarId,
  expected_version: 0, title: 'QA event', item_type: 'EVENT', start_at: `${day}T09:00:00+07:00`,
  end_at: `${day}T10:00:00+07:00`, all_day: false, is_cancelled: false, color_key: 'blue' }))
ok(await mutate('c5_7_mutate_calendar_notes_shared_truth', center, { operation: 'ARCHIVE_CALENDAR_ITEM', item_id: calendarId, expected_version: 1 }))
const archived = await event('thoi-khoa-bieu', 'calendar')
assert.equal((await restore([archived]))[0].ok, true)
assert.equal((await row(`select status from public.center_calendar_items_authoritative where id=${lit(calendarId)}`)).status, 'ACTIVE')

const attendance = (status, expectedRecords) => mutate('v2_9_mutate_attendance_batch', center, { operation: 'SAVE_ATTENDANCE', changes: [{
  action: 'SET', studentId: 'student-81', scheduleSessionId: 'qa-schedule', occurrenceDate: day, attendanceStatus: status, expectedRecords,
}] })
ok(await attendance('present', []))
const marked = await event('bang-diem-danh', 'attendance_record')
ok(await attendance('absent', [{ localId: marked.after.local_id, version: marked.after.entity_version }]))
assert.equal((await restore([await event('bang-diem-danh', 'attendance_record')]))[0].ok, true)
assert.equal((await event('bang-diem-danh', 'attendance_record')).after.payload.attendanceStatus, 'present')
ok(await json(`${auth(true)}select ${studentQuery('student-81', 4, 'DELETE')};`))
const rosterDeletion = await event('hoc-vien', 'student', item => item.after.payload.id === 'student-81')
assert.deepEqual(rosterDeletion.previous_enrollments, [{ class_session_id: 'qa-class', weekdays: ['sun'] }])
assert.equal((await restore([rosterDeletion]))[0].ok, true)
assert.equal((await row(`select class_session_local_id from public.center_student_recurring_enrollments
  where center_id=${lit(center)} and student_local_id='student-81' and ended_at is null`)).class_session_local_id, 'qa-class')
assert.equal((await event('bang-diem-danh', 'attendance_record')).after.id, marked.after.id)

const itemId = randomUUID()
const item = { operation: 'CREATE_ITEM', expected_version: 0, item_id: itemId, name: 'Chess set', category: 'Chess',
  unit: 'Set', low_stock_threshold: 0, condition: 'new', location: '', note: '', initial_quantity: 0 }
ok(await mutate('c5_6_mutate_inventory_shared_truth', center, item))
ok(await mutate('c5_6_mutate_inventory_shared_truth', center, { ...item, operation: 'UPDATE_ITEM', expected_version: 1, name: 'Wrong item' }))
assert.equal((await restore([await event('kho-hang', 'inventory')]))[0].ok, true)
assert.equal((await row(`select name from public.center_inventory_items where id=${lit(itemId)}`)).name, 'Chess set')
ok(await mutate('c5_6_mutate_inventory_shared_truth', center, { operation: 'POST_MOVEMENT', expected_version: 3,
  item_id: itemId, movement_id: randomUUID(), movement_type: 'IN', quantity: 2, movement_date: day,
  reason: 'QA stock arrival', cost_amount_minor: 0 }))
assert.equal((await restore([await event('kho-hang', 'stock_movement')]))[0].limit, 'STOCK_MOVEMENT')

const category = (await row(`select id from public.finance_category where center_id=${lit(center)} and category_type='BOTH' limit 1`)).id
const txId = randomUUID()
const transaction = { operation: 'CREATE_TRANSACTION', expected_version: 0, transaction_id: txId, cashflow_type: 'INCOME',
  category_id: category, amount_minor: 100000, transaction_date: day, method: 'cash', note: '', source_module: 'manual' }
ok(await mutate('c5_4_mutate_finance_shared_truth', center, transaction))
const issuedCode = (await event('so-quy-thu-chi', 'finance')).after.document_code
assert.ok(issuedCode)
ok(await mutate('c5_4_mutate_finance_shared_truth', center, { ...transaction, operation: 'UPDATE_TRANSACTION', expected_version: 1, amount_minor: 120000 }))
assert.equal((await restore([await event('so-quy-thu-chi', 'finance')]))[0].ok, true)
const finance = ok(await rpc(false, 'c5_4_list_finance_shared_truth', center)).transactions.map(projectC54FinanceTransaction)
assert.equal(finance[0].documentCode, issuedCode)
assert.equal(finance[0].amount, 100000)
const report = buildReportData({ filters: { reportDate: day, weekStartDate: '2026-11-30' },
  students: (await row(`select jsonb_agg(payload) students from public.center_cloud_entities where center_id=${lit(center)} and entity_type='student' and deleted_at is null`)).students,
  cashflowTransactions: finance })
assert.equal(report.studentCount, 205)
assert.equal(report.dailyIncome, 100000)

ok(await mutate('v2_4_mutate_package_cycle', center, { operation: 'SETUP_INITIAL_CYCLE', student_id: 'student-205',
  package_catalog_id: pack, opening_pre_ichess_sessions: 0, opening_context: 'NEW_ICHESS', opening_payment_state: 'UNPAID' }))
const cycle = await row(`select * from public.center_tuition_package_cycles where center_id=${lit(center)} and student_local_id='student-205'`)
const tuitionCategory = (await row(`select id from public.finance_category where center_id=${lit(center)} and name=${lit('Học phí')}`)).id
const tuitionTx = randomUUID()
const paid = ok(await mutate('f5b_mutate_tuition_receipt', center, { operation: 'RECORD_PAYMENT', receipt_id: randomUUID(),
  target_cycle_id: cycle.id, expected_cycle_version: cycle.version, finance_command: { ...transaction, transaction_id: tuitionTx,
    category_id: tuitionCategory, source_module: 'hoc-phi', source_type: 'tuition-payment', source_payment_id: `tuition-payment:${tuitionTx}`,
    source_tuition_id: cycle.tuition_local_id, source_student_id: 'student-205', source_period_id: cycle.payment_period_id,
    amount_minor: 1200000, method: 'transfer', person_name: 'QA Parent', recorded_by_name: 'QA Admin', attachment_action: 'KEEP' } }))
const receipt = await event('hoc-phi', 'receipt')
assert.equal(receipt.after.receipt_number, paid.receipt_number)
assert.equal(receipt.after.finance_transaction_id, tuitionTx)
assert.equal((await restore([receipt]))[0].limit, 'FINANCIAL_DOCUMENT')
assert.equal((await event('hoc-phi', 'receipt')).after.receipt_number, paid.receipt_number)

const lead = ok(await mutate('c5_3_mutate_crm_shared_truth', center, buildC53CreateLeadCommand({ id: 'crm-qa',
  parentName: 'QA CRM Parent', phone: '0900000002', leadStudentName: 'QA CRM Student', leadNeed: 'Chess',
  customerStage: 'consulting', consultationStatus: 'pendingEnrollment', enrollmentDraft: { isReady: true, childChessLevel: 'new' } })))
const consultingBefore = await event('khach-hang', 'crm_state')
const consultingEdited = ok(await mutate('c5_3_mutate_crm_shared_truth', center, { operation: 'SAVE_CASE', case_id: lead.case_id,
  expected_case_version: lead.case_version, expected_state_version: consultingBefore.after.state_version, expected_candidate_version: 1,
  local_source_id: 'crm-qa', safe_state: { ...consultingBefore.after.safe_state, interestedProgram: 'Wrong program' } }))
assert.ok(consultingEdited.case_version)
assert.equal((await restore([await event('khach-hang', 'crm_state')]))[0].ok, true)
assert.deepEqual((await event('khach-hang', 'crm_state')).after.safe_state, consultingBefore.after.safe_state)
const currentCase = await row(`select case_version from public.consultation_case where consultation_case_id=${lit(lead.case_id)}`)
const appointmentId = randomUUID()
const appointment = { appointment_id: appointmentId, expected_version: 0, client_appointment_id: 'qa-appt',
  appointment_type: 'CONSULTATION', scheduled_at: `${day}T13:00:00+07:00`, channel: 'DIRECT', location: 'QA room', status: 'SCHEDULED' }
ok(await mutate('c5_3_mutate_crm_shared_truth', center, { operation: 'UPSERT_APPOINTMENT', case_id: lead.case_id, expected_case_version: currentCase.case_version, appointment }))
assert.equal((await restore([await event('khach-hang', 'appointment')]))[0].ok, true)
assert.equal((await row(`select appointment_status from public.crm_case_appointment where appointment_id=${lit(appointmentId)}`)).appointment_status, 'CANCELLED')

const preview = renderRecoveryHistory({ events: [wrong], filters: {}, actors: [], status: 'ready', selected: new Set(), expanded: new Set([wrong.id]), results: [] })
assert.match(preview, /Student student-81/)
assert.match(preview, /Wrong/)
const controller = createRecoveryHistory({
  getContext: () => ({ centerId: center, accountId: owner }),
  getSupabase: () => ({ rpc: async () => ({ data: { events: [wrong, { ...stale, limit: 'NEWER_CHANGE' }], actors: [] } }) }),
  onChange() {},
})
await controller.load()
controller.selectVisible()
assert.deepEqual([...controller.getState().selected], [wrong.id])
controller.selectVisible()
assert.equal(controller.getState().selected.size, 0)

const listTrash = () => rpc(false,'list_recovery_trash',center)
const purge = (id, scope = center) => json(`${auth()}select public.purge_recovery_trash(${lit(scope)},${`array[${lit(id)}]::bigint[]`});`)
await assert.rejects(rpc(true,'list_recovery_trash',center),/recovery_owner_required/)
await assert.rejects(sql(`${auth(true)}select public.purge_recovery_trash(${lit(center)},null);`),/recovery_owner_required/)
assert.equal(await sql(`${auth(true)}with removed as (delete from public.center_cloud_entities
  where center_id=${lit(center)} and local_id='student-205' returning id) select count(*) from removed;`),'0')
const trashStudent = (await listTrash()).events.find(item => item.name === 'Student trash')
assert.equal(trashStudent.actor_id,owner)
const trashCode = (await profile('trash')).payload.studentCode
assert.equal((await purge(trashStudent.event_id,other))[0].limit,'UNAVAILABLE')
assert.equal((await purge(trashStudent.event_id))[0].ok,true)
assert.equal(await sql(`select count(*) from public.center_cloud_entities where id=${lit(trashStudent.record_id)};`),'0')
assert.equal(await sql(`select count(*) from ichess_private.recovery_history where center_id=${lit(center)} and record_id=${lit(trashStudent.record_id)}
  and (before_state is not null or after_state is not null or previous_enrollments is not null);`),'0')
assert.ok((await history('hoc-vien','PURGE')).events.some(item => item.purged_code === trashCode))
await assert.rejects(json(`${auth(true)}select ${studentQuery('trash',0)};`),/recovery_retired_identity/)

const paidDeletion = await json(`${auth(true)}select ${studentQuery('student-205',1,'DELETE')};`)
ok(paidDeletion)
const protectedStudent = (await listTrash()).events.find(item => item.name === 'Student student-205')
assert.equal(protectedStudent.purge_limit,'DEPENDENCY')
assert.equal((await purge(protectedStudent.event_id))[0].limit,'DEPENDENCY')
assert.ok((await listTrash()).events.some(item => item.event_id === protectedStudent.event_id))
assert.ok((await restore([{ id: protectedStudent.event_id }]))[0].ok)
assert.equal((await countStudents()).n,205)

assert.equal((await purge(archived.id))[0].limit,'NEWER_CHANGE')
ok(await mutate('c5_7_mutate_calendar_notes_shared_truth', center, { operation: 'ARCHIVE_CALENDAR_ITEM', item_id: calendarId, expected_version: 3 }))
const archivedTrash = (await listTrash()).events.find(item => item.record_id === calendarId)
assert.equal(archivedTrash.actor_id,admin)
assert.ok(archivedTrash.deleted_at)
ok(await json(`${auth(true)}select ${studentQuery('outside-confirmation',0)};`))
ok(await json(`${auth(true)}select ${studentQuery('outside-confirmation',1,'DELETE')};`))
const outside = (await listTrash()).events.find(item => item.name === 'Student outside-confirmation')
assert.equal(outside.purge_limit,null)
for (const ids of ['null','array[]::bigint[]','array[null]::bigint[]',`array_fill(${lit(archivedTrash.event_id)}::bigint,array[101])`]) {
  await assert.rejects(sql(`${auth()}select public.purge_recovery_trash(${lit(center)},${ids});`),/recovery_invalid_selection/)
}
assert.ok((await purge(archivedTrash.event_id))[0].ok)
assert.ok((await listTrash()).events.some(item => item.event_id === outside.event_id))
assert.equal(await sql(`select count(*) from public.center_calendar_items_authoritative where id=${lit(calendarId)};`),'0')
assert.ok(!(await listTrash()).events.some(item => item.record_id === calendarId))
assert.equal((await countStudents()).n,205)
assert.equal((await event('hoc-phi', 'receipt')).after.receipt_number, paid.receipt_number)
console.log('Other modules: calendar, attendance, tuition catalog, finance, inventory, CRM, center settings, reports and preview')
console.log('Trash and earlier versions: Owner-only access, purge/redaction, dependency protection and reviewed conflict check')

const cleanupCalls = []
const cleanupEntries = Array.from({ length: 103 }, (_, index) => ({
  event_id: String(index + 1), record_id: String(index + 1), name: 'Trash ' + (index + 1),
  kind: 'student', deleted_at: '2026-12-12T06:00:00Z', purge_limit: index === 0 ? 'DEPENDENCY' : null,
}))
const cleanup = createRecoveryHistory({
  getContext: () => ({ centerId: center, accountId: owner }), onChange() {},
  getSupabase: () => ({ rpc: async (name, args) => {
    if (name === 'purge_recovery_trash') { cleanupCalls.push(args.p_event_ids); return { data: [{ id: '2', ok: true }] } }
    return { data: { events: args.p_offset > 0 ? cleanupEntries.slice(100) : cleanupEntries.slice(0, 100) } }
  } }),
})
await cleanup.toggleTrash()
await cleanup.load({ more: true })
cleanup.preparePurge(true)
assert.equal(cleanupCalls.length,0)
const confirmation = renderRecoveryHistory(cleanup.getState()).split('aria-label="Xác nhận xóa hẳn"')[1].split('</section>')[0]
assert.match(confirmation,/Xóa hẳn 100 mục/)
assert.doesNotMatch(confirmation,/Trash 10[23] ·/)
const confirmed = cleanup.getState().purgePlan.map(item => item.id)
assert.deepEqual(confirmed,cleanupEntries.slice(1,101).map(item => item.event_id))
cleanup.getState().events.reverse()
await cleanup.restore({ purge: true })
assert.deepEqual(cleanupCalls,[confirmed])
cleanup.preparePurge(true)
cleanup.cancelPurge()
await cleanup.restore({ purge: true })
assert.equal(cleanupCalls.length,1)
console.log('Cleanup: explicit confirmed batch of at most 100 IDs; null, empty, null element and oversized batches rejected')
