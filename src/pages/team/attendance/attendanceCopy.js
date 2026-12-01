// Team > Attendance (CMD-196): the words and small rules of the Day and Month screens, built from team_day / team_month rows (migration 028 / 038). Dates are ISO strings.
// Gregorian only: the Nepali date on the boards waits for a converter (CMD-193).
import { addDays, clock12, longDay } from '../teamCopy';
import { kindLabel } from '../leave/leaveCopy';

export const todayKathmandu = () => new Date(Date.now() + (5 * 60 + 45) * 60000).toISOString().slice(0, 10);
/** The database lets a manager or the owner change today and the past 7 days only (OUT_OF_WINDOW otherwise). */
export const inWindow = (date, today) => date <= today && date >= addDays(today, -7);

/** '8:52 am' on the Kathmandu clock, from a timestamp. */
export const clockOf = (iso) => (iso ? new Intl.DateTimeFormat('en-US', { timeZone: 'Asia/Kathmandu', hour: 'numeric', minute: '2-digit', hour12: true }).format(new Date(iso)).replace(/\s/g, ' ').toLowerCase() : '');
/** 'HH:MM' on the Kathmandu clock, for the time input. */
export const hhmmOf = (iso) => new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Kathmandu', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date(iso));

/** "Today, Tue 24 Nov" for today, "Mon 23 Nov 2026" for any other day. */
export const dayTitle = (date, today) => (date === today ? `Today, ${longDay(date).replace(/ \d{4}$/, '')}` : longDay(date));

const SOURCE = { desk_pin: 'desk PIN', phone: 'phone' };
/** "8:52 am · desk PIN", "9:01 am · marked by Suresh", "—" (nobody checked in). An old row with no source is just the time. */
export function checkedInText(r) {
  if (!r.checked_in_at) return '—';
  const how = r.source === 'manager' ? `marked by ${r.marked_by_name || 'a manager'}` : SOURCE[r.source];
  return how ? `${clockOf(r.checked_in_at)} · ${how}` : clockOf(r.checked_in_at);
}
export const checkedOutText = (r) => (r.checked_out_at ? clockOf(r.checked_out_at) : '—');
export const shiftText = (r) => (r.shift_start && r.shift_end ? `${clock12(r.shift_start)} – ${clock12(r.shift_end)}` : '—');

const PART = { morning: ' (morning)', afternoon: ' (afternoon)' };
export const leaveText = (r) => `${r.leave_kind ? kindLabel(r.leave_kind) : 'Leave'}${PART[r.leave_part] || ''}`;

/** The Status chip: { variant, label } from team_day's state. */
export function statusChip(r) {
  switch (r.state) {
    case 'on_time': case 'checked_in': return { variant: 'green', label: 'In' };
    case 'late': return { variant: 'yellow', label: lateLabel(r.late_minutes) };
    case 'on_leave': return { variant: 'neutral', label: leaveText(r) };
    case 'day_off': return { variant: 'neutral', label: 'Day off' };
    case 'absent': return { variant: 'red', label: 'Absent' };
    case 'not_checked_in': return { variant: 'red', label: 'Not checked in' };
    case 'not_due_yet': return { variant: 'neutral', label: r.shift_start ? `Due ${clock12(r.shift_start)}` : 'Not due yet' };
    default: return { variant: 'neutral', label: '—' };
  }
}

/** Who can be marked present on a row: nobody who is in already or on leave. A manager can still add a note to every row. */
/** '45 min' up to 59, then '4 h 56 min' (whole hours: '2 h'). */
export const lateSpan = (m) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${m % 60} min` : ''}`);
export const lateLabel = (m) => `Late ${lateSpan(m)}`;

export const canMarkPresent = (r) => !['on_time', 'late', 'checked_in', 'on_leave'].includes(r.state);

const esc = (v) => { const s = String(v ?? ''); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s; };
/** The loaded Day rows as CSV text (Export). */
export function dayCsv(rows, branchName = (id) => id) {
  const head = ['Person', 'Branch', 'Shift', 'Checked in', 'Checked out', 'Status', 'Note'];
  const lines = (rows || []).map((r) => [r.name, branchName(r.branch_id), shiftText(r), checkedInText(r), checkedOutText(r), statusChip(r).label, r.note || ''].map(esc).join(','));
  return [head.join(','), ...lines].join('\n');
}

/** The error text for a refused attendance action: the database's own sentence, else a plain default. */
export const attErr = (e, fallback = 'Could not save. Nothing was changed.') => ({
  OUT_OF_WINDOW: 'Attendance can be changed for today and the past 7 days only.',
  ALREADY_CHECKED_IN: 'This person has already checked in that day.',
  ON_LEAVE: 'This person is on leave that day. Cancel the leave first.',
  FORBIDDEN: 'Only a manager or the owner can change attendance.',
}[e?.code] || e?.message || fallback);

// ── Month grid: one letter per person per day. P present, a dot on P when late, L leave, S sick leave, A absent, · day off, blank = nothing yet / no shift. ──
export const monthDays = (from, to) => { const out = []; for (let d = from; d <= to; d = addDays(d, 1)) out.push(d); return out; };
/** { text, late, tone } for one team_month cell, or null for nothing to show (a day still to come, or no information). `today` = Kathmandu today. */
export function monthCell(c, today) {
  if (!c) return null;
  switch (c.state) {
    case 'on_time': case 'checked_in': return { text: 'P', late: false, tone: 'present' };
    case 'late': return { text: 'P', late: true, tone: 'late' };
    case 'on_leave': return c.leave_kind === 'sick' ? { text: 'S', late: false, tone: 'sick' } : { text: 'L', late: false, tone: 'leave' };
    case 'absent': return { text: 'A', late: false, tone: 'absent' };
    case 'not_checked_in': return c.day < today ? { text: 'A', late: false, tone: 'absent' } : null;
    case 'day_off': return { text: '·', late: false, tone: 'off' };
    default: return null;
  }
}
/** Working days so far: the days up to and including today on which at least one person had a shift (the legend's "9 working days"). */
export const workingDaysSoFar = (rows, today) => new Set((rows || []).filter((r) => r.has_shift && r.day <= today).map((r) => r.day)).size;
export const monthTitle = (from) => { const [y, m] = from.split('-').map(Number); return `${['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][m - 1]} ${y}`; };
export const monthRange = (anyDay) => { const [y, m] = anyDay.split('-').map(Number); const from = `${y}-${String(m).padStart(2, '0')}-01`; const last = new Date(Date.UTC(y, m, 0)).getUTCDate(); return { from, to: `${y}-${String(m).padStart(2, '0')}-${String(last).padStart(2, '0')}` }; };
export const shiftMonth = (from, n) => { const [y, m] = from.split('-').map(Number); const d = new Date(Date.UTC(y, m - 1 + n, 1)); return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}-01`; };
