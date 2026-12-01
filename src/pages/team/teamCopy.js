// Words and small helpers for the Team schedule screens (CMD-185). Dates are Gregorian 'YYYY-MM-DD' strings (Nepali dates are a follow-up for the whole app).
// Weekday numbers follow the database: 0 = Sunday ... 6 = Saturday.
export const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const parts = (d) => d.split('-').map(Number);
const utc = (d) => { const [y, m, day] = parts(d); return Date.UTC(y, m - 1, day); };
const iso = (ms) => new Date(ms).toISOString().slice(0, 10);
export const addDays = (d, n) => iso(utc(d) + n * 86400000);
export const weekdayOf = (d) => new Date(utc(d)).getUTCDay();
export const weekStart = (d) => addDays(d, -weekdayOf(d));
export const dayLabel = (d) => `${WEEKDAYS[weekdayOf(d)]} ${parts(d)[2]}`;
export const longDay = (d) => `${WEEKDAYS[weekdayOf(d)]} ${parts(d)[2]} ${MONTHS[parts(d)[1] - 1]} ${parts(d)[0]}`;
/** '22 – 28 Nov 2026', or '29 Nov – 5 Dec 2026' across a month, with the year on both ends across a year. */
export function weekLabel(start) {
  const end = addDays(start, 6); const [y1, m1, d1] = parts(start); const [y2, m2, d2] = parts(end);
  if (y1 !== y2) return `${d1} ${MONTHS[m1 - 1]} ${y1} – ${d2} ${MONTHS[m2 - 1]} ${y2}`;
  return m1 === m2 ? `${d1} – ${d2} ${MONTHS[m2 - 1]} ${y2}` : `${d1} ${MONTHS[m1 - 1]} – ${d2} ${MONTHS[m2 - 1]} ${y2}`;
}

/** '09:00:00' -> '9', '18:30:00' -> '6:30' (the board's "9–5" and "10–6:30": no am/pm in the grid). */
export const hourText = (t) => { const [h, m] = t.split(':').map(Number); return `${h % 12 === 0 ? 12 : h % 12}${m ? `:${String(m).padStart(2, '0')}` : ''}`; };
export const shortRange = (st, en) => (st && en ? `${hourText(st)}–${hourText(en)}` : '');
/** '09:00:00' -> '9:00 am' (dialogs and sentences). */
export const clock12 = (t) => { if (!t) return ''; const [h, m] = t.split(':').map(Number); return `${h % 12 === 0 ? 12 : h % 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}`; };
export const hhmm = (t) => (t ? t.slice(0, 5) : '');

const ROLE_ORDER = { practitioner: 0, admin: 1, manager: 2, staff: 3 };
export const roleLabel = (r) => {
  if (r.person_kind === 'dentist') return r.position ? r.position.charAt(0).toUpperCase() + r.position.slice(1) : 'Dentist';
  return { admin: 'Owner', manager: 'Manager', staff: 'Front desk', admin_viewer: 'Viewer', practitioner: 'Practitioner' }[r.role] || 'Team';
};
export const initials = (name) => (name || '?').replace(/^Dr\.?\s+/i, '').split(/\s+/).slice(0, 2).map((w) => w[0]?.toUpperCase() || '').join('');

/** team_week rows (one per person x branch x day) -> one row per person x branch with seven cells, practitioners first. */
export function groupWeek(rows) {
  const by = new Map();
  for (const r of rows || []) {
    const key = `${r.user_id || r.dentist_id}|${r.branch_id}`;
    if (!by.has(key)) by.set(key, { key, name: r.name, role: r.role, position: r.position, personKind: r.person_kind, userId: r.user_id, dentistId: r.dentist_id, branchId: r.branch_id, isMe: r.is_me, label: roleLabel(r), cells: [] });
    by.get(key).cells.push({ day: r.day, start: r.shift_start, end: r.shift_end, source: r.shift_source, kind: r.override_kind, reason: r.reason });
  }
  const group = (p) => (p.personKind === 'dentist' ? 0 : (ROLE_ORDER[p.role] ?? 4));
  return [...by.values()].sort((a, b) => group(a) - group(b) || a.name.localeCompare(b.name));
}

/** How one cell reads: text, a small second line, and a tone (pattern | changed | off | none). */
export function cellView(c) {
  if (!c.start) return c.kind === 'off' ? { text: 'Off', sub: 'changed', tone: 'off-changed' } : { text: c.source ? 'Off' : '—', sub: null, tone: 'off' };
  const sub = c.kind === 'extra' ? 'extra day' : c.kind === 'other_branch' ? 'other branch' : null;
  return { text: shortRange(c.start, c.end), sub, tone: c.source === 'override' ? 'changed' : 'pattern' };
}

/** The weekly pattern of one person from staff_shift_pattern rows: the version in force today (latest applies_from <= today), else the soonest future one. */
export function currentPattern(rows, today) {
  const live = (rows || []).filter((r) => !r.applies_to || r.applies_to >= today);
  if (!live.length) return { days: [], everyN: 1, appliesFrom: null };
  const past = live.filter((r) => r.applies_from <= today).map((r) => r.applies_from).sort();
  const af = past.length ? past[past.length - 1] : live.map((r) => r.applies_from).sort()[0];
  const mine = live.filter((r) => r.applies_from === af);
  return { days: mine.map((r) => ({ weekday: r.weekday, start: hhmm(r.start_time), end: hhmm(r.end_time), break_start: hhmm(r.break_start) || null, break_end: hhmm(r.break_end) || null })), everyN: mine[0].every_n_weeks, appliesFrom: af };
}

/** Plain-language form errors from the database codes. */
export const scheduleError = (e) => ({
  FORBIDDEN: 'Only a manager or the owner can change schedules.', PAST_DATE: 'That date has already passed.', BRANCH_NOT_FOUND: 'That branch is not yours to schedule.',
  PERSON_NOT_FOUND: 'That person was not found.', INVALID_INPUT: e?.message || 'Check the hours and try again.',
}[e?.code] || e?.message || 'Could not save. Try again.');
