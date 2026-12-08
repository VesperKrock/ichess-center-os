// Navigation reflects server-issued authority; it never creates a membership.
export function ownerNeedsConsole(status) {
  return status.authStatus === 'signed-in' && Boolean(status.user) &&
    status.isSystemOwner === true && !status.credentialChangeRequired &&
    (status.membershipStatus !== 'loaded' || !status.centerId)
}

export function centerLifecycleLabel(center) {
  return center.deletedAt ? 'Đã xóa — có thể khôi phục' :
    center.status === 'archived' ? 'Đã lưu trữ' :
      center.status === 'active' ? 'Đang hoạt động' : 'Tạm dừng'
}
