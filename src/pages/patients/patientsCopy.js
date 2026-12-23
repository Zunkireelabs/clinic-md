// Patients list (CMD-101, boards "Patients list ..."): the words and small rules, built from patient_list / patient_view_counts rows (migration 040).
// No screen code here, so it is tested on its own.

export const PAGE_SIZE = 50;

const STAFF_VIEWS = [
  { key: 'all', label: 'All' }, { key: 'today', label: 'Today' }, { key: 'upcoming', label: 'Upcoming' }, { key: 'attention', label: 'Needs attention' },
  { key: 'owes', label: 'Owes money' }, { key: 'lapsed', label: 'Lapsed 6+ months' }, { key: 'new', label: 'New this month' },
  { key: 'duplicates', label: 'Duplicates' },
];
const PRACTITIONER_VIEWS = [{ key: 'mine', label: 'My patients' }, { key: 'all', label: 'All patients' }, { key: 'alerts_to_confirm', label: 'Alerts to confirm' }];

/** The tabs a role sees, in board order. The money tab is hidden when the count is null (no money access): the database refuses it anyway. */
export const viewsFor = (role, counts) => (role === 'practitioner' ? PRACTITIONER_VIEWS : STAFF_VIEWS)
  .filter((v) => !(v.key === 'owes' && counts && counts.owes == null) && !(v.key === 'owes' && role === 'practitioner'))
  .filter((v) => !(v.key === 'duplicates' && (!counts || counts.duplicates == null)))
  .map((v) => ({ ...v, count: counts ? counts[v.key] : null }));

export const defaultView = (role) => (role === 'practitioner' ? 'mine' : 'all');

export const fmtCount = (n) => (n == null ? '' : Number(n).toLocaleString('en-US'));

export const pno = (n) => (n == null ? '' : `P-${String(n).padStart(5, '0')}`);

export const initials = (name) => (name || '').split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0].toUpperCase()).join('');

const GENDER = { male: 'M', female: 'F', other: 'O' };
export const ageOn = (dob, today = new Date()) => {
  if (!dob) return null;
  const d = new Date(`${dob}T00:00:00`);
  let a = today.getFullYear() - d.getFullYear();
  if (today.getMonth() < d.getMonth() || (today.getMonth() === d.getMonth() && today.getDate() < d.getDate())) a -= 1;
  return a >= 0 ? a : null;
};
/** "P-01287 · 41 · M · Khadka family" */
export const subLine = (r, today) => [pno(r.patient_no), [ageOn(r.date_of_birth, today), GENDER[(r.gender || '').toLowerCase()]].filter((x) => x != null && x !== '').join(' · '), r.family_label]
  .filter(Boolean).join(' · ');

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const parse = (iso) => new Date(`${iso}T00:00:00`);
export const shortDate = (iso) => (iso ? `${parse(iso).getDate()} ${MONTHS[parse(iso).getMonth()]}` : '—');
const clock = (t) => { // '12:15:00' -> '12:15 pm'
  if (!t) return '';
  const [h, m] = t.split(':').map(Number);
  return `${h % 12 || 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}`;
};
/** The Next visit cell: { today, text } or null. The database says which row is today (Kathmandu date), the browser's clock is not used for that. */
export function nextVisit(r) {
  if (!r.next_visit) return null;
  if (r.next_visit_today) return { today: true, text: clock(r.next_visit_time) };
  const d = parse(r.next_visit);
  return { today: false, text: `${WEEKDAYS[d.getDay()]} ${d.getDate()} ${MONTHS[d.getMonth()]}${r.next_visit_time ? `, ${clock(r.next_visit_time)}` : ''}` };
}

/** Balance: null means this role may not see money (the column is hidden); 0 shows a dash. */
export const dueChip = (balance) => (balance != null && Number(balance) > 0 ? `NPR ${Number(balance).toLocaleString('en-US')} due` : null);
export const showBalance = (role) => role !== 'practitioner';

/** An alert chip: severity -> Badge variant; an unconfirmed alert gets a gray "to confirm" chip next to the first three. */
export const ALERT_TONE = { danger: 'red', caution: 'yellow', info: 'blue' };
export const alertChips = (r) => {
  const chips = (r.alerts || []).map((a) => ({ text: a.text, tone: ALERT_TONE[a.severity] || 'blue', confirmed: a.confirmed !== false }));
  const open = Number(r.unconfirmed_alerts || 0);
  return open > 0 ? [...chips, { text: `${open} to confirm`, tone: null, confirmed: false }] : chips;
};

