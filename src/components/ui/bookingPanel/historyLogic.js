import { to12h, formatDayLabel, formatWhen } from './panelFormat';

// The History tab's rows (CMD-216 commit 6): one line per booking_history() row (migration 041), newest first.
// `data` is the action's result.data, so wording can only use what the action stored (no "from" time on a move).

const title = (s) => String(s || '').replace(/[-_]/g, ' ').replace(/^\w/, (c) => c.toUpperCase());

// What happened, as a sentence ("Moved to Tue 1 Dec, 1:00 pm.").
export function describeHistoryEvent(row) {
  const d = row?.data || {};
  switch (row?.action) {
    case 'booking.check_in': return 'Checked in.';
    case 'booking.check_in_undo': return 'Undid the check in.';
    case 'booking.set_status': return `Status changed${d.from_status ? ` from ${title(d.from_status)}` : ''} to ${title(d.status)}.${d.reason ? ` Reason: ${d.reason}` : ''}`;
    case 'booking.reschedule': return `Moved to ${[formatDayLabel(d.date), to12h(String(d.start_time || '').slice(0, 5))].filter(Boolean).join(', ')}.`;
    case 'booking.flag_not_confirmed': return 'Flagged as not confirmed.';
    case 'undo': return 'Undid an earlier change.';
    default: return `${title(String(row?.action || 'change').replace(/^booking\./, ''))}.`;
  }
}

// Who did it: a person's name, an agent (shown as a chip), or "System".
export function historyActor(row) {
  if (row?.actor_agent) return { text: title(row.actor_agent), agent: true };
  return { text: row?.actor_name || (row?.actor_kind === 'person' ? 'Staff' : 'System'), agent: false };
}

export const historyWhen = (row) => formatWhen(row?.at);

// Check in is undone with its own action; everything else with the generic undo (by the logged action id).
export const undoActionFor = (row) => (row.action === 'booking.check_in' ? { name: 'booking.check_in_undo', inputs: { bookingId: row.bookingId } } : { name: 'undo', inputs: { actionId: row.id } });

// Only ONE Undo shows: the newest row the database still calls undoable (older ones are stale once a later change exists, and two links confuse the desk).
// admin_viewer is read-only; a practitioner may only undo a status change (the database also checks it is their own).
export function undoRowId(rows, role) {
  const first = (rows || []).find((r) => r.undoable);
  if (!first || role === 'admin_viewer') return null;
  if (role === 'practitioner' && first.action !== 'booking.set_status') return null;
  return first.id;
}
