import { normalizeTeacherDisplayName, validateTeacherDisplayName } from './class-session-teacher-display.js'
export const initialSettingsFilters = {
  query: '',
  status: 'all',
}

export const settingsTabOptions = [
  { id: 'center-info', label: 'Thông tin cơ sở' },
  { id: 'class-sessions', label: 'Ca học / Lớp' },
  { id: 'tuition-packages', label: 'Gói học phí' },
  { id: 'sample-data', label: 'Danh mục nhập liệu' },
]

export function createSettingsCenterProfileFormState(profile = {}) {
  return {
    values: {
      displayName: String(profile.displayName || profile.name || '').trim(),
      address: String(profile.address || '').trim(),
      phone: String(profile.phone || '').trim(),
      note: String(profile.note || '').trim(),
      renewalMaterialFee: profile.renewalMaterialFee != null
        && Number.isSafeInteger(Number(profile.renewalMaterialFee))
        ? String(profile.renewalMaterialFee)
        : '',
      receiptPrefix: String(profile.receiptPrefix || '').trim(),
      defaultReceiptCollectorName: String(profile.defaultReceiptCollectorName || '').trim(),
      initialStudentSetupEnabled: profile.initialStudentSetupEnabled === true,
    },
    errors: {},
    requestId: '',
  }
}

export function validateSettingsCenterProfileForm(values = {}) {
  const errors = {}
  const displayName = String(values.displayName || '').trim()
  if (!displayName) errors.displayName = 'Nhập tên hiển thị của cơ sở.'
  if (displayName.length > 120) errors.displayName = 'Tên hiển thị tối đa 120 ký tự.'
  if (String(values.address || '').trim().length > 300) errors.address = 'Địa chỉ tối đa 300 ký tự.'
  if (String(values.phone || '').trim().length > 40) errors.phone = 'Số điện thoại tối đa 40 ký tự.'
  if (String(values.note || '').trim().length > 500) errors.note = 'Ghi chú tối đa 500 ký tự.'
  const renewalMaterialFee = String(values.renewalMaterialFee ?? '').trim()
  if (!/^\d+$/.test(renewalMaterialFee)
    || !Number.isSafeInteger(Number(renewalMaterialFee))
    || Number(renewalMaterialFee) < 0) {
    errors.renewalMaterialFee = 'Phí giáo trình phải là số tiền không âm.'
  }
  if (!/^[A-Za-z0-9]{2,6}$/.test(String(values.receiptPrefix || '').trim())) {
    errors.receiptPrefix = 'Mã Phiếu Thu cần 2–6 ký tự A–Z hoặc 0–9.'
  }
  if (String(values.defaultReceiptCollectorName || '').trim().length > 120) {
    errors.defaultReceiptCollectorName = 'Tên người thu tiền tối đa 120 ký tự.'
  }
  return errors
}

export function createEmptySettingsTuitionPackageFormState() {
  return {
    mode: 'create',
    packageId: '',
    values: {
      packageName: '',
      programName: '',
      totalSessions: '',
      maxCompletionWeeks: '',
      defaultAmount: '',
      isActive: true,
      note: '',
    },
    errors: {},
    requestId: '',
  }
}

export function createEditSettingsTuitionPackageFormState(tuitionPackage = {}) {
  return {
    mode: 'edit',
    packageId: tuitionPackage.id || '',
    values: {
      packageName: tuitionPackage.packageName || '',
      programName: tuitionPackage.programName || '',
      totalSessions: String(tuitionPackage.totalSessions || ''),
      maxCompletionWeeks: tuitionPackage.maxCompletionWeeks == null
        ? ''
        : String(tuitionPackage.maxCompletionWeeks),
      defaultAmount: String(tuitionPackage.defaultAmount ?? ''),
      isActive: tuitionPackage.isActive !== false,
      note: tuitionPackage.note || '',
    },
    errors: {},
    requestId: '',
  }
}

export function validateSettingsTuitionPackageForm(values = {}) {
  const errors = {}
  const packageName = String(values.packageName || '').trim()
  const totalSessions = Number(values.totalSessions)
  const defaultAmountText = String(values.defaultAmount ?? '').trim()
  const defaultAmount = Number(defaultAmountText)
  const maxCompletionWeeks = String(values.maxCompletionWeeks ?? '').trim()
  if (!packageName) errors.packageName = 'Nhập tên gói học phí.'
  if (packageName.length > 120) errors.packageName = 'Tên gói tối đa 120 ký tự.'
  if (String(values.programName || '').trim().length > 120) errors.programName = 'Chương trình tối đa 120 ký tự.'
  if (!Number.isSafeInteger(totalSessions) || totalSessions < 1 || totalSessions > 1000) {
    errors.totalSessions = 'Số buổi cần là số nguyên từ 1 đến 1.000.'
  }
  if (!defaultAmountText) {
    errors.defaultAmount = 'Nhập học phí mặc định của gói.'
  } else if (!Number.isSafeInteger(defaultAmount) || defaultAmount < 0) {
    errors.defaultAmount = 'Học phí mặc định cần là số nguyên không âm.'
  }
  if (maxCompletionWeeks
    && (!Number.isSafeInteger(Number(maxCompletionWeeks))
      || Number(maxCompletionWeeks) < 1
      || Number(maxCompletionWeeks) > 5200)) {
    errors.maxCompletionWeeks = 'Thời gian hoàn thành cần là số tuần nguyên dương.'
  }
  if (String(values.note || '').trim().length > 500) errors.note = 'Ghi chú tối đa 500 ký tự.'
  return errors
}

export function retainSettingsDraftsOnRefresh(previousCenterId, nextCenterId, profileDraft, packageDraft) {
  return previousCenterId && previousCenterId === nextCenterId
    ? { profileDraft, packageDraft }
    : { profileDraft: null, packageDraft: null }
}

export function isCurrentSettingsDraftSubmission(submittingCenterId, currentCenterId, submittedDraft, currentDraft) {
  return Boolean(submittingCenterId && submittingCenterId === currentCenterId
    && submittedDraft && submittedDraft === currentDraft)
}

const classSessionStatusOptions = [
  { value: 'active', label: 'Đang dùng' },
  { value: 'inactive', label: 'Đã ngưng' },
]

const MAX_CLASS_SESSION_DAYS = 2

export const classSessionDayOptions = [
  { value: 'mon', label: 'T2' },
  { value: 'tue', label: 'T3' },
  { value: 'wed', label: 'T4' },
  { value: 'thu', label: 'T5' },
  { value: 'fri', label: 'T6' },
  { value: 'sat', label: 'T7' },
  { value: 'sun', label: 'CN' },
]

export function createEmptySettingsClassSessionFormState() {
  return {
    mode: 'create',
    classSessionId: null,
    values: {
      name: '',
      daysLabel: '',
      daysOfWeek: [],
      startTime: '',
      endTime: '',
      teacherDisplayName: '',
      note: '',
      status: 'active',
    },
    errors: {},
  }
}

