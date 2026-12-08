import type { SupabaseClient } from '@supabase/supabase-js'

type Input = Record<string, unknown>
const uuid = (value: unknown): value is string => typeof value === 'string' &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
const version = (value: unknown) => typeof value === 'number' && Number.isSafeInteger(value) && value > 0
const rejected = (code: string, status = 409) => ({ status, body: { ok: false, code } })

// Call only after auth.getUser(token) has validated the bearer, not on an
// unverified client JWT. auth.sessions validates subject and login generation.
export function verifiedSessionId(token: string, userId: string): string | null {
  try {
    const claims = JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')))
    return claims.sub === userId && uuid(claims.session_id) ? claims.session_id : null
  } catch { return null }
}

export function initialTemporaryPassword() {
  // 192 random bits, unbiased hexadecimal encoding, plus required character classes.
  return 'Aa7!' + Array.from(crypto.getRandomValues(new Uint8Array(24)),
    (byte) => byte.toString(16).padStart(2, '0')).join('')
}

export async function runInitialCredential(
  admin: SupabaseClient, actorId: string, operation: 'reissue' | 'complete',
  body: Input, sessionId: string | null = null,
) {
  const commandId = body.command_id
  if (!uuid(commandId)) return rejected('invalid_request', 400)
  if (operation === 'reissue' && (
    typeof body.center_id !== 'string' || !body.center_id.trim() ||
    !uuid(body.target_membership_id) ||
    !version(body.expected_governance_version) || !version(body.expected_membership_version) ||
    !version(body.expected_credential_version) || typeof body.idempotency_key !== 'string' ||
    body.idempotency_key.length < 8 || body.idempotency_key.length > 200
  )) return rejected('invalid_request', 400)
  if (operation === 'complete' && !sessionId) return rejected('initial_credential_fresh_login_required')
  const params = {
    p_command_id: commandId,
    p_actor_user_id: actorId,
    p_operation: operation,
    p_request_id: operation === 'complete' ? `complete:${commandId}:${sessionId}` : body.idempotency_key,
    ...(operation === 'reissue' ? {
      p_center_id: body.center_id,
      p_target_membership_id: body.target_membership_id,
      p_governance_version: body.expected_governance_version,
      p_membership_version: body.expected_membership_version,
      p_credential_version: body.expected_credential_version,
    } : { p_session_id: sessionId }),
  }
  let claim
  try {
    const result = await admin.rpc('arg2_claim_initial_credential', params)
    if (result.error) {
      const code = result.error.message || ''
      // Do not return database internals or arbitrary error text.
      const allowed = ['owner_required', 'target_mismatch', 'credential_version_stale',
        'idempotency_intent_conflict', 'initial_credential_not_eligible',
        'initial_credential_fresh_login_required']
      return rejected(allowed.find((item) => code === `arg2_${item}`) || 'initial_credential_not_available')
    }
    claim = result.data
  } catch { return rejected('initial_credential_status_unknown', 503) }
  if (!claim?.ok) return rejected(claim?.code === 'initial_credential_in_progress'
    ? claim.code : 'initial_credential_not_eligible')
  if (claim.replayed) {
    if (claim.state !== 'applied') return rejected('initial_credential_in_progress')
    if (operation === 'reissue') return rejected('duplicate_request_secret_not_replayable')
    return { status: 200, body: { ok: true, code: 'credential_change_complete',
      command_id: commandId, center_id: claim.center_id, requires_fresh_login: true, replayed: true } }
  }
  if (!uuid(claim.attempt_id) || !uuid(claim.target_user_id)) return rejected('initial_credential_status_unknown', 503)

  const password = operation === 'reissue' ? initialTemporaryPassword() : String(body.new_password || '')
  // Exactly one mutation per claimed attempt. Never retry this HTTP call, even
  // on a timeout. No getUser/email fallback, createUser or user_metadata proof.
  try {
    const result = await admin.auth.admin.updateUserById(claim.target_user_id, {
      password,
      app_metadata: { ichess_initial_credential_attempt: claim.attempt_id },
      user_metadata: { credential_state: operation === 'reissue' ? 'temporary' : 'ready', governance_command_id: commandId },
    })
    if (result.error) return rejected('initial_credential_status_unknown', 503)
  } catch { return rejected('initial_credential_status_unknown', 503) }

  try {
    const { data: finished, error } = await admin.rpc('arg2_finish_initial_credential', {
      p_attempt_id: claim.attempt_id, p_actor_user_id: actorId,
    })
    if (error || !finished?.ok) return rejected('initial_credential_status_unknown', 503)
    if (operation === 'reissue' && finished.replayed) return rejected('duplicate_request_secret_not_replayable')
    return { status: 200, body: operation === 'reissue' ? {
      ok: true, code: 'center_admin_initial_credential_reissued', command_id: commandId,
      center_id: claim.center_id, membership_status: 'pending_credential',
      temporary_password: password, password_display_once: true, credential_handoff_required: true,
    } : {
      ok: true, code: 'credential_change_complete', command_id: commandId,
      center_id: claim.center_id, requires_fresh_login: true,
    } }
  } catch { return rejected('initial_credential_status_unknown', 503) }
}
