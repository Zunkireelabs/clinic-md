import { supabase } from '../../../lib/supabase';
import { isOverallBranch } from '../../../services/api';

// Reads behind Team > Leave (migration-035, CMD-191). Each returns `{ data, error }` and never throws; error = { code, message } ('42501' = not available for this role or branch).
// Writes go through runAction ('leave.request' | 'leave.add' | 'leave.approve' | 'leave.decline' | 'leave.cancel').
const branchArg = (b) => (!b || isOverallBranch(b) ? null : b);
async function rpc(fn, args, failed) {
  try {
    const { data, error } = await supabase.rpc(fn, args);
    if (error) return { data: null, error: { code: error.code || 'LEAVE_FAILED', message: error.message || failed } };
    return { data: data ?? [], error: null };
  } catch (e) {
    return { data: null, error: { code: 'LEAVE_FAILED', message: e?.message || failed } };
  }
}
export const listLeave = ({ branchId, mine = false } = {}) => rpc('leave_list', { p_branch: branchArg(branchId), p_mine: mine }, 'Leave could not load.');
export const leaveBalances = ({ branchId, date } = {}) => rpc('leave_balances', { p_branch: branchArg(branchId), p_date: date ?? null }, 'Balances could not load.');
export const leaveBookings = (leaveId) => rpc('leave_bookings', { p_leave: leaveId }, 'The bookings could not load.');
export async function leaveBookedCount({ from, to, dentistId = null }) {
  const r = await rpc('leave_booked_count', { p_from: from, p_to: to, p_dentist: dentistId }, 'Could not count bookings.');
  return r.error ? 0 : Number(r.data) || 0;
}