export function createEditSettingsClassSessionFormState(classSession) {
  return {
    mode: 'edit',
    classSessionId: classSession.id,
    values: {
      name: classSession.name || classSession.displayLabel || '',
      daysLabel: classSession.daysLabel || '',
      daysOfWeek: normalizeClassSessionDaysOfWeek(classSession.daysOfWeek, classSession.daysLabel || classSession.dayLabel),
      startTime: classSession.startTime || '',
      endTime: classSession.endTime || '',
      teacherDisplayName: normalizeTeacherDisplayName(classSession.teacherDisplayName),
      note: classSession.note || '',
      status: classSession.status === 'inactive' ? 'inactive' : 'active',
    },
    errors: {},
  }
}

export function validateSettingsClassSessionForm(values) {
  const errors = {}
  const teacherError = validateTeacherDisplayName(values.teacherDisplayName)
  if (teacherError) errors.teacherDisplayName = teacherError
  const selectedDays = normalizeClassSessionDaysOfWeek(values.daysOfWeek, values.daysLabel)

  if (!selectedDays.length) {
    errors.daysOfWeek = 'Chọn ít nhất 1 ngày học.'
  }

  if (selectedDays.length > MAX_CLASS_SESSION_DAYS) {
    errors.daysOfWeek = 'Mỗi ca học chỉ chọn tối đa 2 ngày học.'
  }

  if (!String(values.startTime ?? '').trim()) {
    errors.startTime = 'Nhập giờ bắt đầu để tự sinh tên ca học.'
  } else if (!isValidTime(values.startTime)) {
    errors.startTime = 'Giờ bắt đầu cần đúng dạng HH:mm.'
  }

  if (!String(values.endTime ?? '').trim()) {
    errors.endTime = 'Nhập giờ kết thúc để tự sinh tên ca học.'
  } else if (!isValidTime(values.endTime)) {
    errors.endTime = 'Giờ kết thúc cần đúng dạng HH:mm.'
  }

  const startTime = normalizeSettingsClassSessionTime(values.startTime)
  const endTime = normalizeSettingsClassSessionTime(values.endTime)
  if (startTime && endTime && endTime <= startTime) {
    errors.endTime = 'Giờ kết thúc phải sau giờ bắt đầu trong cùng ngày.'
  }

  return errors
}

export function buildSettingsClassSessionFromForm(
  values,
  existingClassSession = null,
  classSessions = [],
) {
  const now = new Date().toISOString()
  const daysOfWeek = normalizeClassSessionDaysOfWeek(values.daysOfWeek, values.daysLabel).slice(0, MAX_CLASS_SESSION_DAYS)
  const daysLabel = buildClassSessionDaysLabel(daysOfWeek) || String(values.daysLabel ?? '').trim()
  const startTime = normalizeSettingsClassSessionTime(values.startTime)
  const endTime = normalizeSettingsClassSessionTime(values.endTime)
  const displayLabel = buildClassSessionAutoName({ daysOfWeek, daysLabel, startTime, endTime })
  const name = displayLabel

  return {
    ...existingClassSession,
    id: existingClassSession?.id || createClassSessionId(displayLabel || name, classSessions),
    name,
    daysOfWeek,
    daysLabel,
    dayLabel: daysLabel,
    startTime,
    endTime,
    displayLabel,
    status: values.status === 'inactive' ? 'inactive' : 'active',
    teacherDisplayName: normalizeTeacherDisplayName(values.teacherDisplayName),
    note: String(values.note ?? '').trim(),
    createdAt: existingClassSession?.createdAt || now,
    updatedAt: now,
  }
}

export function renderSettingsModule(
  classSessions = [],
  students = [],
  filters = initialSettingsFilters,
  formState = null,
  cloudDbPanelState = null,
  options = {},
) {
  const activeFilters = { ...initialSettingsFilters, ...filters }
  const visibleTabs = [...settingsTabOptions,
    ...(options.auditAccess === true ? [{ id: 'audit-log', label: 'Nhật ký thay đổi' }] : []),
    ...(options.recoveryAccess ? [{ id: 'recovery-history', label: 'Lịch sử phiên bản' }] : []),
  ]
  const activeTab = visibleTabs.some((tab) => tab.id === options.activeTab)
    ? options.activeTab
    : 'class-sessions'
  const centerSettingsState = options.centerSettingsState ?? {}
  const tuitionPackages = Array.isArray(options.tuitionPackages) ? options.tuitionPackages : []
  const classSessionDeletePolicies = options.classSessionDeletePolicies ?? {}
  const centerInfo = buildCenterInfo(centerSettingsState.centerProfile || options.centerInfo)
  const filteredClassSessions = getFilteredSettingsClassSessions(
    classSessions,
    students,
    activeFilters,
  )
  const stats = getClassSessionStats(classSessions)

  return `
    <section class="settings-module" aria-label="Cài đặt cơ sở">
      <div class="settings-header">
        <div class="settings-title-group">
          <span>CÀI ĐẶT CƠ SỞ</span>
          <div class="settings-title-subtitle">
            <h3>Cài đặt cơ sở</h3>
            <p>Quản lý các thiết lập vận hành của cơ sở.</p>
          </div>
        </div>
        <div class="settings-summary">
          <span>${stats.total} ca học</span>
          <span>${stats.active} ${activeTab === 'tuition-packages' ? 'đang hoạt động' : 'đang dùng'}</span>
          <span>${stats.inactive} ${activeTab === 'tuition-packages' ? 'ngưng hoạt động' : 'đã ngưng'}</span>
        </div>
      </div>

      <div class="settings-tabs" aria-label="Nhóm cài đặt">
        ${visibleTabs
          .map((tab) => `
            <button
              type="button"
              class="${tab.id === activeTab ? 'is-active' : ''}"
              data-settings-tab="${escapeAttribute(tab.id)}"
            >
              ${escapeHtml(tab.label)}
            </button>
          `)
          .join('')}
      </div>

      ${activeTab === 'audit-log' && options.auditAccess === true ? options.auditBody || '' : ''}
      ${activeTab === 'recovery-history' && options.recoveryAccess ? options.recoveryBody || '' : ''}
      ${activeTab === 'center-info' ? renderCenterInfoPanel(centerInfo, cloudDbPanelState, {
        centerSettingsState,
        centerProfileFormState: options.centerProfileFormState,
        wallpaperState: options.wallpaperState,
      }) : ''}
      ${activeTab === 'tuition-packages' ? renderTuitionPackagePanel(
        tuitionPackages,
        centerSettingsState,
        options.tuitionPackageFormState,
      ) : ''}
      ${activeTab === 'sample-data' ? renderSampleDataPanel() : ''}
      ${activeTab === 'class-sessions' ? `
      <section class="settings-class-session-panel" aria-label="Quản lý Ca học / Lớp">
        <div class="settings-panel-header">
          <div>
            <h4>Ca học / Lớp</h4>
            <p>Danh mục ca học dùng khi phân lớp học viên và lập thời khóa biểu. Giáo viên có thể để trống.</p>
          </div>
          <button type="button" data-settings-class-session-action="open-create">
            + Thêm ca học
          </button>
        </div>

        <div class="settings-class-session-toolbar">
          <label>
            <span>Tìm kiếm</span>
            <input
              type="search"
              value="${escapeAttribute(activeFilters.query)}"
              placeholder="Tìm tên ca, ngày học, ghi chú..."
              data-settings-filter="query"
            />
          </label>
          <label>
            <span>Trạng thái</span>
            <select data-settings-filter="status">
              ${renderOption('all', 'Tất cả trạng thái', activeFilters.status)}
              ${classSessionStatusOptions
                .map((option) => renderOption(option.value, option.label, activeFilters.status))
                .join('')}
            </select>
          </label>
        </div>

        <div class="settings-class-session-table-wrap">
          <table class="settings-class-session-table">
            <thead>
              <tr>
                <th>Ca học / Lớp</th>
                <th>Ngày học</th>
                <th>Giờ học</th>
                <th>Giáo viên (tên hiển thị)</th>
                <th>Số học viên</th>
                <th>Trạng thái</th>
                <th>Ghi chú</th>
                <th class="settings-ca-action-cell">Thao tác</th>
              </tr>
            </thead>
            <tbody>
              ${
                filteredClassSessions.length
                  ? filteredClassSessions
                      .map((classSession) => renderClassSessionRow(
                        classSession,
                        students,
                        classSessionDeletePolicies[classSession.id],
                      ))
                      .join('')
                  : renderEmptyClassSessionRow(classSessions.length)
              }
            </tbody>
          </table>
        </div>
      </section>
      ` : ''}

      ${formState ? renderSettingsClassSessionForm(formState, options.teacherOptions) : ''}
    </section>
  `
}

