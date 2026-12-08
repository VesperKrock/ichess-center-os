// Call only AFTER Auth.getUser has verified the bearer token. Decoding alone
// is not authentication; the service RPC checks the signed session's DB row.
export async function authorizeOwnerControlActor(admin: any, token: string, actorId: string, ownerRequired = true): Promise<boolean> {
  try {
    const claims = JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')))
    if (claims.sub !== actorId || typeof claims.session_id !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(claims.session_id)) return false
    const {data, error} = await admin.rpc('owner_control_authorize_actor', {
      p_actor_user_id: actorId, p_session_id: claims.session_id, p_owner_required: ownerRequired,
    })
    return !error && data === true
  } catch { return false }
}
