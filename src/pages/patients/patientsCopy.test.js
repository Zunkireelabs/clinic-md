import { describe, it, expect } from 'vitest';
import { viewsFor, defaultView, pno, subLine, ageOn, nextVisit, dueChip, alertChips, sortOptionsFor, rangeText, headerSub, emptyKind, toApiQuery, shortDate, PAGE_SIZE } from './patientsCopy';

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
});