function renderCenterInfoPanel(centerInfo, cloudDbPanelState, options = {}) {
  const state = options.centerSettingsState || {}
  const ready = state.status === 'ready'
  return `
    <div class="settings-center-info-stack settings-info-panel">
      <section class="settings-center-profile-card" aria-label="Thông tin cơ sở">
        <div class="settings-panel-header">
          <div>
            <h4>Thông tin cơ sở</h4>
            <p>Tên hiển thị và thông tin liên hệ dùng chung trong đúng cơ sở hiện tại.</p>
          </div>
          <button type="button" data-settings-center-action="open-edit" ${ready && !state.isSaving ? '' : 'disabled aria-disabled="true"'}>Chỉnh sửa</button>
        </div>
        ${ready ? `<div class="settings-info-grid">
          ${renderInfoItem('Tên hiển thị', centerInfo.name)}
          ${renderInfoItem('Địa chỉ', centerInfo.address)}
          ${renderInfoItem('Số điện thoại', centerInfo.phone)}
          ${renderInfoItem('Trạng thái', getCenterOperationalStatusLabel(centerInfo.status), { status: true })}
        </div>
        <section class="settings-tuition-receipt-group" aria-label="Học phí & Phiếu Thu">
          <h5>Học phí & Phiếu Thu</h5>
          <div class="settings-info-grid">
            ${renderInfoItem('Phí giáo trình khi tái đăng ký', formatMoney(centerInfo.renewalMaterialFee))}
            ${renderInfoItem('Mã Phiếu Thu', centerInfo.receiptPrefix)}
            ${renderInfoItem('Người thu tiền mặc định', centerInfo.defaultReceiptCollectorName)}
            ${renderInfoItem('Thiết lập dữ liệu học viên ban đầu', centerInfo.initialStudentSetupEnabled ? 'Đang bật' : 'Đang tắt', { status: true })}
          </div>
          <p class="settings-product-note">Người thu tiền được điền sẵn khi ghi nhận thanh toán và có thể thay đổi cho từng giao dịch.</p>
        </section>` : renderCenterSettingsCapabilityNotice(state)}
      </section>
      ${renderCenterAppearancePanel(options.wallpaperState, state)}
      ${renderCloudDbPanel(cloudDbPanelState, centerInfo)}
      ${options.centerProfileFormState ? renderCenterProfileForm(options.centerProfileFormState, state) : ''}
    </div>
  `
}

function renderCenterAppearancePanel(wallpaperState = {}, centerSettingsState = {}) {
  const sourceLabels = {
    personal: 'Hình nền riêng trên thiết bị này',
    shared: 'Hình nền dùng chung của hệ thống',
    default: 'Nền mặc định của hệ thống',
  }
  const source = wallpaperState.source || 'default'
  const canManageShared = centerSettingsState.status === 'ready'
    && centerSettingsState.canManageSharedWallpaper === true
    && centerSettingsState.isSaving !== true
  return `
    <section class="settings-appearance-panel" aria-label="Giao diện cơ sở">
      <div>
        <h4>Hình nền của ứng dụng</h4>
        <p>Ưu tiên nền riêng trên thiết bị, sau đó nền dùng chung, cuối cùng là nền mặc định.</p>
      </div>
      <div class="settings-appearance-grid">
        <article>
          <span>Đang hiển thị</span>
          <strong>${escapeHtml(sourceLabels[source] || sourceLabels.default)}</strong>
        </article>
        <article>
          <span>Nền dùng chung</span>
          <strong>${centerSettingsState.status === 'ready'
            ? centerSettingsState.sharedWallpaper ? 'Đã thiết lập' : 'Chưa thiết lập'
            : centerSettingsState.status === 'loading' ? 'Đang tải...' : 'Chưa xác nhận'}</strong>
        </article>
        <article>
          <span>Nền riêng</span>
          <strong>${wallpaperState.hasPersonal ? 'Chỉ trên tài khoản/thiết bị này' : 'Chưa đặt'}</strong>
        </article>
      </div>
      <div class="settings-wallpaper-actions">
        <label class="settings-wallpaper-file"><span>Chọn nền riêng</span><input type="file" accept="image/png,image/jpeg,image/webp" data-settings-wallpaper-file="personal" /></label>
        <button type="button" data-settings-wallpaper-action="clear-personal" ${wallpaperState.hasPersonal ? '' : 'disabled'}>Bỏ nền riêng</button>
        ${canManageShared ? `
          <label class="settings-wallpaper-file is-shared"><span>Đổi nền dùng chung</span><input type="file" accept="image/png,image/jpeg,image/webp" data-settings-wallpaper-file="shared" /></label>
          <button type="button" data-settings-wallpaper-action="clear-shared" ${centerSettingsState.sharedWallpaper ? '' : 'disabled'}>Bỏ nền dùng chung</button>
        ` : ''}
      </div>
      ${wallpaperState.message ? `<p class="settings-wallpaper-message ${wallpaperState.messageTone === 'error' ? 'is-error' : ''}" role="status">${escapeHtml(wallpaperState.message)}</p>` : ''}
      <p class="settings-product-note">Nền riêng chỉ áp dụng trên tài khoản và thiết bị này. Chủ hệ thống quản lý nền dùng chung. Hệ thống luôn giữ chữ dễ đọc trên hình nền.</p>
    </section>
  `
}

