import { to12hShort } from '../../services/bookingTransformers';
// Home copy that is built from data (CMD-76). Wording comes from the boards; nothing here is a number or a name of its own.
import { lateSpan } from '../team/attendance/attendanceCopy';
export const homeRole = (role) => ({ staff: 'front_desk', manager: 'manager', practitioner: 'practitioner', admin: 'owner', admin_viewer: 'owner' }[role] || 'front_desk');

const kathmanduHour = (now) => Number(new Intl.DateTimeFormat('en-GB', { hour: '2-digit', hourCycle: 'h23', timeZone: 'Asia/Kathmandu' }).format(now));

export const greetingWord = (now = new Date()) => { const h = kathmanduHour(now); return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; };

// "Dr. Sharma" for a practitioner or owner whose name starts with Dr; otherwise the first name (boards: "Anita", "Suresh", "Dr. Sharma").
export const greetingName = (fullName = '', role) => {
  const parts = fullName.trim().split(/\s+/).filter(Boolean);
  if (!parts.length) return '';
  if (parts[0].replace('.', '').toLowerCase() === 'dr' && parts.length > 1) return `Dr. ${parts[parts.length - 1]}`;
  return role === 'practitioner' && parts.length > 1 ? `Dr. ${parts[parts.length - 1]}` : parts[0];
};

export const dateLabel = (now = new Date()) => new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'Asia/Kathmandu' }).format(now);

const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;

// The line under the greeting. Parts that failed to load (null) are left out, never shown as 0 (boards: Error).
export function countLine({ role, now, counts, needsCount, branchName }) {
  const parts = [dateLabel(now)];
  if (role === 'manager' && branchName) parts.push(branchName);
  if (role === 'owner' && counts?.branches != null) parts.push(plural(counts.branches, 'branch', 'branches'));
  if (counts) {
    if (role === 'practitioner') parts.push(plural(counts.my_patients_today ?? counts.patients_today, 'patient', 'patients') + ' today');
    else if (role === 'front_desk') parts.push(plural(counts.patients_today, 'patient', 'patients') + ' today');
    else parts.push(plural(counts.bookings_today, 'booking', 'bookings') + ' today');
  }
  if (role === 'practitioner') {
    if (counts?.notes_to_sign != null) parts.push(plural(counts.notes_to_sign, 'note', 'notes') + ' to sign');
  } else if (needsCount != null) {
    parts.push(needsCount === 0 ? 'nothing needs you' : `${plural(needsCount, 'thing needs', 'things need')} you`);
  }
  return parts.join(' · ');
}

// Header number: null/undefined value = hide it (never 0% for "no data").
export function numberLabel(role, number, branches = false) {
  if (!number || number.value == null) return null;
  const title = role === 'practitioner' ? 'Notes signed the same day'
    : role === 'owner' ? `Handled by agents${branches ? ', all branches' : ''}` : 'Handled by agents this week';
  const delta = number.previous == null ? null : number.value >= number.previous ? `Up from ${number.previous}%` : `Down from ${number.previous}%`;
  return { title, value: `${number.value}%`, delta };
}

// Done by agents: one sentence per action_log row, from the row's own fields only (no aggregation, no invented numbers).
// Unknown actions fall back to "<action label>" so nothing is hidden. Wording follows the boards where a board row matches a real action.
const agentName = (r) => (r.actor_agent ? agentLabel(r.actor_agent) : (r.actor_kind === 'rule' ? 'Rule' : 'Agent'));
const dayText = (ymd) => { try { return new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }).format(new Date(`${ymd}T00:00:00Z`)); } catch { return ymd; } };
const label = (action) => { const s = String(action || '').replace(/[._]/g, ' '); return s.charAt(0).toUpperCase() + s.slice(1); };
const SENTENCES = {
  'booking.set_status': (r) => (r.inputs?.status ? `Marked a booking ${String(r.inputs.status).toLowerCase()}` : 'Changed a booking status'),
  'booking.reschedule': (r) => (r.inputs?.date ? `Moved a booking to ${dayText(r.inputs.date)}${r.inputs.startTime ? ` ${r.inputs.startTime}` : ''}` : 'Moved a booking'),
  'booking.flag_not_confirmed': () => 'Flagged a booking as not confirmed',
  'conversation.handoff': () => 'Handed a conversation to a person',
  'conversation.hand_back': () => 'Took a conversation back from a person',
  'message.send': () => 'Sent a message',
  'message.receive': () => 'Received a message',
};
export function activitySentence(row) {
  const f = SENTENCES[row.action];
  return { what: f ? f(row) : label(row.action), who: agentName(row) };
}
export const ACTIVITY_ACTIONS = Object.keys(SENTENCES);

