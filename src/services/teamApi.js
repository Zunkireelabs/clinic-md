import { supabase } from '../lib/supabase';
import { isOverallBranch } from './api';

/**
 * Reads for the Team screens (migration-034, CMD-185). Returns `{ data, error }` and never throws; `error` is `{ code, message }` ('42501' = outside your scope).
 * Writes go through runAction ('team.*' in actions.js), never from here.
 */
export async function getTeamWeek(branchId, from) {
  try {
    const { data, error } = await supabase.rpc('team_week', { p_branch: !branchId || isOverallBranch(branchId) ? null : branchId, p_from: from ?? null });
    if (error) return { data: null, error: { code: error.code || 'TEAM_FAILED', message: error.message || 'The schedule could not load.' } };
    return { data: data ?? [], error: null };
  } catch (e) {
    return { data: null, error: { code: 'TEAM_FAILED', message: e?.message || 'The schedule could not load.' } };
  }
}