function renderTuitionPackagePanel(tuitionPackages, state = {}, formState = null) {
  const ready = state.status === 'ready'
  return `
    <section class="settings-class-session-panel settings-tuition-package-panel" aria-label="Gói học phí">
      <div class="settings-panel-header">
        <div>
          <h4>Gói học phí</h4>
          <p>Cấu hình các gói mà cơ sở dùng khi gán học phí cho học viên.</p>
        </div>
        <button type="button" data-settings-package-action="open-create" ${ready && !state.isSaving ? '' : 'disabled aria-disabled="true"'}>+ Thêm gói</button>
      </div>
      <p class="settings-product-note">Có thể nhập số buổi từ 1 đến 1000. Gói ngưng hoạt động không dùng cho lượt gán mới; hồ sơ học phí cũ vẫn được giữ nguyên.</p>
      ${!ready || state.message ? renderCenterSettingsCapabilityNotice(state) : ''}
      <div class="settings-class-session-table-wrap">
        <table class="settings-class-session-table">
          <thead>
            <tr>
              <th>Tên gói</th>
              <th>Chương trình</th>
              <th>Số buổi</th>
              <th>Mức mặc định</th>
              <th>Thời gian tối đa</th>
              <th>Trạng thái</th>
              <th>Ghi chú</th>
              <th>Thao tác</th>
            </tr>
          </thead>
          <tbody>
            ${
              tuitionPackages.length
                ? tuitionPackages.map((tuitionPackage) => `
                  <tr>
                    <td><strong>${escapeHtml(tuitionPackage.packageName)}</strong></td>
                    <td>${escapeHtml(tuitionPackage.programName || 'Dùng chung')}</td>
                    <td>${escapeHtml(tuitionPackage.totalSessions)}</td>
                    <td>${escapeHtml(formatMoney(tuitionPackage.defaultAmount))}</td>
                    <td>${tuitionPackage.maxCompletionWeeks ? `${escapeHtml(tuitionPackage.maxCompletionWeeks)} tuần` : '—'}</td>
                    <td><span class="settings-status-badge ${tuitionPackage.isActive ? '' : 'inactive'}">${tuitionPackage.isActive ? 'Đang hoạt động' : 'Ngưng hoạt động'}</span></td>
                    <td>${escapeHtml(tuitionPackage.note || '—')}</td>
                    <td><div class="settings-class-session-actions"><button type="button" data-settings-package-action="open-edit" data-settings-package-id="${escapeAttribute(tuitionPackage.id)}" ${state.isSaving ? 'disabled' : ''}>Sửa</button><button type="button" data-settings-package-action="toggle-status" data-settings-package-id="${escapeAttribute(tuitionPackage.id)}" ${state.isSaving ? 'disabled' : ''}>${tuitionPackage.isActive ? 'Ngưng hoạt động' : 'Kích hoạt'}</button></div></td>
                  </tr>
                `).join('')
                : `<tr><td class="settings-empty" colspan="8">${ready ? 'Chưa có gói học phí nào trong danh mục.' : 'Danh mục gói học phí chưa tải.'}</td></tr>`
            }
          </tbody>
        </table>
      </div>
      ${formState ? renderTuitionPackageForm(formState, state) : ''}
    </section>
  `
}

function renderCenterSettingsCapabilityNotice(state = {}) {
  const status = state.status || 'idle'
  if (status === 'ready' && !state.message) return ''
  const messages = {
    idle: 'Cài đặt cơ sở chưa sẵn sàng. Vui lòng bấm Làm mới.',
    loading: 'Đang tải Cài đặt cơ sở...',
    unavailable: 'Chưa tải được Cài đặt cơ sở. Vui lòng bấm Làm mới để thử lại.',
    failed: 'Chưa tải được Cài đặt cơ sở. Vui lòng bấm Làm mới để thử lại.',
    ready: state.message || '',
  }
  return `<p class="settings-capability-notice is-${escapeAttribute(status)}" role="status">${escapeHtml(messages[status] || messages.failed)}</p>`
}

function renderCenterProfileForm(formState, state) {
  const values = formState.values || {}
  const errors = formState.errors || {}
  return `
    <div class="settings-form-backdrop" role="presentation">
      <form class="settings-class-session-form settings-center-profile-form" data-settings-center-form aria-label="Chỉnh sửa thông tin cơ sở">
        <div class="settings-form-header"><h4>Chỉnh sửa thông tin cơ sở</h4><button type="button" data-settings-center-action="cancel" aria-label="Đóng">×</button></div>
        <div class="settings-form-grid">
          ${renderSettingsTextField('center', 'displayName', 'Tên hiển thị *', values.displayName, errors.displayName, { className: 'span-full' })}
          ${renderSettingsTextField('center', 'address', 'Địa chỉ vận hành', values.address, errors.address)}
          ${renderSettingsTextField('center', 'phone', 'Số điện thoại', values.phone, errors.phone)}
          <fieldset class="settings-tuition-receipt-fields">
            <legend>Học phí & Phiếu Thu</legend>
            ${renderSettingsTextField('center', 'renewalMaterialFee', 'Phí giáo trình khi tái đăng ký', values.renewalMaterialFee, errors.renewalMaterialFee, { type: 'number', min: '0', step: '1' })}
            ${renderSettingsTextField('center', 'receiptPrefix', 'Mã Phiếu Thu *', values.receiptPrefix, errors.receiptPrefix, { placeholder: 'Ví dụ: DH' })}
            ${renderSettingsTextField('center', 'defaultReceiptCollectorName', 'Người thu tiền mặc định', values.defaultReceiptCollectorName, errors.defaultReceiptCollectorName, { className: 'span-full', placeholder: 'Ví dụ: Hoàng Thị Vân' })}
            <p class="settings-product-note">Được điền sẵn khi ghi nhận thanh toán và có thể thay đổi cho từng giao dịch.</p>
            <label class="settings-initial-student-setup span-full">
              <input type="checkbox" data-settings-center-field="initialStudentSetupEnabled" ${values.initialStudentSetupEnabled ? 'checked' : ''}/>
              <span><strong>Thiết lập dữ liệu học viên ban đầu</strong><small>Dùng khi đưa các học viên đã học tại trung tâm trước khi sử dụng iChess vào hệ thống.</small></span>
            </label>
          </fieldset>
          ${renderSettingsTextareaField('center', 'note', 'Ghi chú', values.note, errors.note)}
        </div>
        ${errors.form ? `<p class="settings-form-error">${escapeHtml(errors.form)}</p>` : ''}
        ${state.status !== 'ready' ? renderCenterSettingsCapabilityNotice(state) : ''}
        <div class="settings-form-actions"><button type="button" data-settings-center-action="cancel">Hủy</button><button type="submit" ${state.isSaving || state.status !== 'ready' ? 'disabled' : ''}>${state.isSaving ? 'Đang lưu...' : 'Lưu thay đổi'}</button></div>
      </form>
    </div>
  `
}

