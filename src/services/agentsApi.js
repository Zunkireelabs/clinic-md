import { supabase } from '../lib/supabase';
import { isOverallBranch } from './api';

/**
 * Client for the Agents -> Activity read (migration-032, CMD-172). Returns `{ data, error }` and never throws; `error` is `{ code, message }` or null
 * ('42501' = not available for this role or branch). `branchId` null / the All-branches sentinel = every branch the person may see.
 * `before` = { at, id } of the last row shown, to get the next page (keyset); data.has_more says whether there is one.
 */
export async function getAgentActivity({ branchId, filter = 'all', agent = null, search = '', before = null, limit = 50 } = {}) {
  try {
    const { data, error } = await supabase.rpc('agent_activity', {
      p_branch: !branchId || isOverallBranch(branchId) ? null : branchId, p_filter: filter, p_agent: agent || null, p_search: search || null,
      p_before_at: before?.at ?? null, p_before_id: before?.id ?? null, p_limit: limit,
    });
    if (error) return { data: null, error: { code: error.code || 'ACTIVITY_FAILED', message: error.message || 'Activity could not load.' } };
    return { data: data ?? null, error: null };
  } catch (e) {
    return { data: null, error: { code: 'ACTIVITY_FAILED', message: e?.message || 'Activity could not load.' } };
  }
}
