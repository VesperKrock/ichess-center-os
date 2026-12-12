import { canReissueInitialCredential } from './account-lifecycle.js'

export function getInternalAdminPresentation(account) {
  const review = account?.managementReview
  const state = account?.state || account?.status
  if (account?.capability?.status !== 'ready' || !review || review.status === 'unavailable') {
    return { label: 'Cần hỗ trợ', blocked: true, note: 'Chưa xác minh được trạng thái quản trị. Tải lại để kiểm tra; chưa thực hiện thay đổi tài khoản.' }
  }
  if (review.status !== 'ready' || account?.commandState === 'repair_required' ||
      ['multiple_active_admins','initial_credential_review_required','email_unavailable'].includes(state) ||
      (account?.initialCredentialAttemptState === 'claimed' && !canReissueInitialCredential(account))) {
    return { label: 'Cần hỗ trợ', blocked: true, note: 'Có thay đổi tài khoản chưa thể hoàn tất an toàn. Giữ nguyên quyền và dữ liệu; không cấp lại mật khẩu khi chưa đối soát.' }
  }
  if (account?.isRevoked || state === 'revoked') return {label:'Đã thu hồi quyền',blocked:false,note:'Tài khoản không còn quyền vào cơ sở. Dữ liệu và lịch sử vẫn được giữ.'}
  if (account?.isActive && state === 'active') return {label:'Đang hoạt động',blocked:false,note:'Admin phụ trách cơ sở. Thay Admin chỉ thay quyền, không xóa dữ liệu.'}
  if (['pending_credential','restore_pending','reset_required'].includes(state)) return {
    label:'Chờ kích hoạt', blocked:false,
    note:canReissueInitialCredential(account)
      ? 'Người nhận đăng nhập bằng mật khẩu tạm và tự đặt mật khẩu mới. Nếu mất thông tin bàn giao, hãy cấp lại; mật khẩu cũ không xem lại được.'
      : 'Người nhận cần hoàn tất đổi mật khẩu. Nếu mất thông tin bàn giao, liên hệ hỗ trợ; không tạo trùng tài khoản hoặc thử đổi mật khẩu nhiều lần.',
  }
  if (state === 'revoke_pending') return {label:'Cần hỗ trợ',blocked:true,note:'Việc thu hồi đang được đối soát. Chưa thực hiện thêm thay đổi.'}
  if (account?.exists === false && state === 'none' && !review.active_count && !review.pending_count) return {label:'Chưa có Admin',blocked:false,note:'Thiết lập một Admin phụ trách. Owner, giáo viên và nhân viên giữ quyền hiện hành.'}
  return {label:'Cần hỗ trợ',blocked:true,note:'Trạng thái chưa rõ. Không coi là cơ sở chưa có Admin.'}
}

export function getManagementReasonLabel(code) {
  return ({multiple_active:'Có nhiều Admin đang hoạt động',canonical_missing:'Chưa xác minh được Admin chính thức',
    canonical_mismatch:'Admin hoạt động khác Admin chính thức',stale_command:'Yêu cầu đang mở dùng trạng thái quản trị cũ',
    canonical_pending_conflict:'Admin chính thức khác người đang chờ thiết lập',multiple_candidates:'Có nhiều ứng viên Admin chưa hoàn tất',
    repair_required:'Thay đổi trước cần đối soát'})[code] || 'Cần kiểm tra trạng thái quản trị'
}

export function getManagementEventLabel(type) {
  const centerLabel = {
    CENTER_RENAME: 'Cập nhật thông tin cơ sở', CENTER_ARCHIVE: 'Lưu trữ cơ sở',
    CENTER_DELETE: 'Xóa cơ sở', CENTER_RESTORE: 'Khôi phục cơ sở',
  }[type]
  if (centerLabel) return centerLabel
  if (/INITIAL_CREDENTIAL/.test(type)) return 'Xử lý thông tin kích hoạt'
  if (/REVOK/.test(type)) return 'Thu hồi quyền'
  if (/RESTOR/.test(type)) return 'Khôi phục quyền'
  if (/CREDENTIAL|PASSWORD/.test(type)) return 'Xử lý đổi mật khẩu'
  if (/FINAL|ACTIV/.test(type)) return 'Hoàn tất thay đổi quyền'
  if (/PREPAR/.test(type)) return 'Chuẩn bị thay đổi tài khoản'
  return 'Ghi nhận thay đổi quản trị'
}
