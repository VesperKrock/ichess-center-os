// Advisory read model only. Existing lifecycle RPCs remain the mutation authority.
type Row = Record<string, any>
export function reviewCenterManagement(centerId: string, governance: Row, members: Row[], commands: Row[], events: Row[]) {
  if (!governance || governance.center_id !== centerId ||
      [...members,...commands,...events].some(row => row.center_id !== centerId)) {
    throw new Error('management_scope_mismatch')
  }
  const current = members.filter(m => ['active','pending_credential','restore_pending','reset_required','revoke_pending'].includes(m.status))
  const active = current.filter(m => m.status === 'active')
  const canonical = members.find(m => m.id === governance.canonical_admin_membership_id)
  const open = commands.filter(c => ['prepared','repair_required'].includes(c.state))
  const reasons: string[] = []
  if (active.length > 1) reasons.push('multiple_active')
  if (governance.canonical_admin_membership_id && !canonical) reasons.push('canonical_missing')
  if (active.some(m => m.id !== governance.canonical_admin_membership_id)) reasons.push('canonical_mismatch')
  if (open.some(c => Number(c.expected_governance_version) !== Number(governance.governance_version))) reasons.push('stale_command')
  if (open.some(c => c.action === 'provision_admin' && governance.canonical_admin_membership_id &&
      c.target_membership_id !== governance.canonical_admin_membership_id)) reasons.push('canonical_pending_conflict')
  if (current.length > 1 && !open.some(c => c.action === 'replace_admin' && c.predecessor_membership_id === canonical?.id &&
      current.every(m => [c.predecessor_membership_id,c.target_membership_id].includes(m.id)))) reasons.push('multiple_candidates')
  if (open.some(c => c.state === 'repair_required')) reasons.push('repair_required')
  return {
    status: reasons.length ? 'support' : 'ready', reasons,
    active_count: active.length, pending_count: current.filter(m => m.status !== 'active').length,
    canonical_status: canonical?.status || 'none',
    // Never return emails, command payload, actor/target identifiers, receipts or secrets.
    history: events.slice(0,20).map(e => ({event_type:String(e.event_type),created_at:String(e.created_at)})),
  }
}
