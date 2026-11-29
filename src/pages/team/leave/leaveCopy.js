// Team > Leave (CMD-191): every sentence the boards show, built from the read's numbers. Dates are ISO strings (yyyy-mm-dd), read as calendar dates (never through the
// browser's time zone). Gregorian only: the BS labels wait for a converter (follow-up).
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const parts = (iso) => { const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number); return { y, m, d, dow: new Date(Date.UTC(y, m - 1, d)).getUTCDay() }; };
const one = (p) => `${DAYS[p.dow]} ${p.d}`;

export const KIND_LABEL = { annual: 'Annual leave', sick: 'Sick leave', unpaid: 'Unpaid leave', other: 'Other leave' };
export const kindLabel = (k) => KIND_LABEL[k] || 'Leave';
export const PART_LABEL = { full: 'Full days', morning: 'Morning', afternoon: 'Afternoon' };

/** "Mon 7 Dec", "Mon 7 – Wed 9 Dec", "Mon 30 Nov – Wed 2 Dec", "Wed 30 Dec – Fri 1 Jan 2027" */
export function dateRange(from, to) {
  const a = parts(from); const b = parts(to || from);
  if (a.y === b.y && a.m === b.m && a.d === b.d) return `${one(a)} ${MONTHS[a.m - 1]}`;
  if (a.y === b.y && a.m === b.m) return `${one(a)} – ${one(b)} ${MONTHS[b.m - 1]}`;
  if (a.y === b.y) return `${one(a)} ${MONTHS[a.m - 1]} – ${one(b)} ${MONTHS[b.m - 1]}`;
  return `${one(a)} ${MONTHS[a.m - 1]} ${a.y} – ${one(b)} ${MONTHS[b.m - 1]} ${b.y}`;
}

/** Calendar days between two ISO dates, inclusive; a half day is 0.5 (same rule as the database). */
export function leaveDays(from, to, part = 'full') {
  if (!from || !to) return 0;
  if (part && part !== 'full') return 0.5;
  const a = parts(from); const b = parts(to);
  return Math.max(0, Math.round((Date.UTC(b.y, b.m - 1, b.d) - Date.UTC(a.y, a.m - 1, a.d)) / 86400000) + 1);
}
export const daysText = (n) => (n === 0.5 ? 'half day' : `${n} ${n === 1 ? 'day' : 'days'}`);
const num = (n) => (Number.isInteger(n) ? String(n) : String(n));

/** "9 of 18 left after" (board), or "over by 2 days" when the request goes past the allowance. */
export function leftAfter(left, allowance) {
  if (left == null || allowance == null) return null;
  const l = Number(left);
  return l < 0 ? `over by ${num(-l)} ${-l === 1 ? 'day' : 'days'}` : `${num(l)} of ${allowance} left after`;
}
/** Balance table / card cell: "12 of 18" */
export const ofText = (left, total) => `${num(Number(left))} of ${total}`;

/** "Approved by Suresh Bhandari" / "Marked by Suresh Bhandari at 8:05 am" for the Coming up rows. */
export function decidedLine(r, today) {
  const by = r.decided_by_name || 'a manager';
  if (r.source === 'manager') return `Marked by ${by}`;
  return `Approved by ${by}`;
}
export const isToday = (r, today) => r.status === 'approved' && r.from_date <= today && r.to_date >= today;

export function bookedLine(n) {
  return n > 0 ? `${n} ${n === 1 ? 'patient' : 'patients'} booked` : null;
}

/** The live line under the request form: "2 days. You will have 10 of 18 annual days left. 3 patients are booked with you then." */
export function liveLine({ days, kind, left, allowance, booked }) {
  if (!days) return 'Pick the first and last day.';
  const out = [`${daysText(days)[0].toUpperCase()}${daysText(days).slice(1)}.`];
  if ((kind === 'annual' || kind === 'sick') && left != null && allowance != null) {
    const after = Number(left) - days;
    out.push(after < 0 ? `That is ${num(-after)} ${-after === 1 ? 'day' : 'days'} more than you have left.` : `You will have ${num(after)} of ${allowance} ${kind} days left.`);
  }
  if (booked > 0) out.push(`${booked} ${booked === 1 ? 'patient is' : 'patients are'} booked with you then.`);
  return out.join(' ');
}

export const initials = (name) => String(name || '?').split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0].toUpperCase()).join('');

/** One row of My leave: "Annual leave · Mon 14 – Tue 15 Dec (2 days)" */
export const myRowTitle = (r) => `${kindLabel(r.kind)} · ${dateRange(r.from_date, r.to_date)} (${daysText(Number(r.days))})`;
export const STATUS_LABEL = { pending: 'Waiting', approved: 'Approved', declined: 'Declined', cancelled: 'Cancelled' };

export const yearFooter = (b) => (b ? `The year runs from ${dateRange(b.year_start, b.year_start).replace(/^\w+ /, '')}. ${b.annual_total} annual and ${b.sick_total} sick days a year, set in Settings › Team rules.` : '');

/** Error text for an action result: the server's own message, else a plain default (no codes). */
export const errText = (e, fallback) => e?.message || fallback;