function renderTuitionPackageForm(formState, state) {
  const values = formState.values || {}
  const errors = formState.errors || {}
  const isEdit = formState.mode === 'edit'
  return `
    <div class="settings-form-backdrop" role="presentation">
      <form class="settings-class-session-form" data-settings-package-form aria-label="${isEdit ? 'Sửa' : 'Thêm'} gói học phí">
        <div class="settings-form-header"><h4>${isEdit ? 'Sửa' : 'Thêm'} gói học phí</h4><button type="button" data-settings-package-action="cancel" aria-label="Đóng">×</button></div>
        <div class="settings-form-grid">
          ${renderSettingsTextField('package', 'packageName', 'Tên gói *', values.packageName, errors.packageName, { className: 'span-full' })}
          ${renderSettingsTextField('package', 'programName', 'Chương trình', values.programName, errors.programName, { placeholder: 'Để trống nếu gói dùng chung' })}
          ${renderSettingsTextField('package', 'totalSessions', 'Tổng số buổi *', values.totalSessions, errors.totalSessions, { type: 'number', min: '1', max: '1000' })}
          ${renderSettingsTextField('package', 'maxCompletionWeeks', 'Thời gian tối đa hoàn thành khóa (tuần)', values.maxCompletionWeeks, errors.maxCompletionWeeks, { type: 'number', min: '1', max: '5200', placeholder: 'Để trống nếu chưa quy định' })}
          ${renderSettingsTextField('package', 'defaultAmount', 'Học phí mặc định (VNĐ) *', values.defaultAmount, errors.defaultAmount, { type: 'number', min: '0', step: '1' })}
          <label><span>Trạng thái</span><select data-settings-package-field="isActive"><option value="true" ${values.isActive !== false ? 'selected' : ''}>Đang hoạt động</option><option value="false" ${values.isActive === false ? 'selected' : ''}>Ngưng hoạt động</option></select></label>
          ${renderSettingsTextareaField('package', 'note', 'Ghi chú', values.note, errors.note)}
        </div>
        ${errors.form ? `<p class="settings-form-error">${escapeHtml(errors.form)}</p>` : ''}
        ${state.status !== 'ready' ? renderCenterSettingsCapabilityNotice(state) : ''}
        <div class="settings-form-actions"><button type="button" data-settings-package-action="cancel">Hủy</button><button type="submit" ${state.isSaving || state.status !== 'ready' ? 'disabled' : ''}>${state.isSaving ? 'Đang lưu...' : isEdit ? 'Lưu thay đổi' : 'Tạo gói'}</button></div>
      </form>
    </div>
  `
}

function renderSettingsTextField(scope, name, label, value, error = '', options = {}) {
  const attrs = [
    options.min ? `min="${escapeAttribute(options.min)}"` : '',
    options.max ? `max="${escapeAttribute(options.max)}"` : '',
    options.step ? `step="${escapeAttribute(options.step)}"` : '',
    options.placeholder ? `placeholder="${escapeAttribute(options.placeholder)}"` : '',
  ].filter(Boolean).join(' ')
  return `<label class="${[options.className || '', error ? 'has-error' : ''].filter(Boolean).join(' ')}"><span>${escapeHtml(label)}</span><input type="${escapeAttribute(options.type || 'text')}" value="${escapeAttribute(value ?? '')}" data-settings-${scope}-field="${escapeAttribute(name)}" ${attrs}/>${error ? `<small>${escapeHtml(error)}</small>` : ''}</label>`
}

function renderSettingsTextareaField(scope, name, label, value, error = '') {
  return `<label class="span-full ${error ? 'has-error' : ''}"><span>${escapeHtml(label)}</span><textarea data-settings-${scope}-field="${escapeAttribute(name)}" rows="3">${escapeHtml(value ?? '')}</textarea>${error ? `<small>${escapeHtml(error)}</small>` : ''}</label>`
}

function renderSampleDataPanel() {
  const groups = [
    ['Cấp độ học', ['Mới học', 'Cơ bản', 'Nâng cao']],
    ['Mốc bot', ['Starter', 'Practice', 'Challenge']],
    ['Trạng thái học viên', ['Đang học', 'Bảo lưu', 'Đã nghỉ']],
    ['Nhóm chăm sóc', ['Cần gọi lại', 'Theo dõi học phí', 'Cần lịch bù']],
  ]

  return `
    <section class="settings-class-session-panel settings-sample-data-panel" aria-label="Danh mục nhập liệu">
      <div class="settings-panel-header">
        <div>
          <h4>Danh mục nhập liệu</h4>
          <p>Các danh mục này giúp nhập liệu thống nhất trong cơ sở.</p>
        </div>
      </div>
      <div class="settings-sample-grid">
        ${groups.map(([title, items]) => `
          <article>
            <h5>${escapeHtml(title)}</h5>
            <div>
              ${items.map((item) => `<span>${escapeHtml(item)}</span>`).join('')}
            </div>
          </article>
        `).join('')}
      </div>
    </section>
  `
}

function renderInfoItem(label, value, options = {}) {
  return `
    <article class="${options.status ? 'is-status' : ''}">
      <span>${escapeHtml(label)}</span>
      <strong class="${[options.status ? 'settings-info-status-badge' : '', value ? '' : 'is-empty'].filter(Boolean).join(' ')}">${escapeHtml(value || 'Chưa cập nhật')}</strong>
    </article>
  `
}

function getCenterOperationalStatusLabel(status) {
  if (status === 'active' || status === 'Đang hoạt động') return 'Đang hoạt động'
  if (status === 'inactive') return 'Tạm ngưng'
  return 'Cần kiểm tra'
}

function buildCenterInfo(centerInfo = {}) {
  const code = centerInfo.centerCode || centerInfo.code || centerInfo.centerId
  const name = centerInfo.displayName || centerInfo.name
  const resolved = (centerInfo.ok === true || Number.isSafeInteger(Number(centerInfo.version)))
    && /^[A-Za-z0-9_-]{1,160}$/.test(String(code || '').trim())
  return {
    name: resolved ? (name || 'Chưa cập nhật') : 'Chưa xác định',
    code: resolved ? code : 'Chưa xác định',
    environment: centerInfo.environment || 'Vận hành chính',
    status: centerInfo.status || 'Đang hoạt động',
    address: centerInfo.address || '',
    phone: centerInfo.phone || '',
    renewalMaterialFee: centerInfo.renewalMaterialFee != null
      && Number.isSafeInteger(Number(centerInfo.renewalMaterialFee))
      ? Number(centerInfo.renewalMaterialFee)
      : null,
    receiptPrefix: centerInfo.receiptPrefix || '',
    defaultReceiptCollectorName: centerInfo.defaultReceiptCollectorName || '',
    initialStudentSetupEnabled: centerInfo.initialStudentSetupEnabled === true,
  }
}

