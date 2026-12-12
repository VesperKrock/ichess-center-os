const modules = {
  'hoc-vien': 'Học viên', 'hoc-phi': 'Học phí', 'thoi-khoa-bieu': 'Lịch làm việc tuần',
  'so-quy-thu-chi': 'Sổ quỹ Thu chi', 'kho-hang': 'Kho hàng', 'bang-diem-danh': 'Bảng điểm danh',
  'khach-hang': 'Khách hàng', 'cai-dat-co-so': 'Cài đặt cơ sở',
}
const operations = { INSERT: 'Thêm', UPDATE: 'Sửa', DELETE: 'Xóa / ngưng dùng', RESTORE: 'Khôi phục', PURGE: 'Xóa hẳn' }
const kinds = {
  student: 'Hồ sơ học viên', enrollment: 'Phân lớp', enrollment_link: 'Lịch học đã đăng ký', class_session: 'Lớp', schedule_session: 'Lịch học',
  occurrence: 'Buổi học', calendar: 'Hoạt động', calendar_tag: 'Nhãn lịch', assignment: 'Giáo viên của lớp',
  session_report: 'Thông tin buổi học', attendance_record: 'Điểm danh', attendance_note: 'Ghi chú điểm danh',
  occurrence_note: 'Ghi chú buổi học', attendance_checkpoint: 'Mốc theo dõi', makeup: 'Lịch học bù',
  package: 'Danh mục gói học phí', cycle: 'Kỳ học phí', tuition_record_package: 'Hồ sơ học phí',
  receipt: 'Phiếu Thu học phí', receipt_revision: 'Điều chỉnh Phiếu Thu', notice: 'Thông báo học phí',
  finance: 'Giao dịch', finance_category: 'Danh mục thu chi', cashbook: 'Cấu hình Sổ quỹ',
  reconciliation: 'Đối soát', finance_attachment: 'Liên kết chứng từ', inventory: 'Vật tư', stock_movement: 'Nhập / xuất kho',
  inventory_count: 'Kiểm kho', inventory_request: 'Yêu cầu vật tư', appointment: 'Lịch hẹn tư vấn',
  crm_state: 'Thông tin tư vấn', crm_case: 'Hồ sơ tư vấn', crm_candidate: 'Học viên tiềm năng', crm_contact: 'Khách hàng',
  care_log: 'Nhật ký chăm sóc', crm_student_link: 'Liên kết khách hàng – học viên', profile: 'Thông tin cơ sở',
}
const fieldLabels = {
  fullName: 'Họ và tên', studentCode: 'Mã học viên', birthDate: 'Ngày sinh', birthYear: 'Năm sinh',
  schoolName: 'Trường', currentStatus: 'Trạng thái học', level: 'Cấp độ',
  parentName: 'Tên phụ huynh', parentPhone: 'Số điện thoại phụ huynh',
  name: 'Tên', display_name: 'Tên hiển thị', title: 'Tiêu đề', description: 'Mô tả',
  phone: 'Số điện thoại', address: 'Địa chỉ', status: 'Trạng thái', note: 'Ghi chú',
  attendanceStatus: 'Trạng thái điểm danh', occurrenceDate: 'Ngày học',
  dayOfWeek: 'Ngày trong tuần', startTime: 'Giờ bắt đầu', endTime: 'Giờ kết thúc',
  start_at: 'Thời điểm bắt đầu', end_at: 'Thời điểm kết thúc',
  package_name: 'Tên gói học phí', total_sessions: 'Tổng số buổi', default_amount: 'Học phí mặc định',
  receipt_number: 'Số Phiếu Thu', document_code: 'Mã chứng từ', transaction_date: 'Ngày giao dịch',
  amount_minor: 'Số tiền', method: 'Phương thức thanh toán',
  quantity: 'Số lượng', unit: 'Đơn vị tính', low_stock_threshold: 'Ngưỡng tồn kho thấp',
  updatedAt: 'Thời điểm cập nhật', updated_at: 'Thời điểm cập nhật',
}
const limits = {
  NEWER_CHANGE: 'Có thay đổi mới hơn hoặc bản ghi đang được cập nhật.',
  DEPENDENCY: 'Có dữ liệu liên quan cần giữ nguyên.',
  CLOSED_PERIOD: 'Kỳ thu chi đã chốt.',
  FINANCIAL_DOCUMENT: 'Bị giới hạn bởi quy tắc học phí, đối soát hoặc chứng từ.',
  STOCK_MOVEMENT: 'Bị giới hạn bởi quy tắc nhập, xuất hoặc kiểm kho.',
  ATTENDANCE_CONTEXT: 'Bản ghi điểm danh nằm ngoài luồng điểm danh hiện hành.',
  PHYSICAL_DELETE: 'Không còn bản ghi gốc để khôi phục an toàn.',
  RESTORE_EVENT: 'Đây là bản ghi của một lần khôi phục.',
  BUSINESS_RULE: 'Nghiệp vụ hiện tại không cho phép đảo ngược thay đổi này.',
  UNAVAILABLE: 'Không tìm thấy thay đổi ở cơ sở hiện tại.',
  NO_SNAPSHOT: 'Mục được xóa trước khi có bản sao khôi phục.',
  LEGACY_CODE: 'Mã học viên cũ cần được bảo vệ.',
  PURGED: 'Bản sao khôi phục đã được dọn.',
}
const filters = { from: '', until: '', module: '', actor: '', operation: '' }
const dateFormat = new Intl.DateTimeFormat('vi-VN', {
  dateStyle: 'short', timeStyle: 'medium', timeZone: 'Asia/Ho_Chi_Minh',
})
const html = (value) => String(value ?? '').replace(/[&<>"']/g, c => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' })[c])

export function createRecoveryHistory({ getContext, getSupabase, onChange, onRestored }) {
  let key = ''
  let request = 0
  let state
  const getState = () => {
    const context = getContext()
    const currentKey = context ? `${context.centerId}/${context.accountId}` : ''
    if (!state || key !== currentKey) {
      key = currentKey
      request += 1
      state = { filters: { ...filters }, events: [], actors: [], selected: new Set(), expanded: new Set(),
        status: 'idle', hasMore: false, results: [], message: '', trash: false, purging: false, purgePlan: [] }
    }
    return state
  }
  async function load({ more = false, keepResults = false } = {}) {
    const s = getState()
    const context = getContext()
    if (!context || s.status === 'restoring' || (more && !s.hasMore)) return
    const id = ++request
    s.status = 'loading'
    s.purgePlan = []
    s.message = ''
    if (!more) {
      s.events = []
      s.selected.clear()
      s.expanded.clear()
    }
    if (!keepResults) s.results = []
    onChange()
    try {
      const f = s.filters
      const { data, error } = s.trash ? await getSupabase().rpc('list_recovery_trash', {
        p_center_id: context.centerId, p_offset: more ? s.events.length : 0,
      }) : await getSupabase().rpc('list_recovery_history', {
        p_center_id: context.centerId, p_module: f.module || null, p_actor_id: f.actor || null,
        p_operation: f.operation || null, p_from: f.from ? `${f.from}T00:00:00+07:00` : null,
        p_until: f.until ? new Date(Date.parse(`${f.until}T00:00:00+07:00`) + 86400000).toISOString() : null,
        p_before_id: more ? s.events.at(-1)?.id : null,
      })
      if (getState() !== s || id !== request) return
      if (error || !Array.isArray(data?.events)) throw Error('History unavailable')
      s.events.push(...(s.trash ? data.events.map(event => ({ ...event,
        id: event.event_id || event.record_id, limit: event.event_id ? null : 'NO_SNAPSHOT', operation: 'DELETE',
        changed_at: event.deleted_at, module: event.kind === 'student' ? 'hoc-vien' : 'thoi-khoa-bieu',
      })) : data.events))
      s.actors = data.actors || []
      s.hasMore = data.events.length === 100
      s.status = 'ready'
      for (const event of s.events) if (event.limit) s.selected.delete(event.id)
    } catch {
      if (getState() !== s || id !== request) return
      s.status = 'failed'
      s.message = 'Chưa tải được lịch sử. Vui lòng tải lại.'
    }
    onChange()
  }
  async function restore({ purge = false } = {}) {
    const s = getState()
    const context = getContext()
    if (!context || s.status !== 'ready' || (purge && !s.trash)) return
    const selected = purge ? s.purgePlan : s.events.filter(event => s.selected.has(event.id))
    if (!selected.length) return
    s.purgePlan = []
    s.status = 'restoring'
    s.purging = purge
    s.message = ''
    onChange()
    try {
      const { data, error } = await getSupabase().rpc(purge ? 'purge_recovery_trash' : 'restore_recovery_events', {
        p_center_id: context.centerId, p_event_ids: selected.map(event => event.id),
        ...(!purge ? { p_reviewed: Object.fromEntries(selected.filter(event => event.review_id).map(event => [event.id, event.review_id])) } : {}),
      })
      if (getState() !== s) return
      if (error || !Array.isArray(data)) throw Error('Restore unavailable')
      s.results = data
      s.selected.clear()
      s.status = 'ready'
      const succeeded = new Set(data.filter(result => result.ok).map(result => result.id))
      if (succeeded.size) {
        const affectedModules = [...new Set(s.events.filter(event => succeeded.has(event.id)).map(event => event.module))]
        void onRestored?.(affectedModules, context)
      }
      await load({ keepResults: true })
      if (getState() === s && purge && !data.length) {
        s.message = 'Không có mục đủ điều kiện để xóa hẳn.'
        onChange()
      }
    } catch {
      if (getState() !== s) return
      s.status = 'ready'
      s.message = 'Chưa xác nhận được kết quả. Hãy tải lại lịch sử trước khi thử lại.'
      onChange()
    }
  }
  return {
    getState, load, restore,
    preparePurge(visible) {
      const s = getState()
      if (!s.trash || s.status !== 'ready') return
      s.purgePlan = s.events.filter(event => event.event_id && !event.limit && !event.purge_limit
        && (visible || s.selected.has(event.id))).slice(0, 100).map(event => ({ ...event }))
      onChange()
    },
    cancelPurge() {
      getState().purgePlan = []
      onChange()
    },
    toggleTrash() {
      const s = getState()
      s.trash = !s.trash
      s.selected.clear()
      s.expanded.clear()
      return load()
    },
    reset() { request += 1; state = undefined },
    filter(values) {
      const s = getState()
      s.filters = { ...filters, ...values }
      s.selected.clear()
      s.expanded.clear()
      return load()
    },
    select(id, checked) {
      const s = getState()
      if (!checked) s.selected.delete(id)
      else if (s.selected.size < 100 && s.events.some(e => e.id === id && !e.limit && (!e.review_id || s.expanded.has(id)))) s.selected.add(id)
      onChange()
    },
    selectVisible() {
      const s = getState()
      const eligible = s.events.filter(event => !event.limit && !event.review_id)
      if (eligible.every(event => s.selected.has(event.id))) eligible.forEach(event => s.selected.delete(event.id))
      else for (const event of eligible) {
        if (s.selected.size === 100) break
        s.selected.add(event.id)
      }
      onChange()
    },
    expand(id) {
      const set = getState().expanded
      if (set.has(id)) set.delete(id)
      else set.add(id)
      onChange()
    },
  }
}

function options(values, selected, all) {
  return `<option value="">${all}</option>${Object.entries(values).map(([id, label]) =>
    `<option value="${html(id)}" ${id === selected ? 'selected' : ''}>${html(label)}</option>`).join('')}`
}

function preview(before, after) {
  const summarize = state => state?.payload
    ? { ...state.payload, 'Tình trạng bản ghi': state.deleted_at ? 'Đã xóa' : 'Đang dùng' }
    : state || {}
  const old = summarize(before)
  const current = summarize(after)
  const keys = [...new Set([...Object.keys(old), ...Object.keys(current)])]
    .filter(key => JSON.stringify(old[key]) !== JSON.stringify(current[key]))
  const value = input => typeof input === 'object' && input !== null ? JSON.stringify(input, null, 2) : input ?? '—'
  return keys.length ? `<table class="recovery-preview"><thead><tr><th>Trường</th><th>Trước</th><th>Sau</th></tr></thead><tbody>${keys.map(key =>
    `<tr><th scope="row">${html(Object.hasOwn(fieldLabels, key) ? fieldLabels[key] : key)}</th><td>${html(value(old[key]))}</td><td>${html(value(current[key]))}</td></tr>`).join('')}</tbody></table>`
    : '<p>Nội dung chính giữ nguyên. Thay đổi thuộc trạng thái hoặc phiên bản của bản ghi.</p>'
}

export function renderRecoveryHistory(state) {
  const { events, filters: f, actors, status, selected, expanded, results, trash, purging } = state
  const busy = status === 'loading' || status === 'restoring'
  const disabled = busy ? 'disabled' : ''
  const failed = results.filter(item => !item.ok)
  const purgePlan = state.purgePlan || []
  const eligible = events.filter(event => !event.limit && !event.review_id)
  const allSelected = eligible.every(event => selected.has(event.id))
  const title = trash ? 'Thùng rác' : 'Lịch sử phiên bản'
  return `<section class="settings-class-session-panel recovery-history" aria-label="${title}" data-preserve-scroll-key="${trash ? 'trash' : 'history'}">
    <div class="settings-panel-header"><h4>${title}</h4><div class="recovery-actions">
      <button type="button" data-recovery-action="trash" ${disabled}>${trash ? 'Về lịch sử phiên bản' : 'Mở Thùng rác'}</button>
      <button type="button" data-recovery-action="load" ${disabled}>Tải lại</button></div></div>
    ${trash ? '' : `<form class="settings-class-session-toolbar" data-recovery-filters>
      <label><span>Từ ngày</span><input name="from" type="date" value="${html(f.from)}" ${disabled}></label>
      <label><span>Đến ngày</span><input name="until" type="date" value="${html(f.until)}" ${disabled}></label>
      <label><span>Mô-đun</span><select name="module" ${disabled}>${options(modules, f.module, 'Tất cả mô-đun')}</select></label>
      <label><span>Người thực hiện</span><select name="actor" ${disabled}>${options(Object.fromEntries(actors.map(actor => [actor.id, actor.name || actor.id])), f.actor, 'Tất cả tài khoản')}</select></label>
      <label><span>Thao tác</span><select name="operation" ${disabled}>${options(operations, f.operation, 'Tất cả thao tác')}</select></label>
      <button type="submit" ${disabled}>Lọc</button>
    </form>`}
    <div class="recovery-actions"><button type="button" data-recovery-action="select-visible" ${busy || !eligible.length ? 'disabled' : ''}>${allSelected && eligible.length ? 'Bỏ chọn các mục hiển thị' : 'Chọn các mục đủ điều kiện'}</button>
      <span>Đã chọn ${selected.size}/100</span> <button type="button" data-recovery-action="restore" ${busy || !selected.size ? 'disabled' : ''}>Khôi phục mục đã chọn</button>
      ${trash ? `<button type="button" data-recovery-action="purge" ${busy || !events.some(e => selected.has(e.id) && !e.purge_limit) ? 'disabled' : ''}>Xóa hẳn mục đủ điều kiện đã chọn</button>
      <button type="button" data-recovery-action="purge-all" ${busy || !eligible.some(event => !event.purge_limit) ? 'disabled' : ''}>Dọn mục đủ điều kiện</button>` : ''}</div>
    ${purgePlan.length ? `<section aria-label="Xác nhận xóa hẳn"><h5>Xóa hẳn ${purgePlan.length} mục dưới đây?</h5>
      <p>Bản sao trong Lịch sử phiên bản của các mục này cũng sẽ bị dọn.</p>
      <ol class="recovery-purge-plan">${purgePlan.map(item => `<li>${html(kinds[item.kind])} · ${html(item.name || item.record_id)} · #${html(item.id)}</li>`).join('')}</ol>
      <button type="button" data-recovery-action="confirm-purge">Xác nhận xóa hẳn</button>
      <button type="button" data-recovery-action="cancel-purge">Hủy</button></section>` : ''}
    ${state.message ? `<p role="alert">${html(state.message)}</p>` : ''}
    ${results.length ? `<div role="status"><p>${purging ? 'Đã xóa hẳn' : 'Đã khôi phục'} ${results.length - failed.length}/${results.length} mục.</p>
      ${failed.length ? `<ul>${failed.map(item => `<li>#${html(item.id)} · ${html(limits[item.limit] || limits.BUSINESS_RULE)}</li>`).join('')}</ul>` : ''}</div>` : ''}
    ${status === 'restoring' ? `<p role="status">${purging ? 'Đang xóa hẳn…' : 'Đang khôi phục…'}</p>` : status === 'loading' ? '<p role="status">Đang tải…</p>' : ''}
    ${status === 'ready' && !events.length ? '<p>Không có thay đổi phù hợp.</p>' : ''}
    <ol class="recovery-events">${events.map(event => {
      const row = event.after || event.before || {}
      const name = event.name || row.payload?.fullName || row.payload?.name || row.package_name || row.document_code || row.receipt_number || row.title || row.name
      const actor = event.actor_name || event.actor_id || 'Hệ thống'
      return `<li><div class="recovery-event-heading">
        <input type="checkbox" aria-label="Chọn thay đổi ${html(event.id)}" data-recovery-select="${html(event.id)}" ${selected.has(event.id) ? 'checked' : ''} ${event.limit || busy || (event.review_id && !expanded.has(event.id) && !selected.has(event.id)) ? 'disabled' : ''}>
        <button type="button" data-recovery-expand="${html(event.id)}" aria-expanded="${expanded.has(event.id)}">${trash ? 'Đã xóa' : html(operations[event.operation])} · ${html(kinds[event.kind] || modules[event.module])}${name ? ` · ${html(name)}` : ''}</button>
        <small>#${html(event.id)} · ${html(dateFormat.format(new Date(event.changed_at)))} · ${html(actor)}</small>
      </div>
      ${event.limit ? `<small>${html(limits[event.limit] || limits.BUSINESS_RULE)}</small>` : ''}
      ${event.purge_limit && !event.limit ? `<small>${html(limits[event.purge_limit])}</small>` : ''}
      ${event.review_id ? '<small>Mở để so sánh phiên bản sẽ khôi phục với dữ liệu hiện tại.</small>' : ''}
      ${expanded.has(event.id) ? `<div><p>Mã bản ghi ${html(event.record_id)}${event.purged_code ? ` · Mã đã cấp ${html(event.purged_code)}` : ''}${event.restored_event_id ? ` · Khôi phục từ #${html(event.restored_event_id)}` : ''}</p>${event.review_id ? '<p>Cột Trước là phiên bản sẽ khôi phục. Cột Sau là dữ liệu hiện tại.</p>' : ''}${!trash && (event.before || event.after) ? preview(event.before, event.current || event.after) : ''}
      ${event.previous_enrollments?.length ? `<p>Lớp trước thay đổi: ${event.previous_enrollments.map(entry =>
        `${html(entry.class_session_id)} (${html(entry.weekdays.join(', '))})`).join(' · ')}</p>` : ''}</div>` : ''}</li>`
    }).join('')}</ol>
    ${state.hasMore ? `<button type="button" data-recovery-action="more" ${disabled}>Xem thêm</button>` : ''}
  </section>`
}
