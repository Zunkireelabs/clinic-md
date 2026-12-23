import { describe, it, expect } from 'vitest';
import { viewsFor, defaultView, pno, subLine, ageOn, nextVisit, dueChip, alertChips, sortOptionsFor, rangeText, headerSub, emptyKind, toApiQuery, shortDate, PAGE_SIZE, attentionItem, sortAttention, attentionNext, formStates, previewNext, previewVisit, todayRow, pairSide, defaultKeep, mergeRows, picksOf, movesText, refusalText, formatPhone, orgSubtitle, reasonText, pairMeta, parseColumns, columnsFor, longDate, patientsCsv, nearMatchLine } from './patientsCopy';

const counts = { all: 1016, today: 18, upcoming: 64, attention: 7, owes: 23, lapsed: 212, new: 31, mine: 342, alerts_to_confirm: 3 };

describe('patients list copy', () => {
  it('shows each role its tabs; no money access (owes null) hides the money tab', () => {
    expect(viewsFor('staff', counts).map((v) => v.label)).toEqual(['All', 'Today', 'Upcoming', 'Needs attention', 'Owes money', 'Lapsed 6+ months', 'New this month']);
    expect(viewsFor('staff', { ...counts, owes: null }).map((v) => v.key)).not.toContain('owes');
    expect(viewsFor('practitioner', counts).map((v) => [v.key, v.count])).toEqual([['mine', 342], ['all', 1016], ['alerts_to_confirm', 3]]);
    expect(defaultView('practitioner')).toBe('mine');
    expect(defaultView('manager')).toBe('all');
  });
  it('builds the name sub-line and ages', () => {
    expect(pno(1287)).toBe('P-01287');
    expect(ageOn('1985-05-10', new Date('2026-12-01T00:00:00'))).toBe(41);
    expect(ageOn('1985-12-02', new Date('2026-12-01T00:00:00'))).toBe(40);
    expect(subLine({ patient_no: 1287, date_of_birth: '1985-05-10', gender: 'male', family_label: 'Khadka family' }, new Date('2026-12-01T00:00:00'))).toBe('P-01287 · 41 · M · Khadka family');
    expect(subLine({ patient_no: 5 })).toBe('P-00005');
  });
  it('next visit: today comes from the database flag; other days show weekday, date and time', () => {
    expect(nextVisit({ next_visit: null })).toBeNull();
    expect(nextVisit({ next_visit: '2026-12-01', next_visit_today: true, next_visit_time: '12:15:00' })).toEqual({ today: true, text: '12:15 pm' });
    expect(nextVisit({ next_visit: '2026-12-04', next_visit_today: false, next_visit_time: '11:30:00' })).toEqual({ today: false, text: 'Fri 4 Dec, 11:30 am' });
    expect(shortDate('2026-11-03')).toBe('3 Nov');
  });
  it('balance chip only when owed; null stays hidden', () => {
    expect(dueChip(1500)).toBe('NPR 1,500 due');
    expect(dueChip(0)).toBeNull();
    expect(dueChip(null)).toBeNull();
  });
  it('alert chips map severity and add "n to confirm"', () => {
    const r = { alerts: [{ text: 'Allergy: penicillin', severity: 'danger', confirmed: true }, { text: 'Diabetic', severity: 'caution', confirmed: false }], unconfirmed_alerts: 1 };
    expect(alertChips(r)).toEqual([
      { text: 'Allergy: penicillin', tone: 'red', confirmed: true }, { text: 'Diabetic', tone: 'yellow', confirmed: false }, { text: '1 to confirm', tone: null, confirmed: false }]);
    expect(alertChips({})).toEqual([]);
  });
  it('practitioner cannot sort by balance', () => {
    expect(sortOptionsFor('practitioner').map((o) => o.value)).not.toContain('balance:desc');
    expect(sortOptionsFor('manager').map((o) => o.value)).toContain('balance:desc');
  });
  it('range text and empty kinds', () => {
    expect(rangeText(0, 50, 1016)).toBe('1–50 of 1,016');
    expect(rangeText(50, 12, 62)).toBe('51–62 of 62');
    expect(rangeText(0, 0, 0)).toBe('');
    expect(emptyKind({ total: 3 })).toBeNull();
    expect(emptyKind({ total: 0, q: 'x', view: 'all' })).toBe('no-match');
    expect(emptyKind({ total: 0, view: 'all' })).toBe('new-clinic');
    expect(emptyKind({ total: 0, view: 'today' })).toBe('empty-view');
  });
  it('maps screen state to the patient_list arguments', () => {
    expect(toApiQuery({ view: 'owes', q: ' sita ', sort: 'balance:desc', page: 2, branchId: 'b1' })).toEqual({
      branchId: 'b1', view: 'owes', q: 'sita', practitionerId: null, treatmentId: null, lastVisit: null, sort: 'balance', dir: 'desc', limit: PAGE_SIZE, offset: 2 * PAGE_SIZE });
    expect(toApiQuery({ view: 'all' }).sort).toBe('next_visit');
  });
  it('subtitle: branch total with no search, only the branch name while searching, the practitioner line for practitioners', () => {
    const base = { role: 'staff', counts: { all: 1016 }, where: 'Lalitpur' };
    expect(headerSub({ ...base, q: '' })).toBe('1,016 patients at Lalitpur');
    expect(headerSub({ ...base, counts: { all: 1 } })).toBe('1 patient at Lalitpur');
    expect(headerSub({ ...base, counts: { all: 0 }, q: 'sushma' })).toBe('Lalitpur');
    expect(headerSub({ ...base, counts: null })).toBe('Lalitpur');
    expect(headerSub({ ...base, role: 'practitioner' })).toContain('Patients you have treated');
  });
  it('needs attention: words per reason, the alert text, sorted by next visit', () => {
    const a = attentionItem({ customer_id: 'c1', full_name: 'Suman', patient_no: 1, reason: 'unconfirmed_alert', next_visit: '2026-12-01' }, { c1: 'diabetes, from his intake form' });
    expect(a.what).toBe('Alert to confirm: diabetes, from his intake form');
    expect(a.chip).toEqual({ text: 'To confirm', tone: null });
    expect(attentionItem({ customer_id: 'c2', reason: 'bounced_phone' }).chip.tone).toBe('red');
    expect(attentionItem({ customer_id: 'c3', reason: 'something_new' }).what).toBe('something_new');
    const items = [{ key: 'b', name: 'B', nextDate: null }, { key: 'a2', name: 'A', nextDate: '2026-12-03' }, { key: 'a1', name: 'A', nextDate: '2026-12-01' }];
    expect(sortAttention(items).map((i) => i.key)).toEqual(['a1', 'a2', 'b']);
    expect(attentionNext('2026-12-01', '2026-12-01')).toBe('Today');
    expect(attentionNext(null, '2026-12-01')).toBe('—');
    expect(attentionNext('2026-12-04', '2026-12-01')).toBe('Fri 4 Dec');
  });
  it('forms: signed within valid_days is done, an open link is not signed, an old signature is out of date, nothing is not filled', () => {
    const now = new Date('2026-12-01T00:00:00Z');
    const t = [{ id: 't1', title: 'Medical history', valid_days: 365 }, { id: 't2', title: 'Consent', valid_days: 365 }, { id: 't3', title: 'Old', valid_days: 365 }, { id: 't4', title: 'Fresh' , valid_days: 365 }];
    const subs = [{ template_id: 't1', status: 'signed', signed_at: '2026-11-20T05:00:00Z' }, { template_id: 't2', status: 'sent', expires_at: '2026-12-10T00:00:00Z' },
      { template_id: 't3', status: 'signed', signed_at: '2025-01-01T00:00:00Z' }];
    expect(formStates(t, subs, now).map((f) => [f.state, f.text])).toEqual([['done', 'Filled 20 Nov'], ['not_signed', 'Not signed'], ['due', 'Out of date'], ['due', 'Not filled']]);
    expect(formStates(t, [{ template_id: 't2', status: 'sent', expires_at: '2026-11-01T00:00:00Z' }], now)[1].state).toBe('due');
  });
  it('preview next visit and recent visits', () => {
    const b = { id: 'x', date: '2026-12-01', start_time: '12:15:00', treatment_name_snapshot: 'Extraction', chair_name_snapshot: 'Chair 2', dentists: { name: 'Dr. Ritu Joshi' }, branches: { name: 'Lalitpur' } };
    expect(previewNext(b, '2026-12-01')).toEqual({ today: true, when: '12:15 pm', what: 'Extraction', who: 'Dr. Ritu Joshi · Chair 2' });
    expect(previewNext({ ...b, date: '2026-12-04' }, '2026-12-01').when).toBe('Fri 4 Dec, 12:15 pm');
    expect(previewNext(null, '2026-12-01')).toBeNull();
    expect(previewVisit({ ...b, date: '2026-11-03' })).toEqual({ id: 'x', date: '3 Nov', what: 'Extraction', where: 'Dr. Ritu Joshi · Lalitpur' });
  });
  it('practitioner today row: time, treatment, in chair, form state, last note line only when the database sent one', () => {
    const r = { start_time: '12:15:00', treatment_name: 'Extraction', in_chair: false, alerts: [{ text: 'Allergy', severity: 'danger' }], form_state: 'not_signed', last_note_on: '2026-11-03', last_note_excerpt: 'partly erupted 18' };
    expect(todayRow(r)).toEqual({ time: '12:15 pm', what: 'Extraction', inChair: false, alerts: [{ text: 'Allergy', severity: 'danger' }], form: { text: 'Consent not signed', tone: 'yellow' }, note: 'Last note 3 Nov: partly erupted 18' });
    expect(todayRow({ start_time: '09:00:00', form_state: 'done', last_note_excerpt: null }).note).toBe('');
    expect(todayRow({ start_time: '09:00:00', form_state: 'weird' }).form.text).toBe('Forms due');
  });
  it('duplicates tab only when the database sent a count (manager / owner)', () => {
    expect(viewsFor('manager', { ...counts, duplicates: 4 }).map((v) => v.key)).toContain('duplicates');
    expect(viewsFor('manager', { ...counts, duplicates: 0 }).find((v) => v.key === 'duplicates').count).toBe(0);
    expect(viewsFor('staff', { ...counts, duplicates: null }).map((v) => v.key)).not.toContain('duplicates');
    expect(viewsFor('staff', null).map((v) => v.key)).not.toContain('duplicates');
    expect(viewsFor('practitioner', { ...counts, duplicates: 4 }).map((v) => v.key)).not.toContain('duplicates');
  });
  it('pair sides, default keep and the merge rows', () => {
    const p = { customer_id_a: 'a', customer_id_b: 'b', patient_no_a: 512, patient_no_b: 1299, name_a: 'Ram Bahadur Thapa', name_b: 'Ram B. Thapa', phone_a: '98412 33091', phone_b: '98412 33091',
      email_a: null, email_b: 'r@x.np', dob_a: '1971-01-01', dob_b: null, gender_a: 'male', gender_b: null, visit_count_a: 9, visit_count_b: 0, last_visit_a: '2026-10-14', last_visit_b: null };
    const a = pairSide(p, 'a', new Date('2026-12-01T00:00:00')); const b = pairSide(p, 'b');
    expect(a).toMatchObject({ id: 'a', pno: 'P-00512', meta: '98412 33091 · 55 · M', visits: '9 visits · last 14 Oct' });
    expect(b).toMatchObject({ pno: 'P-01299', meta: '98412 33091 · r@x.np', visits: 'No completed visits' });
    expect(defaultKeep(p)).toBe('a');
    expect(defaultKeep({ ...p, visit_count_a: 0 })).toBe('a'); // tie: lower patient number
    expect(defaultKeep({ ...p, visit_count_a: 1, visit_count_b: 3 })).toBe('b');
    const preview = { fields: [{ field: 'full_name', keep: 'Ram Bahadur Thapa', drop: 'Ram B. Thapa', differs: true }, { field: 'email', keep: null, drop: 'r@x.np', differs: true }, { field: 'gender', keep: 'male', drop: 'male', differs: false }] };
    const rows = mergeRows(preview);
    expect(rows.map((r) => [r.label, r.keep, r.drop, r.pick])).toEqual([['Name', 'Ram Bahadur Thapa', 'Ram B. Thapa', 'keep'], ['Email', '—', 'r@x.np', 'drop']]);
    expect(picksOf(rows)).toEqual({ full_name: 'keep', email: 'drop' });
    expect(picksOf(rows, { full_name: 'drop' })).toEqual({ full_name: 'drop', email: 'drop' });
    expect(mergeRows(null)).toEqual([]);
  });
  it('moves text and refusal text', () => {
    expect(movesText({ bookings: 1, next_booking: '2026-11-26', message_threads: 1, consent_date: '2026-11-19' }, '2026-12-01')).toBe('1 booking (next Thu 26 Nov) · 1 message thread · consent from 19 Nov');
    expect(movesText({ bookings: 2, next_booking: '2026-12-01' }, '2026-12-01')).toBe('2 bookings (next today)');
    expect(movesText({}, '2026-12-01')).toBe('Nothing to move');
    expect(refusalText({ message: 'That pair is outside your clinics.' }, 'x')).toBe('That pair is outside your clinics.');
    expect(refusalText(null, 'Could not merge. Nothing was changed.')).toBe('Could not merge. Nothing was changed.');
  });
  it('phone, subtitle, reasons, pair meta, columns', () => {
    expect(formatPhone('+9779851023456')).toBe('98510 23456');
    expect(formatPhone('9851023456')).toBe('98510 23456');
    expect(formatPhone('01-4412345')).toBe('01-4412345');
    expect(formatPhone(null)).toBe('');
    expect(orgSubtitle({ orgTotal: 1284, branchTotal: 1016, where: 'Lalitpur', branchCount: 2 })).toBe('1,284 patients across both branches · 1,016 at Lalitpur');
    expect(orgSubtitle({ orgTotal: 90, branchTotal: 10, where: 'A', branchCount: 3 })).toBe('90 patients across all branches · 10 at A');
    expect(orgSubtitle({ orgTotal: 1284, branchTotal: 1284, where: 'All branches', branchCount: 2, overall: true })).toBe('1,284 patients at All branches');
    expect(orgSubtitle({ orgTotal: 1, branchTotal: 1, where: 'Kathmandu', branchCount: 1 })).toBe('1 patient at Kathmandu');
    expect(orgSubtitle({ branchTotal: null, where: 'Lalitpur' })).toBe('Lalitpur');
    expect(reasonText({ reason_code: 'phone_name' })).toBe('Same phone and a similar name: probably the same person');
    expect(reasonText({ reason_code: 'phone_family', dob_a: '1990-01-01', dob_b: '1960-01-01' })).toBe('Same phone, different names and ages: probably family');
    expect(reasonText({ reason_code: 'phone_family' })).toBe('Same phone, different names: probably family');
    expect(reasonText({ reason_code: 'phone_age', name_a: 'Pooja Rai', name_b: 'Ramesh Adhikari', dob_a: '1998-01-01', dob_b: '1974-01-01' })).toBe('Same phone, different names and ages: probably family');
    expect(reasonText({ reason_code: 'phone_age', name_a: 'Ram Thapa', name_b: 'Ram B. Thapa' })).toMatch(/^Same phone and name, but the ages/);
    expect(reasonText({ reason_code: 'email_name' })).toBe('Same name and email, different phones');
    expect(pairMeta({ reason_code: 'phone_name', phone_a: '9841233091', dob_a: '1971-01-01' }, 'a')).toBe('98412 33091 · 1 Jan 1971');
    expect(pairMeta({ reason_code: 'phone_name', phone_b: '9841233091', dob_b: null }, 'b')).toBe('98412 33091 · no date of birth');
    expect(pairMeta({ reason_code: 'email_name', email_a: 'a@g.com', phone_a: '9803011872' }, 'a')).toBe('a@g.com · 98030 11872');
    expect(longDate('1971-01-01')).toBe('1 Jan 1971');
    expect(parseColumns(null, 'staff')).toEqual(['phone', 'next', 'last', 'practitioner', 'balance', 'alerts']);
    expect(parseColumns('["phone","balance"]', 'practitioner')).toEqual(['phone']);
    expect(parseColumns('not json', 'manager').length).toBe(6);
    expect(columnsFor('practitioner').map((c) => c.key)).not.toContain('balance');
  });
  it('csv: header, quoting, formula guard, balance only with money', () => {
    const rows = [{ patient_no: 7, full_name: '=cmd, "x"', phone: '98510 23456', balance: 1500, last_visit: '2026-11-03' }];
    const out = patientsCsv(rows, true).split('\n');
    expect(out[0]).toBe('P-number,Name,Phone,Email,Gender,Date of birth,Branch,Last visit,Next visit,Practitioner,Balance');
    expect(out[1]).toBe('P-00007,"\'=cmd, ""x""",98510 23456,,,,,2026-11-03,,,1500');
    expect(patientsCsv(rows, false).split('\n')[0]).not.toContain('Balance');
  });
  it('attention rows use the patient\'s own forms and phone; Today shows the booking time; merge dates are written out', () => {
    const now = new Date('2026-12-01T00:00:00Z');
    const forms = { templates: [{ id: 't1', title: 'Extraction consent', valid_days: 365 }], submissions: [{ customer_id: 'c1', template_id: 't1', status: 'sent', expires_at: '2026-12-10T00:00:00Z' }] };
    const r = { customer_id: 'c1', full_name: 'Suman', patient_no: 1, reason: 'form_due', next_visit: '2026-12-01' };
    expect(attentionItem(r, {}, { forms, now, nextTime: '12:15:00' })).toMatchObject({ what: 'Extraction consent not signed', how: 'Sign at the desk before the visit', chip: { text: 'Not signed', tone: 'yellow' }, nextTime: '12:15:00' });
    const old = { templates: forms.templates, submissions: [{ customer_id: 'c1', template_id: 't1', status: 'signed', signed_at: '2024-01-01T00:00:00Z' }] };
    expect(attentionItem(r, {}, { forms: old, now })).toMatchObject({ what: 'Extraction consent is over a year old', chip: { text: 'Out of date' } });
    expect(attentionItem(r, {}, { forms: { templates: forms.templates, submissions: [] }, now })).toMatchObject({ what: 'Extraction consent not filled', chip: { text: 'Not filled' } });
    expect(attentionItem({ ...r, reason: 'possible_duplicate' }, {}, { sharedWith: 'Ramesh Maharjan' }).what).toBe('Same phone as Ramesh Maharjan');
    expect(attentionItem({ ...r, reason: 'form_due' }).what).toBe('A required form is not filled');
    expect(attentionNext('2026-12-01', '2026-12-01', '12:15:00')).toBe('Today 12:15 pm');
    expect(attentionNext('2026-12-03', '2026-12-01', '12:15:00')).toBe('Thu 3 Dec');
    expect(mergeRows({ fields: [{ field: 'date_of_birth', keep: '1971-01-01', drop: null, differs: true }] })[0]).toMatchObject({ keep: '1 Jan 1971', drop: '—', pick: 'keep' });
  });
  it('near match line', () => {
    expect(nearMatchLine({ patient_no: 761, date_of_birth: '1990-01-01', gender: 'female', last_visit: '2026-09-09', branch_name: 'Baneshwor' })).toMatch(/^P-00761 · \d+ · F · last visit 9 Sep at Baneshwor$/);
    expect(nearMatchLine({ patient_no: 5, branch_name: 'Baneshwor' })).toBe('P-00005 · at Baneshwor');
  });
});