export function getFilteredSettingsClassSessions(
  classSessions = [],
  students = [],
  filters = initialSettingsFilters,
) {
  const activeFilters = { ...initialSettingsFilters, ...filters }
  const query = normalizeSearchText(activeFilters.query)

  return [...classSessions]
    .filter((classSession) => {
      const matchesStatus =
        activeFilters.status === 'all' || classSession.status === activeFilters.status
      const matchesQuery =
        !query ||
        [
          classSession.name,
          classSession.displayLabel,
          classSession.daysLabel,
          classSession.startTime,
          classSession.endTime,
          classSession.teacherDisplayName,
          classSession.note,
        ].some((value) => normalizeSearchText(value).includes(query))

      return matchesStatus && matchesQuery
    })
    .sort((firstClassSession, secondClassSession) => {
      const firstStatusRank = firstClassSession.status === 'inactive' ? 1 : 0
      const secondStatusRank = secondClassSession.status === 'inactive' ? 1 : 0

      return (
        firstStatusRank - secondStatusRank ||
        compareText(firstClassSession.daysLabel, secondClassSession.daysLabel) ||
        compareText(firstClassSession.startTime, secondClassSession.startTime) ||
        compareText(getClassSessionDisplayLabel(firstClassSession), getClassSessionDisplayLabel(secondClassSession))
      )
    })
    .map((classSession) => ({
      ...classSession,
      studentCount: getClassSessionStudentCount(classSession.id, students),
    }))
}

export function getClassSessionStudentCount(classSessionId, students = []) {
  const targetId = String(classSessionId ?? '')
  return students.filter(
    (student) =>
      !student.isDeleted &&
      Array.isArray(student.classSessionIds) &&
      student.classSessionIds.map(String).includes(targetId),
  ).length
}

function renderClassSessionRow(classSession, students = [], deletePolicy = null) {
  const studentCount =
    typeof classSession.studentCount === 'number'
      ? classSession.studentCount
      : getClassSessionStudentCount(classSession.id, students)
  const statusLabel = getClassSessionStatusLabel(classSession.status)
  const actionLabel = classSession.status === 'inactive' ? 'Kích hoạt lại' : 'Ngưng dùng'
  const canDelete = deletePolicy?.ok === true && deletePolicy.canDelete === true
  const deleteReason = canDelete
    ? 'Xóa ca học chưa được sử dụng.'
    : deletePolicy?.message || 'Chưa xác minh được lịch sử phụ thuộc; hãy dùng Ngưng dùng.'

  return `
    <tr>
      <td>
        <strong title="${escapeAttribute(getClassSessionDisplayLabel(classSession))}">
          ${escapeHtml(getClassSessionDisplayLabel(classSession))}
        </strong>
      </td>
      <td>${escapeHtml(classSession.daysLabel || '—')}</td>
      <td>${escapeHtml(formatClassSessionTimeRange(classSession))}</td>
      <td>${classSession.teacherDisplayName
        ? escapeHtml(classSession.teacherDisplayName)
        : '<span class="settings-instructor-unassigned">Chưa có tên hiển thị</span>'}</td>
      <td>${studentCount} học viên</td>
      <td>
        <span class="settings-status-badge ${classSession.status === 'inactive' ? 'inactive' : ''}">
          ${statusLabel}
        </span>
      </td>
      <td title="${escapeAttribute(classSession.note || '')}">${escapeHtml(classSession.note || '—')}</td>
      <td class="settings-ca-action-cell">
        <div class="settings-class-session-actions">
          <button type="button" data-settings-class-session-action="open-edit" data-class-session-id="${escapeAttribute(classSession.id)}">
            Sửa
          </button>
          <button type="button" data-settings-class-session-action="toggle-status" data-class-session-id="${escapeAttribute(classSession.id)}">
            ${actionLabel}
          </button>
          <button
            type="button"
            data-settings-class-session-action="delete"
            data-class-session-id="${escapeAttribute(classSession.id)}"
            title="${escapeAttribute(deleteReason)}"
            ${canDelete ? '' : 'disabled aria-disabled="true"'}
          >
            Xóa
          </button>
        </div>
        ${canDelete ? '' : `<small class="settings-class-session-delete-note">${escapeHtml(deleteReason)}</small>`}
      </td>
    </tr>
  `
}

function renderEmptyClassSessionRow(totalClassSessions = 0) {
  const message = totalClassSessions
    ? 'Không tìm thấy ca học phù hợp.'
    : 'Chưa có ca học nào. Hãy thêm ca học/lớp để dùng khi nhập học viên và lập thời khóa biểu.'

  return `
    <tr>
      <td class="settings-empty" colspan="8">${message}</td>
    </tr>
  `
}

function renderCloudDbPanel(state = null, centerInfo = {}) {
  const panelState = {
    configStatus: 'missing-config',
    authStatus: 'signed-out',
    membershipStatus: 'idle',
    role: '',
    isLoading: false,
    localCounts: { student: 0, teacher: 0, class_session: 0 },
    cloudCounts: null,
    message: '',
    messageTone: '',
    readinessStatus: 'idle',
    ...state,
  }
  const canUseCloud =
    panelState.configStatus === 'configured' &&
    panelState.authStatus === 'signed-in' &&
    panelState.membershipStatus === 'loaded' &&
    Boolean(panelState.role)
  const cloudReady = canUseCloud && panelState.readinessStatus === 'ready'
  const syncLabel = panelState.isLoading
    ? 'Đang cập nhật'
    : cloudReady
      ? 'Đang hoạt động'
      : canUseCloud
        ? 'Đang kiểm tra'
        : 'Cần kiểm tra'
  const dataLabel = cloudReady ? 'Sẵn sàng' : 'Cần kiểm tra'
  const statusTone = cloudReady ? 'is-ready' : 'is-warning'
  const message = panelState.messageTone === 'error'
    ? 'Có lỗi đồng bộ. Vui lòng báo owner kiểm tra.'
    : ''

  return `
    <section class="settings-data-status-panel" aria-label="Trạng thái dữ liệu">
      <div class="settings-panel-header">
        <div>
          <h4>Trạng thái dữ liệu</h4>
          <p>Tình trạng dữ liệu dùng cho vận hành hằng ngày.</p>
        </div>
        <span class="settings-data-status-badge ${statusTone}">
          ${dataLabel}
        </span>
      </div>
      <div class="settings-data-status-grid">
        <span>Dữ liệu vận hành: <strong>${dataLabel}</strong></span>
        <span>Đồng bộ: <strong>${syncLabel}</strong></span>
        <span>Cơ sở: <strong>${escapeHtml(centerInfo.name || 'Chưa xác định')}</strong></span>
      </div>
      ${
        message
          ? `<p class="settings-data-status-message is-error">${message}</p>`
          : ''
      }
    </section>
  `
}

function renderSettingsClassSessionFormLegacy(formState) {
  const isEdit = formState.mode === 'edit'
  const title = isEdit ? 'Sửa ca học' : 'Thêm ca học'
  const values = formState.values ?? {}
  const errors = formState.errors ?? {}
  const autoName = buildClassSessionAutoName(values)

  return `
    <div class="settings-form-backdrop" role="presentation">
      <section class="settings-class-session-form" role="dialog" aria-modal="true" aria-label="${title}">
        <div class="settings-form-header">
          <h4>${title}</h4>
          <button type="button" data-settings-class-session-action="cancel-form" aria-label="Đóng form">×</button>
        </div>
        <div class="settings-form-grid">
          ${renderField('name', 'Tên ca học *', values.name, errors.name, {
            className: 'span-full',
            placeholder: 'T7 15:00-16:30',
          })}
          ${renderDaysOfWeekField(values.daysOfWeek, errors.daysOfWeek)}
          ${renderField('startTime', 'Giờ bắt đầu', values.startTime, errors.startTime, {
            type: 'time',
          })}
          ${renderField('endTime', 'Giờ kết thúc', values.endTime, errors.endTime, {
            type: 'time',
          })}
          ${renderStatusField(values.status)}
          ${renderField('note', 'Ghi chú', values.note, errors.note, {
            className: 'span-full',
          })}
        </div>
        <div class="settings-form-actions">
          <button type="button" data-settings-class-session-action="cancel-form">Hủy</button>
          <button type="button" data-settings-class-session-action="save-form">
            ${isEdit ? 'Lưu thay đổi' : 'Lưu ca học'}
          </button>
        </div>
      </section>
    </div>
  `
}