export const SORT_OPTIONS = [
  { value: 'next_visit:asc', label: 'Next visit' }, { value: 'name:asc', label: 'Name A–Z' }, { value: 'last_visit:desc', label: 'Last visit (newest)' },
  { value: 'created:desc', label: 'Newest patients' }, { value: 'balance:desc', label: 'Highest balance' },
];
export const sortOptionsFor = (role) => SORT_OPTIONS.filter((o) => !(o.value.startsWith('balance') && !showBalance(role)));
export const LAST_VISIT_OPTIONS = [
  { value: 'any', label: 'Last visit: any' }, { value: '30d', label: 'Within 30 days' }, { value: '90d', label: 'Within 90 days' },
  { value: '6m', label: 'Within 6 months' }, { value: 'older', label: 'Over 6 months ago' }, { value: 'never', label: 'Never' },
];

/** "1–50 of 1,016" */
export const rangeText = (offset, shown, total) => (total ? `${fmtCount(offset + 1)}–${fmtCount(offset + shown)} of ${fmtCount(total)}` : '');

/** What an empty result means: a brand-new clinic, a search with no match, or just an empty tab. */
export function emptyKind({ total, q, view, filtered }) {
  if (total > 0) return null;
  if (q || filtered) return 'no-match';
  return view === 'all' || view === 'mine' ? 'new-clinic' : 'empty-view';
}

export const toApiQuery = ({ view, q, sort, practitionerId, treatmentId, lastVisit, page, branchId }) => {
  const [key, dir] = (sort || 'next_visit:asc').split(':');
  return { branchId: branchId || null, view, q: q?.trim() || null, practitionerId: practitionerId || null, treatmentId: treatmentId || null, lastVisit: lastVisit || null,
    sort: key, dir, limit: PAGE_SIZE, offset: (page || 0) * PAGE_SIZE };
};

/** The line under "Patients". The counts follow the search, so the branch total is only true with no search; with one, say where we are looking. */
export const headerSub = ({ role, counts, where, q }) => {
  if (role === 'practitioner') return 'Patients you have treated or are booked with. You can open any patient at the clinic.';
  if (!counts || (q || '').trim()) return where;
  return `${fmtCount(counts.all)} ${counts.all === 1 ? 'patient' : 'patients'} at ${where}`;
};

// ---- Needs attention (board "Patients list · Needs attention"): rows are reasons from patient_needs_attention (019); the words are made here.
const ATTENTION = {
  unconfirmed_alert: { what: 'Alert to confirm', how: 'Practitioner confirms', chip: { text: 'To confirm', tone: null } },
  form_due: { what: 'A required form is not filled', how: 'Send the link or sign at the desk before the visit', chip: { text: 'Not filled', tone: 'yellow' } },
  form_old: { what: 'A required form is out of date', how: 'Ask the patient to check it at the desk', chip: { text: 'Out of date', tone: 'yellow' } },
  bounced_phone: { what: 'Phone number bounced', how: 'Ask for a new number at the next visit', chip: { text: 'Failed', tone: 'red' } },
  possible_duplicate: { what: 'Same phone as another patient', how: 'Link as family, or mark as not related', chip: { text: 'Check', tone: null } },
};
/** One reason row -> { key, what, how, chip, next }. `alertText` (customer_id -> text of the first alert still to confirm) fills the alert reason. */
export function attentionItem(r, alertText = {}, extra = {}) {
  const base = ATTENTION[r.reason] || { what: r.reason, how: '', chip: { text: 'Check', tone: null } };
  const what = r.reason === 'unconfirmed_alert' && alertText[r.customer_id] ? `${base.what}: ${alertText[r.customer_id]}` : base.what;
  // the forms and phone words come from the patient's own data (extra), so the row says WHICH form and WHO shares the phone
  if ((r.reason === 'form_due' || r.reason === 'form_old') && extra.forms) {
    const f = formStates(extra.forms.templates, extra.forms.submissions.filter((x) => x.customer_id === r.customer_id), extra.now).find((x) => x.state !== 'done');
    if (f) {
      const kinds = { not_signed: ['not signed', 'Sign at the desk before the visit', 'Not signed'], due: f.text === 'Out of date' ? ['is over a year old', 'Ask them to check it at the desk', 'Out of date'] : ['not filled', 'Send the link or sign at the desk before the visit', 'Not filled'] };
      const [w, how, chip] = kinds[f.state];
      return { key: `${r.customer_id}:${r.reason}`, customerId: r.customer_id, name: r.full_name, patientNo: r.patient_no, what: `${f.title} ${w}`, how, chip: { text: chip, tone: 'yellow' }, nextDate: r.next_visit, nextTime: extra.nextTime };
    }
  }
  if (r.reason === 'possible_duplicate' && extra.sharedWith) {
    return { key: `${r.customer_id}:${r.reason}`, customerId: r.customer_id, name: r.full_name, patientNo: r.patient_no, what: `Same phone as ${extra.sharedWith}`, how: base.how, chip: base.chip, nextDate: r.next_visit, nextTime: extra.nextTime };
  }
  return { key: `${r.customer_id}:${r.reason}`, nextTime: extra.nextTime, customerId: r.customer_id, name: r.full_name, patientNo: r.patient_no, what, how: base.how, chip: base.chip, nextDate: r.next_visit };
}
/** Sorted by the next visit, soonest first; patients with none last; ties by name then reason. */
export const sortAttention = (items) => [...items].sort((a, b) => (a.nextDate || '9999').localeCompare(b.nextDate || '9999') || (a.name || '').localeCompare(b.name || '') || a.key.localeCompare(b.key));
export const attentionNext = (iso, today, time) => (!iso ? '—' : iso === today ? (time ? `Today ${clock(time)}` : 'Today') : nextVisit({ next_visit: iso, next_visit_today: false })?.text.replace(/, .*$/, '') || '—');

