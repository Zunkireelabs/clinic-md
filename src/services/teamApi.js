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

/**
 * Team > Attendance, Month (migration-038, CMD-196): one row per person per day of [from, to] (at most 62 days), with the same state team_day gives for that day.
 * The Day screen reads team_day through homeApi.getTeamDay (the one reader Home uses too).
 */
export async function getTeamMonth(branchId, from, to) {
  try {
    const { data, error } = await supabase.rpc('team_month', { p_branch: !branchId || isOverallBranch(branchId) ? null : branchId, p_from: from ?? null, p_to: to ?? null });
    if (error) return { data: null, error: { code: error.code || 'TEAM_FAILED', message: error.message || 'The month could not load.' } };
    return { data: data ?? [], error: null };
  } catch (e) {
    return { data: null, error: { code: 'TEAM_FAILED', message: e?.message || 'The month could not load.' } };
  }
}