function renderSettingsClassSessionFormPrevious(formState) {
  const isEdit = formState.mode === 'edit'
  const title = isEdit ? 'Sửa ca học' : 'Thêm ca học'
  const values = formState.values ?? {}
  const errors = formState.errors ?? {}
  const autoName = buildClassSessionAutoName(values)

  return `
    <div class="settings-form-backdrop" role="presentation">
      <section class="settings-class-session-form" role="dialog" aria-modal="true" aria-label="${title}">
        <div class="settings-form-header">
          <h4>${title}</h4>
          <button type="button" data-settings-class-session-action="cancel-form" aria-label="Đóng form">×</button>
        </div>
        <div class="settings-form-grid">
          ${renderClassSessionAutoNamePreview(autoName)}
          ${renderDaysOfWeekField(values.daysOfWeek, errors.daysOfWeek)}
          ${renderField('startTime', 'Giờ bắt đầu', values.startTime, errors.startTime, {
            type: 'time',
          })}
          ${renderField('endTime', 'Giờ kết thúc', values.endTime, errors.endTime, {
            type: 'time',
          })}
          ${renderStatusField(values.status)}
          ${renderField('note', 'Ghi chú', values.note, errors.note, {
            className: 'span-full',
          })}
        </div>
        <div class="settings-form-actions">
          <button type="button" data-settings-class-session-action="cancel-form">Hủy</button>
          <button type="button" data-settings-class-session-action="save-form">
            ${isEdit ? 'Lưu thay đổi' : 'Lưu ca học'}
          </button>
        </div>
      </section>
    </div>
  `
}

function renderClassSessionAutoNamePreviewPrevious(autoName) {
  return `
    <div class="settings-class-session-auto-name span-full" data-settings-class-session-auto-name>
      <span>Tên ca học tự sinh</span>
      <strong>${escapeHtml(autoName || 'Chưa đủ thông tin')}</strong>
    </div>
  `
}

function renderSettingsClassSessionForm(formState, teacherOptions = []) {
  const isEdit = formState.mode === 'edit'
  const title = isEdit ? 'Sửa ca học' : 'Thêm ca học'
  const values = formState.values ?? {}
  const errors = formState.errors ?? {}
  const autoName = buildClassSessionAutoName(values)

  return `
    <div class="settings-form-backdrop" role="presentation">
      <section class="settings-class-session-form" role="dialog" aria-modal="true" aria-label="${title}">
        <div class="settings-form-header">
          <h4>${title}</h4>
          <button type="button" data-settings-class-session-action="cancel-form" aria-label="Đóng form" ${formState.isSaving ? 'disabled' : ''}>×</button>
        </div>
        <div class="settings-form-grid settings-class-session-form-grid">
          ${renderClassSessionAutoNamePreview(autoName)}
          ${renderDaysOfWeekField(values.daysOfWeek, errors.daysOfWeek)}
          ${renderClassSessionTimeFields(values, errors)}
          ${renderField('teacherDisplayName', 'Tên giáo viên hiển thị (không bắt buộc)', values.teacherDisplayName, errors.teacherDisplayName)}
          <small class="span-full">Tên hiển thị tại Ca học; không thay thế thông tin giáo viên thực tế của từng buổi học.</small>
          ${renderStatusField(values.status)}
          ${renderField('note', 'Ghi chú', values.note, errors.note)}
        </div>
        ${errors.form ? `<p class="settings-class-session-form-error" role="alert">${escapeHtml(errors.form)}</p>` : ''}
        <div class="settings-form-actions">
          <button type="button" data-settings-class-session-action="cancel-form" ${formState.isSaving ? 'disabled' : ''}>Hủy</button>
          <button type="button" data-settings-class-session-action="save-form" ${formState.isSaving ? 'disabled' : ''}>
            ${formState.isSaving ? 'Đang lưu…' : isEdit ? 'Lưu thay đổi' : 'Lưu ca học'}
          </button>
        </div>
      </section>
    </div>
  `
}

function renderClassSessionAutoNamePreview(autoName) {
  return `
    <div class="settings-class-session-auto-name span-full" data-settings-class-session-auto-name>
      <span>Tên ca học</span>
      <strong>${escapeHtml(autoName || 'Chưa đủ thông tin')}</strong>
    </div>
  `
}

function renderClassSessionTimeFields(values = {}, errors = {}) {
  return `
    <div class="settings-class-session-time-column">
      ${renderField('startTime', 'Giờ bắt đầu (24h)', values.startTime, errors.startTime, {
        placeholder: '06:30',
      })}
      ${renderField('endTime', 'Giờ kết thúc (24h)', values.endTime, errors.endTime, {
        placeholder: '08:00',
      })}
    </div>
  `
}

function renderField(name, label, value, error = '', options = {}) {
  return `
    <label class="${[options.className ?? '', error ? 'has-error' : ''].filter(Boolean).join(' ')}">
      <span>${label}</span>
      <input
        type="${options.type ?? 'text'}"
        value="${escapeAttribute(value ?? '')}"
        data-settings-class-session-field="${name}"
        ${options.placeholder ? `placeholder="${escapeAttribute(options.placeholder)}"` : ''}
      />
      ${error ? `<small>${escapeHtml(error)}</small>` : ''}
    </label>
  `
}

function renderDaysOfWeekField(values = [], error = '') {
  const selectedDays = normalizeClassSessionDaysOfWeek(values)

  return `
    <fieldset class="settings-days-field ${error ? 'has-error' : ''}">
      <legend>Ngày học *</legend>
      <div>
        ${classSessionDayOptions
          .map(
            (option) => {
              const inputId = `settings-class-session-day-${option.value}`

              return `
              <div class="settings-day-option">
                <input
                  id="${escapeAttribute(inputId)}"
                  type="checkbox"
                  value="${escapeAttribute(option.value)}"
                  data-settings-class-session-day
                  ${selectedDays.includes(option.value) ? 'checked' : ''}
                />
                <label data-settings-class-day-toggle="${escapeAttribute(option.value)}">${escapeHtml(option.label)}</label>
              </div>
            `
            },
          )
          .join('')}
      </div>
      ${error ? `<small>${escapeHtml(error)}</small>` : ''}
    </fieldset>
  `
}

