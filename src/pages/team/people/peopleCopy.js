// Team > People (CMD-195): the words and small rules for the list, built from team_people rows (migration 037). No screen code here, so it is tested on its own.
import { clock12, initials } from '../teamCopy';

export { initials };

// Access levels as the boards name them. A row with no login has no access level.
const ACCESS = { admin: 'Owner', manager: 'Manager', staff: 'Front desk', practitioner: 'Practitioner', admin_viewer: 'Read-only' };
export const ACCESS_OPTIONS = [{ value: 'all', label: 'Access: all' }, ...Object.entries(ACCESS).map(([value, label]) => ({ value, label })), { value: 'none', label: 'No login' }];
export const accessLabel = (r) => (r.access ? ACCESS[r.access] || r.access : 'No login');

/** The route segment for one person: a profile is addressed by its dentist id (its login goes with it), a login with no profile by its user id. */
export const personKey = (r) => (r.dentist_id ? `d-${r.dentist_id}` : `u-${r.user_id}`);
export const parsePersonKey = (key) => {
  const m = /^([du])-([0-9a-f-]{36})$/i.exec(key || '');
  return m ? (m[1] === 'd' ? { dentistId: m[2], userId: null } : { dentistId: null, userId: m[2] }) : null;
};

const sentence = (s) => (s ? s.charAt(0).toUpperCase() + s.slice(1) : s);
/** The line under a name: the profile's title (or the access level for a login), then "takes bookings". */
export const subLine = (r) => {
  const base = r.title ? sentence(r.title) : r.person_kind === 'login' ? accessLabel(r) : r.takes_bookings ? 'Dentist' : 'Support';
  return r.person_kind === 'profile' && r.takes_bookings ? `${base} · takes bookings` : base;
};

/** The "Today" cell: { text, tone } (tone is a Badge variant, or null for plain text). */
export function todayChip(r) {
  if (!r.is_active) return { text: '—', tone: null };
  const hours = r.shift_start && r.shift_end ? `${clock12(r.shift_start)} – ${clock12(r.shift_end)}` : '';
  switch (r.state) {
    case 'on_time': case 'checked_in': return { text: hours ? `Working ${hours}` : 'Working', tone: 'green' };
    case 'late': return { text: `Late · ${r.late_minutes} min`, tone: 'yellow' };
    case 'not_checked_in': return { text: `Not in yet · due ${clock12(r.shift_start)}`, tone: 'yellow' };
    case 'not_due_yet': return { text: `From ${clock12(r.shift_start)}`, tone: null };
    case 'on_leave': return { text: r.leave_kind && r.leave_kind !== 'other' ? `On leave · ${r.leave_kind}` : 'On leave', tone: 'yellow' };
    case 'day_off': return { text: 'Day off', tone: null };
    case 'absent': return { text: 'Absent', tone: 'red' };
    default: return { text: '—', tone: null };
  }
}

/** The "Login" cell. Invites are a later ticket: a person either has a login or has none. */
const KNOWN = ['BRANCH_NOT_FOUND', 'FORBIDDEN', 'HAS_BOOKINGS', 'INVALID_INPUT', 'NO_CHANGE', 'PERSON_NOT_FOUND', 'SELF'];
/** Known refusal codes carry a plain message from the server; anything else (timeouts, raw Postgres text) gets the fallback line. */
export const actionError = (e, fallback = 'Couldn\'t save. Try again.') => (KNOWN.includes(e?.code) && e.message ? e.message : fallback);

export const loginChip = (r) => (!r.is_active ? { text: 'Deactivated', tone: 'neutral' } : r.has_login ? { text: 'Active', tone: null } : { text: 'No login', tone: 'neutral' });

const WORKING = ['on_time', 'late', 'checked_in'];
const DUE = [...WORKING, 'not_checked_in', 'not_due_yet', 'absent'];
const list = (names) => names.join(', ');
/** The three tiles above the table (active people only): working now of those due today, late, on leave. */
export function tiles(rows) {
  const on = rows.filter((r) => r.is_active);
  const late = on.filter((r) => r.state === 'late');
  const leave = on.filter((r) => r.state === 'on_leave');
  return {
    working: on.filter((r) => WORKING.includes(r.state)).length,
    due: on.filter((r) => DUE.includes(r.state)).length,
    late: { n: late.length, names: list(late.map((r) => r.name)) },
    leave: { n: leave.length, names: list(leave.map((r) => r.name)) },
    // shortcut: "free after 2 pm" = takes bookings, is on today's shift (not on leave, not absent) and the shift ends after 14:00 (no booking data in team_people); upgrade if the lead wants real open slots.
    free: (() => { const f = on.filter((r) => r.takes_bookings && DUE.includes(r.state) && r.state !== 'absent' && r.shift_end && r.shift_end > '14:00:00'); return { n: f.length, names: list(f.map((r) => r.name)) }; })(),
  };
}

export const TODAY_OPTIONS = [{ value: 'all', label: 'Today: all' }, { value: 'working', label: 'Working' }, { value: 'late', label: 'Late' }, { value: 'leave', label: 'On leave' }, { value: 'off', label: 'Day off' }];
const todayGroup = (r) => (r.state === 'late' ? 'late' : WORKING.includes(r.state) ? 'working' : r.state === 'on_leave' ? 'leave' : r.state === 'day_off' ? 'off' : null);
const digits = (s) => String(s || '').replace(/\D/g, '');

/** Search (name, phone, email), access, today and "show deactivated". Late people count as Working too (they are in). */
export function filterPeople(rows, { q = '', access = 'all', today = 'all', showInactive = false } = {}) {
  const needle = q.trim().toLowerCase(); const nd = digits(q);
  return rows.filter((r) => {
    if (!showInactive && !r.is_active) return false;
    if (needle && !(r.name || '').toLowerCase().includes(needle) && !(r.email || '').toLowerCase().includes(needle) && !(nd.length >= 3 && digits(r.phone).includes(nd))) return false;
    if (access === 'none' ? r.access : access !== 'all' && r.access !== access) return false;
    if (today !== 'all') {
      const g = todayGroup(r);
      if (today === 'working' ? !(g === 'working' || g === 'late') : g !== today) return false;
    }
    return true;
  });
}

const cell = (v) => { const s = String(v ?? ''); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s; };
/** CSV of the rows on screen. A leading = + - @ is prefixed with a quote so a spreadsheet never runs a name as a formula. */
export function toCsv(rows) {
  const safe = (v) => { const s = String(v ?? ''); return /^[=+\-@]/.test(s) ? `'${s}` : s; };
  const head = ['Name', 'Title', 'Access', 'Branch', 'Phone', 'Email', 'Login', 'Active'];
  const body = rows.map((r) => [r.name, r.title, accessLabel(r), r.branch_name, r.phone, r.email, r.has_login ? 'Yes' : 'No', r.is_active ? 'Yes' : 'No'].map(safe).map(cell).join(','));
  return [head.join(','), ...body].join('\n');
}