// Grouped rows (CMD-166): plain (action, actor_agent), newest first, no time window. Counts only: no action that agents or rules write
// to action_log carries an amount or a total in inputs/result (checked in supabase/migration-012…025), so there is nothing to sum.
export const HOME_DONE_CAP = 50; // keep in step with the LIMIT in home_done_by_agents (025 §7)
const PLURALS = {
  'booking.set_status': (n, rows) => { const st = new Set(rows.map((r) => r.inputs?.status)); return st.size === 1 && rows[0].inputs?.status ? `Marked ${n} bookings ${String(rows[0].inputs.status).toLowerCase()}` : `Changed the status of ${n} bookings`; },
  'booking.reschedule': (n) => `Moved ${n} bookings`,
  'booking.flag_not_confirmed': (n) => `Flagged ${n} bookings as not confirmed`,
  'conversation.handoff': (n) => `Handed ${n} conversations to a person`,
  'conversation.hand_back': (n) => `Took ${n} conversations back from a person`,
  'message.send': (n) => `Sent ${n} messages`,
  'message.receive': (n) => `Received ${n} messages`,
};
export function groupActivity(rows = []) {
  const groups = new Map();
  rows.forEach((r) => { const k = `${r.action}|${r.actor_agent || r.actor_kind}`; const g = groups.get(k); if (g) g.rows.push(r); else groups.set(k, { key: k, row: r, rows: [r] }); });
  // shortcut: when the read hit its 50-row cap every count is a floor ("12+"); a count-per-group read would fix it, only if the cap is hit often in real use.
  const capped = rows.length >= HOME_DONE_CAP;
  return [...groups.values()].map((g) => ({ ...g, count: g.rows.length, capped }));
}
// one button cannot safely undo several actions: only a group of exactly one row may offer Undo, and only when the data says so.
export const groupUndoable = (g) => g.count === 1 && !!g.row.undo_available;
export function groupSentence(g) {
  if (g.count === 1) return activitySentence(g.row);
  const n = `${g.count}${g.capped ? '+' : ''}`;
  const f = PLURALS[g.row.action];
  return { what: f ? f(n, g.rows) : `${label(g.row.action)} ×${n}`, who: agentName(g.row) };
}