function renderStatusField(value) {
  return `
    <label>
      <span>Trạng thái</span>
      <select data-settings-class-session-field="status">
        ${classSessionStatusOptions
          .map((option) => renderOption(option.value, option.label, value))
          .join('')}
      </select>
    </label>
  `
}

function getClassSessionStats(classSessions = []) {
  return {
    total: classSessions.length,
    active: classSessions.filter((classSession) => classSession.status !== 'inactive').length,
    inactive: classSessions.filter((classSession) => classSession.status === 'inactive').length,
  }
}

function buildClassSessionDisplayLabel({ name, daysLabel, startTime, endTime }) {
  if (daysLabel && startTime && endTime) {
    return `${daysLabel} ${startTime}-${endTime}`
  }

  return name
}

export function normalizeClassSessionDaysOfWeek(daysOfWeek, fallbackLabel = '') {
  const aliasMap = {
    monday: 'mon',
    t2: 'mon',
    tuesday: 'tue',
    t3: 'tue',
    wednesday: 'wed',
    t4: 'wed',
    thursday: 'thu',
    t5: 'thu',
    friday: 'fri',
    t6: 'fri',
    saturday: 'sat',
    t7: 'sat',
    sunday: 'sun',
    cn: 'sun',
  }
  const selectedDays = (Array.isArray(daysOfWeek) ? daysOfWeek : [])
    .map((day) => String(day || '').trim().toLowerCase())
    .map((day) => aliasMap[day] || day)
    .filter((day) => classSessionDayOptions.some((option) => option.value === day))
  const uniqueDays = Array.from(new Set(selectedDays)).sort(
    (firstDay, secondDay) => getClassSessionDayOrder(firstDay) - getClassSessionDayOrder(secondDay),
  )

  return uniqueDays.length ? uniqueDays : parseClassSessionDaysLabel(fallbackLabel)
}

export function buildClassSessionDaysLabel(daysOfWeek = []) {
  const labelsByDay = new Map(classSessionDayOptions.map((option) => [option.value, option.label]))
  return normalizeClassSessionDaysOfWeek(daysOfWeek)
    .map((day) => labelsByDay.get(day))
    .filter(Boolean)
    .join('-')
}

export function buildClassSessionAutoName(values = {}) {
  const daysOfWeek = normalizeClassSessionDaysOfWeek(values.daysOfWeek, values.daysLabel).slice(0, MAX_CLASS_SESSION_DAYS)
  const labelsByDay = new Map(classSessionDayOptions.map((option) => [option.value, option.label]))
  const daysLabel =
    daysOfWeek
      .map((day) => labelsByDay.get(day))
      .filter(Boolean)
      .join(' - ') || String(values.daysLabel || '').trim()
  const startTime = normalizeSettingsClassSessionTime(values.startTime)
  const endTime = normalizeSettingsClassSessionTime(values.endTime)

  if (!daysLabel || !startTime || !endTime) {
    return ''
  }

  return `${daysLabel} ${startTime} - ${endTime}`
}

function parseClassSessionDaysLabel(label = '') {
  const source = String(label || '').toUpperCase()
  const tokens = source.match(/CN|T[2-7]/g) || []
  const indexes = new Set()

  tokens.forEach((token) => {
    const startIndex = getClassSessionDayIndex(token)

    if (startIndex === null) {
      return
    }

    indexes.add(startIndex)
  })

  const daysByIndex = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']
  return Array.from(indexes)
    .sort((firstIndex, secondIndex) => getClassSessionDayOrder(daysByIndex[firstIndex]) - getClassSessionDayOrder(daysByIndex[secondIndex]))
    .map((index) => daysByIndex[index])
}

function getClassSessionDayIndex(label) {
  const normalizedLabel = String(label || '').trim().toUpperCase()

  if (normalizedLabel === 'CN') {
    return 0
  }

  const match = normalizedLabel.match(/^T([2-7])$/)
  return match ? Number(match[1]) - 1 : null
}

function getClassSessionDayOrder(day) {
  return classSessionDayOptions.findIndex((option) => option.value === day)
}

function formatClassSessionTimeRange(classSession) {
  if (classSession.startTime && classSession.endTime) {
    return `${classSession.startTime}-${classSession.endTime}`
  }

  return '—'
}

function getClassSessionDisplayLabel(classSession) {
  return String(classSession.displayLabel || classSession.name || 'Ca học').trim()
}

function getClassSessionStatusLabel(status) {
  return status === 'inactive' ? 'Đã ngưng' : 'Đang dùng'
}

function createClassSessionId(value, classSessions = []) {
  const safeSlug =
    normalizeSearchText(value)
      .replace(/[^a-z0-9]+/g, '-')
      .replace(/^-+|-+$/g, '')
      .slice(0, 48) || Date.now()
  const baseId = `class-session-${safeSlug}`
  const existingIds = new Set(classSessions.map((classSession) => String(classSession.id)))
  let id = baseId
  let suffix = 2

  while (existingIds.has(id)) {
    id = `${baseId}-${suffix}`
    suffix += 1
  }

  return id
}

function normalizeDisplayTime(value) {
  const source = String(value ?? '').trim()

  if (!source) {
    return ''
  }

  const match = source.match(/^(\d{1,2}):(\d{2})(?:\s*(SA|CH|AM|PM))?$/i)

  if (!match) {
    return source
  }

  let hour = Number(match[1])
  const minute = match[2]
  const period = String(match[3] || '').toUpperCase()

  if ((period === 'CH' || period === 'PM') && hour < 12) {
    hour += 12
  }

  if ((period === 'SA' || period === 'AM') && hour === 12) {
    hour = 0
  }

  return `${String(hour).padStart(2, '0')}:${minute}`
}

function isValidTime(value) {
  return Boolean(normalizeSettingsClassSessionTime(value))
}

export function normalizeSettingsClassSessionTime(value) {
  const match = String(value ?? '').trim().replace(/\s+/g, '').match(/^(\d{1,2})(?:(?:[:hg])(\d{2})|[hg])$/i)
  if (!match) return ''
  const hour = Number(match[1]), minute = Number(match[2] || 0)
  return hour <= 23 && minute <= 59
    ? `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}` : ''
}

function renderOption(value, label, selectedValue) {
  return `<option value="${escapeAttribute(value)}" ${
    String(value) === String(selectedValue) ? 'selected' : ''
  }>${escapeHtml(label)}</option>`
}

function compareText(firstValue, secondValue) {
  return String(firstValue ?? '').localeCompare(String(secondValue ?? ''), 'vi', {
    sensitivity: 'base',
  })
}

function normalizeSearchText(value) {
  return String(value ?? '')
    .trim()
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
}

function formatMoney(value) {
  if (value == null || value === '') return 'Chưa cập nhật'
  const amount = Number(value)

  if (!Number.isFinite(amount) || amount < 0) {
    return 'Chưa cập nhật'
  }

  return amount.toLocaleString('vi-VN', {
    style: 'currency',
    currency: 'VND',
    maximumFractionDigits: 0,
  })
}

function escapeAttribute(value) {
  return String(value).replace(/"/g, '&quot;')
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
}
