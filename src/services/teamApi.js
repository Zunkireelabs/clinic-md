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

/** The People list (migration-037, CMD-195): one row per person with access, branch, active flag, login flag and today's state. Staff and practitioners get '42501'. */
export async function getTeamPeople(branchId) {
  try {
    const { data, error } = await supabase.rpc('team_people', { p_branch: !branchId || isOverallBranch(branchId) ? null : branchId });
    if (error) return { data: null, error: { code: error.code || 'TEAM_FAILED', message: error.message || 'The team list could not load.' } };
    return { data: data ?? [], error: null };
  } catch (e) {
    return { data: null, error: { code: 'TEAM_FAILED', message: e?.message || 'The team list could not load.' } };
  }
}

/** A person's live bookings from today on (the Deactivate sheet's list). Give a dentistId (a profile) or a userId (a login). */
export async function getPersonBookings({ dentistId, userId }) {
  try {
    const { data, error } = await supabase.rpc('team_person_bookings', { p_user: userId ?? null, p_dentist: dentistId ?? null });
    if (error) return { data: null, error: { code: error.code || 'TEAM_FAILED', message: error.message || 'The bookings could not load.' } };
    return { data: data ?? [], error: null };
  } catch (e) {
    return { data: null, error: { code: 'TEAM_FAILED', message: e?.message || 'The bookings could not load.' } };
  }
}

/**
 * Owner only (migration-022): a random temporary PIN for a colleague with a login. The PIN comes back ONCE in `pin`; nothing stores or logs it. Not through runAction:
 * its result shape would drop the PIN. Returns `{ pin, error }`.
 */
export async function resetPin(userId) {
  try {
    const { data, error } = await supabase.rpc('admin_reset_pin', { p_user: userId });
    if (error) return { pin: null, error: { code: error.code || 'PIN_FAILED', message: error.message || 'The PIN could not be reset.' } };
    if (!data?.ok) return { pin: null, error: { code: data?.error?.code || 'PIN_FAILED', message: data?.error?.message || 'The PIN could not be reset.' } };
    return { pin: data.temporary_pin ?? null, error: null };
  } catch (e) {
    return { pin: null, error: { code: 'PIN_FAILED', message: e?.message || 'The PIN could not be reset.' } };
  }
}
