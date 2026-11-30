import { activitySentence, agentLabel } from '../home/homeCopy';

// Copy for Agents -> Activity, built from the row's own fields (nothing invented). Parts we do not store (autonomy level, matched rule text) are left out.
const tz = 'Asia/Kathmandu';
const ymd = (d) => new Intl.DateTimeFormat('en-CA', { timeZone: tz }).format(d);

// "Today" / "Yesterday" / "27 Nov", by Kathmandu date.
export function dayHeading(iso, now = new Date()) {
  const d = new Date(iso);
  if (ymd(d) === ymd(now)) return 'Today';
  if (ymd(d) === ymd(new Date(now.getTime() - 24 * 3600 * 1000))) return 'Yesterday';
  return new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', timeZone: tz }).format(d);
}
export const timeOnly = (iso) => new Intl.DateTimeFormat('en-GB', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: tz }).format(new Date(iso));

export const agentColumn = (r) => (r.actor_kind === 'rule' ? 'Rule' : r.actor_kind === 'system' ? 'System' : agentLabel(r.actor_agent).replace(/ agent$/, ''));

export const whatHappened = (r) => { const w = activitySentence(r).what; return r.patient_name ? `${w} · ${r.patient_name}` : w; };

// The plain parts of "How": who approved it, that a rule did it, why it failed, why it was undone.
export function howParts(r) {
  const p = [];
  if (r.actor_kind === 'rule') p.push('Rule');
  if (r.approved_by_name) p.push(`Approved by ${r.approved_by_name}`); else if (r.approved) p.push('Approved by a colleague'); // RLS shows a front desk only their own name
  if (!r.ok) p.push(r.error_message || r.error_code || 'It did not go through');
  if (r.undone_reason) p.push(r.undone_reason);
  return p;
}

// Outcome chip: { label, tone }. Undone first, then a failure, a person taking over, a reply, then the message's own status; otherwise a plain "Done".
const MESSAGE = { queued: ['Sending', 'neutral'], sending: ['Sending', 'neutral'], sent: ['Sent', 'neutral'], delivered: ['Delivered', 'green'], read: ['Read', 'green'], failed: ['Failed', 'red'], cancelled: ['Cancelled', 'neutral'] };
export function outcomeOf(r) {
  if (r.undone) return { label: r.undone_by_name ? `Undone by ${r.undone_by_name.split(/\s+/)[0]}` : 'Undone', tone: 'neutral' };
  if (!r.ok || r.message_status === 'failed') return { label: 'Failed', tone: 'red' }; // same definition as the Failed chip, the filter and the summary
  if (r.took_over_by_name) return { label: `${r.took_over_by_name.split(/\s+/)[0]} took over`, tone: 'neutral' };
  if (r.handed_to_person) return { label: 'Needs a person', tone: 'red' };
  if (r.message_status !== 'failed' && r.replied_at) return { label: 'Replied', tone: 'green' };
  const m = MESSAGE[r.message_status];
  return m ? { label: m[0], tone: m[1] } : { label: 'Done', tone: 'neutral' };
}

// Rows grouped by day, in the order given.
export function groupByDay(rows, now = new Date()) {
  const out = [];
  for (const r of rows) {
    const h = dayHeading(r.created_at, now);
    if (!out.length || out[out.length - 1].heading !== h) out.push({ heading: h, rows: [] });
    out[out.length - 1].rows.push(r);
  }
  return out;
}

// "Today at Lalitpur: 128 actions · 124 went through · 1 failed to send" (counts for today; the name is the branch or "both branches" / "all branches").
export function summaryLine(today, where) {
  if (!today) return null;
  const parts = [`${today.actions} ${today.actions === 1 ? 'action' : 'actions'}`, `${today.went_through} went through`];
  if (today.failed > 0) parts.push(`${today.failed} failed to send`);
  return `Today at ${where}: ${parts.join(' · ')}`;
}

// Retry only where there is a failed message to send again (act_message_retry takes a message, not an action). Call only where the row is about a patient we can ring.
export const canRetry = (r) => !r.undone && r.message_status === 'failed' && !!r.message_id;
export const canCall = (r) => !r.undone && !!r.customer_id && (r.needs_look === true);