// ---- Preview panel
/** Required forms for one patient: done (signed within valid_days), not_signed (a link was sent and is still open), else due. */
export function formStates(templates = [], submissions = [], now = new Date()) {
  return templates.map((t) => {
    const mine = submissions.filter((s) => s.template_id === t.id);
    const signed = mine.filter((s) => s.status === 'signed' && s.signed_at).sort((a, b) => b.signed_at.localeCompare(a.signed_at))[0];
    const fresh = signed && now - new Date(signed.signed_at) < t.valid_days * 86400000;
    if (fresh) return { id: t.id, title: t.title, state: 'done', text: `Filled ${shortDate(signed.signed_at.slice(0, 10))}`, tone: 'green' };
    if (mine.some((s) => s.status === 'sent' && (!s.expires_at || new Date(s.expires_at) > now))) return { id: t.id, title: t.title, state: 'not_signed', text: 'Not signed', tone: 'yellow' };
    return { id: t.id, title: t.title, state: 'due', text: signed ? 'Out of date' : 'Not filled', tone: 'yellow' };
  });
}
/** Next visit block for the panel: "12:15 pm · Extraction" + "Dr. X · Chair 2". */
export function previewNext(b, today) {
  if (!b) return null;
  const t = b.start_time ? clock(b.start_time) : '';
  return { today: b.date === today, when: b.date === today ? t : `${attentionNext(b.date, today)}${t ? `, ${t}` : ''}`, what: b.treatment_name_snapshot || 'Visit', who: [b.dentists?.name, b.chair_name_snapshot].filter(Boolean).join(' · ') };
}
export const previewVisit = (b) => ({ id: b.id, date: shortDate(b.date), what: b.treatment_name_snapshot || 'Visit', where: [b.dentists?.name, b.branches?.name].filter(Boolean).join(' · ') });

// ---- Practitioner "My patients today" (practitioner_today rows)
const FORM = { done: { text: 'Forms done', tone: 'green' }, not_signed: { text: 'Consent not signed', tone: 'yellow' }, due: { text: 'Forms due', tone: 'yellow' } };
export function todayRow(r) {
  const note = r.last_note_excerpt ? `Last note ${shortDate(r.last_note_on)}: ${r.last_note_excerpt}` : '';
  return { time: clock(r.start_time), what: r.treatment_name || 'Visit', inChair: !!r.in_chair, alerts: r.alerts || [], form: FORM[r.form_state] || FORM.due, note };
}