// "Since 6:00 pm yesterday" while the window is the default one, "Since you last looked" when a stored last view moved it (brief §6).
export function sinceLabel(since, now = new Date()) {
  if (!since) return null;
  const fmt = (d, o) => new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Kathmandu', ...o });
  const d = new Date(since);
  const hm = fmt(d, { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(d);
  const day = (x) => fmt(x, { year: 'numeric', month: '2-digit', day: '2-digit' }).format(x);
  const yesterday = new Date(now.getTime() - 24 * 3600 * 1000);
  return hm === '18:00' && day(d) === day(yesterday) ? 'Since 6:00 pm yesterday' : 'Since you last looked';
}
// The board's short clock: "9:00", "12:15" (no am/pm).
export const shortClock = (t) => { if (!t) return ''; const [h, m] = t.split(':').map(Number); return `${h % 12 === 0 ? 12 : h % 12}:${String(m).padStart(2, '0')}`; };

// "Follow-up agent", "Front desk agent" (agent ids are snake_case in the data).
export const agentLabel = (id) => { if (!id) return 'Agent'; const w = String(id).replace(/^follow_up$/, 'follow-up').replace(/_/g, ' '); return `${w.charAt(0).toUpperCase()}${w.slice(1)} agent`; };
// "Tomorrow", else "Monday 30 November" for a YYYY-MM-DD date (Kathmandu).
export function dayWord(ymd, now = new Date()) {
  const tom = new Date(now.getTime() + 24 * 3600 * 1000);
  const f = (d) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kathmandu' }).format(d);
  if (ymd === f(now)) return 'today';
  if (ymd === f(tom)) return 'tomorrow';
  return `on ${new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }).format(new Date(`${ymd}T00:00:00Z`))}`;
}
// "8:14 am" for today, "Yesterday 9:40 pm" for yesterday, else "27 Nov 9:40 pm".
export function stamp(iso, now = new Date()) {
  const d = new Date(iso); const k = (x, o) => new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Kathmandu', ...o }).format(x);
  const time = k(d, { hour: 'numeric', minute: '2-digit', hour12: true });
  const day = (x) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kathmandu' }).format(x);
  if (day(d) === day(now)) return time;
  if (day(d) === day(new Date(now.getTime() - 24 * 3600 * 1000))) return `Yesterday ${time}`;
  return `${k(d, { day: 'numeric', month: 'short' })} ${time}`;
}

// Hand-off reasons as readable labels (the value in the data is the raw enum).
const REASONS = { urgent: 'Urgent', clinical: 'Clinical question', discount: 'Discount request', complaint: 'Complaint', asks_to_change: 'Change request', unclear: 'Unclear request', other: 'Other' };
export const reasonLabel = (r) => REASONS[r] || null;
export const REJECT_REASONS = ['Wrong patient', 'Wrong timing', 'Wrong wording', 'Should not send'];

const CHANNELS = { sms: 'SMS', whatsapp: 'WhatsApp', viber: 'Viber', messenger: 'Messenger', email: 'Email' };
export const channelLabel = (c) => CHANNELS[String(c).toLowerCase()] || c;

// ── Team attendance on the manager's Home (CMD-163), from team_day rows (migration-028). Copy is from the HomeManagerNormal board. ──
const hmKathmandu = (iso) => new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Kathmandu', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date(iso));
// The badge in the staff list: practitioners "On time", other staff "Checked in 8:25", "Running N min late", "Not checked in", "On leave". No schedule row, a day off or a shift not due yet = no badge.
export function attendanceBadge(t) {
  if (!t) return null;
  const at = t.checked_in_at ? shortClock(hmKathmandu(t.checked_in_at)) : null;
  switch (t.state) {
    case 'on_time': return t.person_kind === 'dentist' || !at ? { variant: 'green', label: 'On time' } : { variant: 'neutral', label: `Checked in ${at}` };
    case 'late': return { variant: 'yellow', label: `Running ${lateSpan(t.late_minutes)} late` };
    case 'not_checked_in': return { variant: 'red', label: 'Not checked in' };
    case 'checked_in': return { variant: 'neutral', label: at ? `Checked in ${at}` : 'Checked in' };
    case 'on_leave': return { variant: 'neutral', label: 'On leave' };
    case 'absent': return { variant: 'red', label: 'Absent' };
    default: return null;
  }
}
// "due 8:30" for the people-without-a-booking-column subtitle (board: "Dental assistant · due 8:30").
export const dueText = (t) => (t?.shift_start ? `due ${shortClock(t.shift_start)}` : null);
// The people the "has not checked in" card is about: past their due time plus grace, no check-in, no leave recorded (team_day decides; this only picks them).
export const notCheckedIn = (rows) => (Array.isArray(rows) ? rows.filter((t) => t.state === 'not_checked_in') : []);
// The team_day row of a staff-list person: staff rows are { kind: 'dentist' | 'user', id }.
export const teamRowFor = (rows, m) => (Array.isArray(rows) ? rows.find((t) => (m.kind === 'dentist' ? t.dentist_id === m.id : t.user_id === m.id)) : undefined);

// ── Setup checklist (CMD-162; board HomeOwnerEmpty). Wording of done rows and of the two undone rows the board draws (channels, reminders) is the board's.
// Undone copy for hours / services / team is not on the board (it draws those three done): short plain lines, flagged to the lead.
// shortcut: three board steps are NOT built because their features do not exist yet: "Pick a specialty pack", "Teach the clinic brain the basics", "Import patients".
// home_setup() does not return them (CMD-150: hide what has no feature, no stubs). Add them back here, in board order, when packs, the brain and patient import ship.
const range = (b) => `${b.name} · ${to12hShort(b.open)} to ${to12hShort(b.close)}`;
export function setupSteps(setup) {
  const by = Object.fromEntries((setup?.steps || []).map((s) => [s.key, s]));
  const rows = [];
  const hours = by.hours;
  if (hours) {
    const bs = hours.detail?.branches || [];
    const missing = bs.filter((b) => !b.open || !b.close);
    rows.push({ key: 'hours', title: 'Branches and hours', done: hours.done,
      text: hours.done ? bs.map(range).join(' · ') : bs.length === 0 ? 'Add a branch and its opening hours' : `Add opening hours for ${missing.map((b) => b.name).join(', ')}` });
  }
  const svc = by.services;
  if (svc) rows.push({ key: 'services', title: 'Services and prices', done: svc.done, text: svc.done ? plural(svc.detail?.count ?? 0, 'service', 'services') : 'Add the treatments you offer, with their prices' });
  const team = by.team;
  if (team) {
    const d = team.detail || {};
    rows.push({ key: 'team', title: 'Team', done: team.done,
      text: team.done ? `${plural(d.people ?? 0, 'person', 'people')} · ${d.linked ?? 0} ${d.linked === 1 ? 'dentist' : 'dentists'} linked to ${d.linked === 1 ? 'their login' : 'their logins'}` : 'Add your dentists and invite the people who will use ClinicMD' });
  }
  const ch = by.channels;
  if (ch) rows.push({ key: 'channels', title: 'Connect channels', done: ch.done, text: ch.done ? (ch.detail?.channels || []).map(channelLabel).join(', ') : 'SMS sender and WhatsApp, so agents can message patients' });
  const rem = by.reminders;
  if (rem) rows.push({ key: 'reminders', title: 'Turn on confirmations and reminders', done: rem.done, text: rem.done ? 'Confirmations and reminders are on' : 'Starts at level 1: you approve each message at first', detail: rem.detail });
  return rows;
}

// "Paused at 8:40 am" for today, "Paused yesterday at 9:40 pm" / "Paused 27 Nov at 9:40 pm" otherwise. Only called when the pause has a start time.
export function pausedAtLabel(since, now = new Date()) {
  const t = stamp(since, now);
  return t.startsWith('Yesterday ') ? `Paused yesterday at ${t.slice(10)}` : /^\d+ \w+ /.test(t) ? t.replace(/^(\d+ \w+) /, 'Paused $1 at ') : `Paused at ${t}`;
}

// The board's "Why:" line on a draft, written from the facts home_needs_you returns (payload.why). A part whose fact is missing is left out; no parts = no line.
export function whyLine(why) {
  if (!why) return null;
  const parts = [];
  if (why.last_visit) parts.push(`last visit ${new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(new Date(`${why.last_visit}T00:00:00Z`))}`);
  if (why.has_upcoming === false) parts.push('no upcoming booking');
  if (why.consent === 'agreed' && why.channel) parts.push(`messages allowed on ${channelLabel(why.channel)}`);
  return parts.length ? `Why: ${parts.join(' · ')}.` : null;
}

// Practitioner's empty Today: tomorrow's own bookings and the first start; null when there is nothing to say.
export function tomorrowLine(total, first) {
  if (!total) return null;
  return `Tomorrow you have ${total} ${total === 1 ? 'patient' : 'patients'}${first ? `, the first at ${shortClock(first)}` : ''}.`;
}

// The manager tile's sub-line: an open not_confirmed flag is only raised after two reminders, so say so; nothing to say about zero.
export const notConfirmedSub = (n) => (n > 0 ? 'reminded twice' : undefined);

// Approve failures that are the code's decision, not a delivery fault (board FND · Agent patterns, "Blocked"). Only codes proven in act_message_send.
export const BLOCKED_CODES = { NO_CONSENT: (channel) => `no consent for ${channelLabel(channel) || 'this channel'}` };
export const blockedReason = (code, channel) => (BLOCKED_CODES[code] ? BLOCKED_CODES[code](channel) : null);

// ── Autonomy suggestion (CMD-164; board HomeManagerNormal): the sentences from the payload's numbers only. The board names the reminders playbook; other follow-up playbooks get their own noun.
const NOUNS = { day_before_reminder: 'reminders', booking_confirmation: 'confirmations', aftercare_check_in: 'aftercare check-ins' };
export function autonomyCopy(p) {
  const noun = NOUNS[p.key] || (p.name ? `${String(p.name).toLowerCase()} drafts` : 'drafts');
  const cap = `${noun.charAt(0).toUpperCase()}${noun.slice(1)}`;
  return {
    chip: `${cap} playbook · level ${p.from}`, window: 'Last 4 weeks',
    title: `${cap} are ready to send without approval`,
    body: `${p.approved} of the last ${p.total} ${noun} were approved unchanged. At level ${p.to} they send on the fixed template without asking. You can move back to level ${p.from} at any time.`,
    moveLabel: `Move to level ${p.to}`, movedToast: `Moved to level ${p.to}`,
  };
}

// Banner copy (HomeFrontDeskPaused). AI_OFF is the clinic's own switch, per the lead; the outage reason has no data source yet.
export const PAUSE = {
  AI_OFF: { lead: 'Agents are off.', reason: "The clinic's AI switch is off." },
  NO_BUDGET: { lead: 'Agents are paused.', reason: 'No AI budget is set.' },
  BUDGET_USED_UP: { lead: 'Agents are paused.', reason: "This month's AI budget is used up." },
};
