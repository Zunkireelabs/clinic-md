import { supabase } from '../lib/supabase';
import { isOverallBranch } from './api';

/**
 * Client for the Home reads (migration-025, CMD-150). One function per Home section, so a failing section shows its own error and the rest still render.
 * Every call returns `{ data, error }` and never throws: `error` is `{ code, message }` or null. `branchId` comes from BranchContext; the "All branches" sentinel
 * (OVERALL_BRANCH_ID) and an empty value both mean NULL = every branch the person may see. A branch outside their scope comes back as code '42501'.
 * Home calls homeMarkSeen() when it opens, AFTER loading Done by agents, and passes the value it returned (the previous view) as `since` to getHomeDoneByAgents.
 */
const branchArg = (branchId) => (!branchId || isOverallBranch(branchId) ? null : branchId);

async function call(fn, args) {
  try {
    const { data, error } = await supabase.rpc(fn, args);
    if (error) return { data: null, error: { code: error.code || 'HOME_FAILED', message: error.message || 'Home could not load this section.' } };
    return { data: data ?? null, error: null };
  } catch (e) {
    return { data: null, error: { code: 'HOME_FAILED', message: e?.message || 'Home could not load this section.' } };
  }
}

export const getHomeCounts = (branchId) => call('home_counts', { p_branch: branchArg(branchId) });
export const getHomeNumber = (branchId) => call('home_number', { p_branch: branchArg(branchId) });
export const getHomeNeedsYou = (branchId) => call('home_needs_you', { p_branch: branchArg(branchId) });
export const getHomeToday = (branchId) => call('home_today', { p_branch: branchArg(branchId) });
export const getHomeDoneByAgents = (branchId, since) => call('home_done_by_agents', { p_branch: branchArg(branchId), p_since: since ?? null });
export const getHomeAgentsStatus = (branchId) => call('home_agents_status', { p_branch: branchArg(branchId) });
// who is due when, who is on leave, who checked in (migration-028, CMD-180): one row per person and branch; managers and the owner get everyone, others only themselves
export const getTeamDay = (branchId, date) => call('team_day', { p_branch: branchArg(branchId), p_date: date ?? null });
// Setup checklist (migration-029, CMD-162): the owner's steps with their real state. Takes no branch: setup is clinic-level.
export const getHomeSetup = () => call('home_setup', {});
// the one write: returns the previous view time (null the first time). Not an action: UI state only.
export const homeMarkSeen = () => call('home_mark_seen', {});