// ---- Duplicates and merge (board "Possible duplicates", "Merge")
/** One side of a pair from patient_duplicate_pairs (suffix a or b): name, P-number, "phone · age · sex", visits line. */
export function pairSide(p, x, today) {
  const dob = p[`dob_${x}`];
  const meta = [p[`phone_${x}`], p[`email_${x}`], dob ? [ageOn(dob, today), GENDER[(p[`gender_${x}`] || '').toLowerCase()]].filter((v) => v != null && v !== '').join(' · ') : null].filter(Boolean).join(' · ');
  const n = Number(p[`visit_count_${x}`] || 0);
  const last = p[`last_visit_${x}`];
  return { id: p[`customer_id_${x}`], name: p[`name_${x}`], patientNo: p[`patient_no_${x}`], pno: pno(p[`patient_no_${x}`]), meta, visits: n ? `${n} ${n === 1 ? 'visit' : 'visits'} · last ${shortDate(last)}` : 'No completed visits' };
}
/** The record to keep by default: the one with more completed visits, then the lower patient number. */
export const defaultKeep = (p) => {
  const a = Number(p.visit_count_a || 0); const b = Number(p.visit_count_b || 0);
  return a !== b ? (a > b ? 'a' : 'b') : (p.patient_no_a <= p.patient_no_b ? 'a' : 'b');
};
const FIELD_LABEL = { full_name: 'Name', full_name_ne: 'Nepali name', date_of_birth: 'Date of birth', email: 'Email', old_file_no: 'Old file number', gender: 'Gender', address: 'Address' };
const blank = (v) => v == null || String(v).trim() === '';
/** The rows to choose from: only fields that differ. The default pick is the kept record's value, or the other's when the kept record has none. */
export const mergeRows = (preview) => (preview?.fields || []).filter((f) => f.differs).map((f) => ({
  field: f.field, label: FIELD_LABEL[f.field] || f.field, keep: blank(f.keep) ? '—' : (f.field === 'date_of_birth' ? longDate(f.keep) : f.keep), drop: blank(f.drop) ? '—' : (f.field === 'date_of_birth' ? longDate(f.drop) : f.drop),
  pick: blank(f.keep) && !blank(f.drop) ? 'drop' : 'keep',
}));
/** { field: 'keep' | 'drop' } for every row shown; the database accepts only its whitelist and writes field names (not values) to the audit row. */
export const picksOf = (rows, choice = {}) => Object.fromEntries(rows.map((r) => [r.field, choice[r.field] || r.pick]));
/** "1 booking (next Thu 26 Nov) · 1 message thread · consent from 19 Nov" from the preview's counts. */
export function movesText(m = {}, today) {
  const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;
  const parts = [];
  if (m.bookings) parts.push(`${plural(m.bookings, 'booking', 'bookings')}${m.next_booking ? ` (next ${attentionNext(m.next_booking, today) === 'Today' ? 'today' : nextVisit({ next_visit: m.next_booking, next_visit_today: false }).text})` : ''}`);
  if (m.message_threads) parts.push(plural(m.message_threads, 'message thread', 'message threads'));
  if (m.alerts) parts.push(plural(m.alerts, 'alert', 'alerts'));
  if (m.forms) parts.push(plural(m.forms, 'form', 'forms'));
  if (m.notes) parts.push(plural(m.notes, 'note', 'notes'));
  if (m.consent_date) parts.push(`consent from ${shortDate(m.consent_date)}`);
  return parts.length ? parts.join(' · ') : 'Nothing to move';
}
/** The sentence to show when an action is refused or fails (the action's own message when it has one). */
export const refusalText = (error, fallback) => (error && error.message ? error.message : fallback);

