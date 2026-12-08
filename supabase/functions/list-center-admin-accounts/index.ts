import { authorizeOwnerControlActor } from '../_shared/owner-control-session.ts'
import { createClient } from '@supabase/supabase-js'
import { reviewCenterManagement } from '../_shared/internal-centers-review.ts'

type JsonRecord = Record<string, unknown>
const headers = {
  'Access-Control-Allow-Origin': Deno.env.get('CORS_ALLOWED_ORIGIN') || '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Content-Type': 'application/json',
  'Cache-Control': 'no-store',
}
const response = (status: number, body: JsonRecord) => new Response(JSON.stringify(body), { status, headers })
const tokenOf = (req: Request) => req.headers.get('Authorization')?.match(/^Bearer\s+(.+)$/i)?.[1] || ''

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers })
  if (req.method !== 'POST') return response(405, { ok: false, code: 'method_not_allowed' })
  const url = Deno.env.get('SUPABASE_URL')
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!url || !key) return response(500, { ok: false, code: 'server_misconfigured' })

  let body: JsonRecord
  try { body = await req.json() } catch { return response(400, { ok: false, code: 'invalid_request' }) }
  const centerIds = Array.isArray(body.center_ids)
    ? [...new Set(body.center_ids.map((value) => String(value || '').trim()).filter(Boolean))].sort()
    : []
  if (!centerIds.length || centerIds.length > 100) return response(400, { ok: false, code: 'invalid_center_list' })

  const admin = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { apikey: key, Authorization: `Bearer ${key}` } },
  })
  const { data: actorData, error: actorError } = await admin.auth.getUser(tokenOf(req))
  if (actorError || !actorData?.user?.id) return response(401, { ok: false, code: 'unauthorized' })
  if (!await authorizeOwnerControlActor(admin, tokenOf(req), actorData.user.id, true)) return response(403, { ok: false, code: 'owner_control_session_required' })

  const { data, error } = await admin.rpc('arg2_list_center_account_lifecycle', {
    p_center_ids: centerIds,
    p_actor_user_id: actorData.user.id,
  })
  if (error) {
    const unavailable = error.code === 'PGRST202' || error.code === '42883'
    if (!unavailable) {
      return response(403, { ok: false, code: 'account_governance_read_denied' })
    }

    // Frontend-first rollout: a missing ARG-2 RPC is UNAVAILABLE, not FAILED.
    // Re-authorize every requested center from membership authority before
    // returning even this minimal capability state; guessed centers fail closed.
    const { data: ownerRows, error: ownerError } = await admin
      .from('center_members')
      .select('center_id')
      .in('center_id', centerIds)
      .eq('user_id', actorData.user.id)
      .eq('role', 'owner')
      .eq('status', 'active')
    const ownedCenterIds = new Set((ownerRows || []).map((row) => String(row.center_id || '')))
    if (ownerError) {
      return response(503, { ok: false, code: 'account_governance_read_failed' })
    }
    if (centerIds.some((centerId) => !ownedCenterIds.has(centerId))) {
      return response(403, { ok: false, code: 'account_governance_read_denied' })
    }
    return response(200, {
      ok: true,
      code: 'center_admin_accounts_loaded',
      centers: centerIds.map((centerId) => ({
        center_id: centerId,
        capability: 'unavailable',
        governance_version: null,
        owner_membership_id: null,
        owner_membership_version: null,
        owner_handoff: null,
        admin: { exists: false, state: 'none' },
      })),
    })
  }

  const centers = await Promise.all((Array.isArray(data?.centers) ? data.centers : []).map(async (row: JsonRecord) => {
    // The preceding lifecycle RPC authorizes the actor for EVERY requested center.
    // New optional reads never infer authority from client metadata or grant access.
    if (body.include_management_review === true && row.capability === 'ready') {
      try {
        const centerId = String(row.center_id || '')
        if (!centerIds.includes(centerId)) throw new Error('management_scope_mismatch')
        const [g,m,c,e] = await Promise.all([
          admin.from('center_access_governance').select('center_id,canonical_admin_membership_id,governance_version').eq('center_id',centerId).single(),
          admin.from('center_members').select('id,center_id,status').eq('center_id',centerId).eq('role','center_admin'),
          admin.from('account_governance_commands').select('center_id,action,state,target_membership_id,predecessor_membership_id,expected_governance_version').eq('center_id',centerId).in('state',['prepared','repair_required']),
          admin.from('account_governance_events').select('center_id,event_type,created_at').eq('center_id',centerId).order('created_at',{ascending:false}).order('event_sequence',{ascending:false}).limit(20),
        ])
        if (g.error || m.error || c.error || e.error || Number(g.data?.governance_version) !== Number(row.governance_version)) throw new Error('management_read_unavailable')
        row = {...row,management_review:reviewCenterManagement(centerId,g.data,m.data || [],c.data || [],e.data || [])}
      } catch {
        row = {...row,management_review:{status:'unavailable',reasons:[],history:[]}}
      }
    }
    const account = row.admin && typeof row.admin === 'object' ? row.admin as JsonRecord : { exists: false, state: 'none' }
    const userId = typeof account.user_id === 'string' ? account.user_id : ''
    if (!userId) return row
    const { data: userData } = await admin.auth.admin.getUserById(userId)
    return {
      ...row,
      admin: {
        ...account,
        email: userData?.user?.email || '',
      },
    }
  }))

  return response(200, { ok: true, code: 'center_admin_accounts_loaded', centers })
})
