import { authorizeOwnerControlActor } from '../_shared/owner-control-session.ts'
import { createClient } from '@supabase/supabase-js'

type JsonRecord = Record<string, unknown>
const headers = {
  'Access-Control-Allow-Origin': Deno.env.get('CORS_ALLOWED_ORIGIN') || '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Content-Type': 'application/json',
}
const response = (status: number, body: JsonRecord) => new Response(JSON.stringify(body), { status, headers })
const bearer = (req: Request) => req.headers.get('Authorization')?.match(/^Bearer\s+(.+)$/i)?.[1] || ''
const value = (body: JsonRecord, key: string) => typeof body[key] === 'string' ? String(body[key]).trim() : ''

function temporaryPassword() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%^&*()-_=+'
  const chars = Array.from(crypto.getRandomValues(new Uint8Array(28)), (byte) => alphabet[byte % alphabet.length])
  chars.splice(0, 4, 'A', 'a', '7', '!')
  return chars.join('')
}
async function sha256(text: string) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('')
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers })
  if (req.method !== 'POST') return response(405, { ok: false, code: 'method_not_allowed' })
  const url = Deno.env.get('SUPABASE_URL')
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!url || !key) return response(500, { ok: false, code: 'server_misconfigured' })

  let body: JsonRecord
  try { body = await req.json() } catch { return response(400, { ok: false, code: 'invalid_request' }) }
  if (['password', 'temporary_password', 'new_password', 'actor_user_id'].some((field) => field in body)) {
    return response(400, { ok: false, code: 'forbidden_client_fields' })
  }

  const centerId = value(body, 'center_id')
  const requestId = value(body, 'idempotency_key')
  const membershipId = value(body, 'target_membership_id')
  const governanceVersion = Number(body.expected_governance_version)
  const membershipVersion = Number(body.expected_membership_version)
  if (!centerId || requestId.length < 8 || !membershipId ||
      !Number.isInteger(governanceVersion) || !Number.isInteger(membershipVersion)) {
    return response(400, { ok: false, code: 'invalid_request' })
  }

  const token = bearer(req)
  const admin = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { apikey: key, Authorization: `Bearer ${key}` } },
  })
  const { data: actorData, error: actorError } = await admin.auth.getUser(token)
  if (actorError || !actorData?.user?.id) return response(401, { ok: false, code: 'unauthorized' })
  if (!await authorizeOwnerControlActor(admin, token, actorData.user.id, true)) return response(403, { ok: false, code: 'owner_control_session_required' })
  const actorId = actorData.user.id
  const intentHash = await sha256(JSON.stringify([
    'reset_admin', centerId, membershipId, governanceVersion, membershipVersion,
  ]))
  const { data: prepared, error: prepareError } = await admin.rpc('owner_control_arg2_prepare_lifecycle_command', {
    p_center_id: centerId,
    p_request_id: requestId,
    p_action: 'reset_admin',
    p_intent_hash: intentHash,
    p_actor_user_id: actorId,
    p_expected_governance_version: governanceVersion,
    p_target_membership_id: membershipId,
    p_expected_membership_version: membershipVersion,
    p_target_email_hash: null,
    p_target_email_masked: null,
    p_expires_at: null,
    p_safe_context: {},
  })
  if (prepareError) return response(409, { ok: false, code: prepareError.message || 'prepare_failed' })
  if (prepared?.replayed && (
    !['prepared', 'repair_required'].includes(String(prepared.state)) ||
    !['prepared', 'awaiting_credential'].includes(String(prepared.stage)) ||
    body.repair !== true
  )) {
    return response(409, { ok: false, code: prepared.state === 'repair_required' ? 'repair_required' : 'duplicate_request_secret_not_replayable' })
  }
  const targetUserId = String(prepared?.target_user_id || '')
  if (!targetUserId) return response(500, { ok: false, code: 'prepared_target_missing' })

  // A lost response may leave Auth changed while Postgres still says PREPARED.
  // Move the same durable command into its explicit repair lane before rotating
  // another one-time credential, so the new receipt can be recorded safely.
  if (prepared?.replayed && prepared.state === 'prepared') {
    const repairReceipt = await sha256(`candidate-credential-reissue-prepared:${targetUserId}:${prepared.command_id}`)
    const { error: repairError } = await admin.rpc('arg2_mark_command_repair_required', {
      p_command_id: prepared.command_id,
      p_actor_user_id: actorId,
      p_repair_code: 'candidate_credential_reissue_required',
      p_receipt_hash: repairReceipt,
    })
    if (repairError) return response(500, { ok: false, code: 'repair_required' })
  }

  const { data: currentTarget, error: currentTargetError } = await admin.auth.admin.getUserById(targetUserId)
  if (currentTargetError || !currentTarget?.user) {
    const unknownReceipt = await sha256(`auth-reset-state-unknown:${targetUserId}:${prepared.command_id}`)
    await admin.rpc('arg2_mark_command_repair_required', {
      p_command_id: prepared.command_id,
      p_actor_user_id: actorId,
      p_repair_code: 'target_auth_state_unknown',
      p_receipt_hash: unknownReceipt,
    })
    return response(500, { ok: false, code: 'repair_required' })
  }

  const password = temporaryPassword()
  const { error: authError } = await admin.auth.admin.updateUserById(targetUserId, {
    password,
    user_metadata: {
      ...currentTarget.user.user_metadata,
      credential_state: 'reset_required',
      governance_command_id: prepared.command_id,
    },
  })
  const receipt = await sha256(`auth-password-rotation:${targetUserId}:${requestId}:${authError ? 'failed' : 'succeeded'}`)
  const { data: recorded, error: recordError } = await admin.rpc('arg2_record_external_credential_result', {
    p_command_id: prepared.command_id,
    p_target_user_id: targetUserId,
    p_external_receipt_hash: receipt,
    p_succeeded: !authError,
    p_repair_code: authError ? 'auth_password_rotation_failed' : null,
  })
  if (authError || recordError || !recorded?.ok) return response(500, { ok: false, code: 'repair_required' })

  return response(200, {
    ok: true,
    code: 'center_admin_password_change_required',
    command_id: prepared.command_id,
    temporary_password: password,
    password_display_once: true,
    membership_status: 'reset_required',
    sessions_invalidated: true,
  })
})