// ---- Parity with the boards (list, panel, duplicates)
/** Local display of a Nepal number: "98510 23456" (the +977 country code and any spaces dropped, then 5 + 5). Other shapes are shown as stored. */
export const formatPhone = (raw) => {
  const d = String(raw || '').replace(/\D/g, '').replace(/^977(?=\d{10}$)/, '');
  return /^\d{10}$/.test(d) ? `${d.slice(0, 5)} ${d.slice(5)}` : (raw || '');
};
/** "1,284 patients across both branches · 1,016 at Lalitpur" with a branch picked and more than one branch; else "1,016 patients at Lalitpur". */
export const orgSubtitle = ({ orgTotal, branchTotal, where, branchCount, overall }) => {
  if (branchTotal == null) return where;
  const n = (v) => `${fmtCount(v)} ${v === 1 ? 'patient' : 'patients'}`;
  if (!overall && branchCount > 1 && orgTotal != null) return `${n(orgTotal)} across ${branchCount === 2 ? 'both' : 'all'} branches · ${fmtCount(branchTotal)} at ${where}`;
  return `${n(branchTotal)} at ${where}`;
};
/** The duplicate pair's reason in the boards' words, from the database's reason_code. `bothAges`: both birth dates are known. */
export const REASON_TEXT = {
  phone_name: 'Same phone and a similar name: probably the same person',
  phone_age: 'Same phone and name, but the ages are more than 12 years apart: probably family',
  email_name: 'Same name and email, different phones',
};
// the database's phone_age only says "same phone, ages far apart": the full names are compared here (first and last word, letters only), so a pair with different
// names is never called "same name", and a shared prefix such as "CMD-101 dup" cannot make two names alike
const nameWords = (n) => String(n || '').toLowerCase().replace(/[^\p{L}\p{N}\s]/gu, ' ').trim().split(/\s+/).filter(Boolean);
const sameName = (a, b) => { const x = nameWords(a); const y = nameWords(b); return x.length > 0 && y.length > 0 && x[0] === y[0] && x[x.length - 1] === y[y.length - 1]; };
export const reasonText = (p) => (p.reason_code === 'phone_family' || (p.reason_code === 'phone_age' && p.name_a && p.name_b && !sameName(p.name_a, p.name_b))
  ? `Same phone, different names${p.dob_a && p.dob_b ? ' and ages' : ''}: probably family`
  : REASON_TEXT[p.reason_code] || p.reason_text);
/** A duplicate side's second line: "98412 33091 · 1 Jan 1971", "… · no date of birth", or with an email first when the phones differ. */
export function pairMeta(p, x, today) {
  const dob = p[`dob_${x}`];
  const sex = GENDER[(p[`gender_${x}`] || '').toLowerCase()];
  const detail = dob ? (p.reason_code === 'phone_family' || p.reason_code === 'phone_age' ? [ageOn(dob, today), sex].filter((v) => v != null && v !== '').join(' · ') : `${parse(dob).getDate()} ${MONTHS[parse(dob).getMonth()]} ${parse(dob).getFullYear()}`) : (p.reason_code === 'email_name' ? '' : 'no date of birth');
  return [p[`email_${x}`], formatPhone(p[`phone_${x}`]), detail].filter(Boolean).join(' · ');
}
export const longDate = (iso) => (iso ? `${parse(iso).getDate()} ${MONTHS[parse(iso).getMonth()]} ${parse(iso).getFullYear()}` : '—');

// ---- Columns chooser (board: the icon button next to Sort). Patient is always on; the choice is kept in the browser.
export const COLUMNS = [
  { key: 'phone', label: 'Phone' }, { key: 'next', label: 'Next visit' }, { key: 'last', label: 'Last visit' },
  { key: 'practitioner', label: 'Practitioner' }, { key: 'balance', label: 'Balance' }, { key: 'alerts', label: 'Medical alerts' },
];
export const columnsFor = (role) => COLUMNS.filter((c) => !(c.key === 'balance' && !showBalance(role)));
export const parseColumns = (raw, role) => {
  const all = columnsFor(role).map((c) => c.key);
  try { const v = JSON.parse(raw); return Array.isArray(v) ? all.filter((k) => v.includes(k)) : all; } catch { return all; }
};

/** CSV of patient_list rows (Export, manager / owner). A leading = + - @ is prefixed with a quote so a spreadsheet never runs a name as a formula. */
export function patientsCsv(rows, money) {
  const safe = (v) => { const t = String(v ?? ''); return /^[=+\-@]/.test(t) ? `'${t}` : t; };
  const cell = (v) => { const t = safe(v); return /[",\n]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t; };
  const head = ['P-number', 'Name', 'Phone', 'Email', 'Gender', 'Date of birth', 'Branch', 'Last visit', 'Next visit', 'Practitioner', ...(money ? ['Balance'] : [])];
  const body = rows.map((r) => [pno(r.patient_no), r.full_name, r.phone, r.email, r.gender, r.date_of_birth, r.branch_name, r.last_visit, r.next_visit, r.practitioner_name, ...(money ? [r.balance] : [])].map(cell).join(','));
  return [head.join(','), ...body].join('\n');
}

/** The near-match card's line: "P-00761 · 36 · F · last visit 9 Sep at Baneshwor". */
export const nearMatchLine = (r) => [subLine({ ...r, family_label: null }), r.last_visit ? `last visit ${shortDate(r.last_visit)}${r.branch_name ? ` at ${r.branch_name}` : ''}` : (r.branch_name ? `at ${r.branch_name}` : null)].filter(Boolean).join(' · ');
