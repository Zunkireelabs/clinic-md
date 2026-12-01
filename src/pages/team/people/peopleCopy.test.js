import { describe, it, expect } from 'vitest';
import { accessLabel, actionError, filterPeople, loginChip, parsePersonKey, personKey, subLine, tiles, todayChip, toCsv } from './peopleCopy';

const P = (o) => ({ person_kind: 'profile', user_id: null, dentist_id: 'd1', name: 'Dr. Ritu Joshi', access: 'practitioner', title: 'dentist', takes_bookings: true, has_login: true, branch_name: 'Lalitpur',
  email: 'ritu@x.np', phone: '98510 66120', is_active: true, state: 'on_time', shift_start: '09:00:00', shift_end: '17:00:00', leave_kind: null, late_minutes: null, ...o });
const rows = [
  P({}),
  P({ dentist_id: 'd2', name: 'Dr. Bishal Karki', state: 'on_leave', leave_kind: 'sick', email: null, phone: null }),
  P({ dentist_id: 'd3', name: 'Kabita Lama', state: 'late', late_minutes: 14, title: 'hygienist' }),
  P({ dentist_id: 'd4', name: 'Ramesh Thapa', phone: null, email: null, access: null, has_login: false, takes_bookings: false, title: 'Dental assistant', state: null, shift_start: null, shift_end: null }),
  { person_kind: 'login', user_id: 'u1', dentist_id: null, name: 'Suresh Bhandari', access: 'manager', title: null, takes_bookings: false, has_login: true, branch_name: 'Lalitpur', email: 's@x.np', phone: null, is_active: true, state: 'day_off' },
  P({ dentist_id: 'd5', name: 'Gone Person', is_active: false, state: null }),
];

describe('people copy', () => {
  it('names the access levels as the boards do, and "No login" when there is none', () => {
    expect(accessLabel({ access: 'admin' })).toBe('Owner');
    expect(accessLabel({ access: 'admin_viewer' })).toBe('Read-only');
    expect(accessLabel({ access: 'staff' })).toBe('Front desk');
    expect(accessLabel({ access: null })).toBe('No login');
  });
  it('round-trips the route key, and refuses anything that is not a key', () => {
    expect(parsePersonKey(personKey({ dentist_id: '11111111-1111-1111-1111-111111111111' }))).toEqual({ dentistId: '11111111-1111-1111-1111-111111111111', userId: null });
    expect(parsePersonKey(personKey({ dentist_id: null, user_id: '22222222-2222-2222-2222-222222222222' }))).toEqual({ dentistId: null, userId: '22222222-2222-2222-2222-222222222222' });
    expect(parsePersonKey('x-1')).toBeNull();
    expect(parsePersonKey("d-1' or 1=1")).toBeNull();
  });
  it('writes the line under a name', () => {
    expect(subLine(rows[0])).toBe('Dentist · takes bookings');
    expect(subLine(P({ title: null }))).toBe('Dentist · takes bookings');
    expect(subLine(P({ title: null, takes_bookings: false }))).toBe('Support');
    expect(subLine(rows[3])).toBe('Dental assistant');
    expect(subLine(rows[4])).toBe('Manager');
  });
  it('writes the Today cell per state', () => {
    expect(todayChip(rows[0])).toEqual({ text: 'Working 9:00 am – 5:00 pm', tone: 'green' });
    expect(todayChip(rows[1])).toEqual({ text: 'On leave · sick', tone: 'yellow' });
    expect(todayChip(rows[2])).toEqual({ text: 'Late · 14 min', tone: 'yellow' });
    expect(todayChip(rows[3])).toEqual({ text: '—', tone: null });
    expect(todayChip(rows[4])).toEqual({ text: 'Day off', tone: null });
    expect(todayChip(rows[5])).toEqual({ text: '—', tone: null });
  });
  it('writes the Login cell: active, none, deactivated', () => {
    expect(loginChip(rows[0])).toEqual({ text: 'Active', tone: null });
    expect(loginChip(rows[3])).toEqual({ text: 'No login', tone: 'neutral' });
    expect(loginChip(rows[5])).toEqual({ text: 'Deactivated', tone: 'neutral' });
  });
  it('counts the tiles from active people only', () => {
    const t = tiles(rows);
    expect(t.working).toBe(2); // Ritu on time + Kabita late
    expect(t.due).toBe(2);
    expect(t.late).toEqual({ n: 1, names: 'Kabita Lama' });
    expect(t.leave).toEqual({ n: 1, names: 'Dr. Bishal Karki' });
  });
  it('filters: deactivated hidden unless asked, search by name / email / phone digits, access, today', () => {
    expect(filterPeople(rows).map((r) => r.name)).not.toContain('Gone Person');
    expect(filterPeople(rows, { showInactive: true }).map((r) => r.name)).toContain('Gone Person');
    expect(filterPeople(rows, { q: 'kabita' }).map((r) => r.name)).toEqual(['Kabita Lama']);
    expect(filterPeople(rows, { q: 's@x.np' }).map((r) => r.name)).toEqual(['Suresh Bhandari']);
    expect(filterPeople(rows, { q: '98510-66120' }).map((r) => r.name)).toEqual(['Dr. Ritu Joshi', 'Kabita Lama']);
    expect(filterPeople(rows, { q: '98' })).toHaveLength(0); // two digits never match a phone
    expect(filterPeople(rows, { access: 'none' }).map((r) => r.name)).toEqual(['Ramesh Thapa']);
    expect(filterPeople(rows, { access: 'manager' }).map((r) => r.name)).toEqual(['Suresh Bhandari']);
    expect(filterPeople(rows, { today: 'working' }).map((r) => r.name)).toEqual(['Dr. Ritu Joshi', 'Kabita Lama']);
    expect(filterPeople(rows, { today: 'late' }).map((r) => r.name)).toEqual(['Kabita Lama']);
    expect(filterPeople(rows, { today: 'off' }).map((r) => r.name)).toEqual(['Suresh Bhandari']);
  });
  it('writes a CSV that quotes commas and quotes and never starts a cell with a formula character', () => {
    const csv = toCsv([P({ name: '=HYPERLINK("x")', title: 'a, b' })]);
    const [head, row] = csv.split('\n');
    expect(head).toBe('Name,Title,Access,Branch,Phone,Email,Login,Active');
    expect(row.startsWith('"\'=HYPERLINK(""x"")","a, b",Practitioner,Lalitpur')).toBe(true);
  });
  it('counts bookable practitioners on today\'s shift whose shift ends after 2 pm', () => {
    const t = tiles([P({ shift_end: '13:00:00' }), P({ name: 'B', shift_end: '17:00:00' }), P({ name: 'C', shift_end: '17:00:00', takes_bookings: false }), P({ name: 'D', shift_end: '17:00:00', state: 'on_leave' }), P({ name: 'E', shift_end: '17:00:00', state: 'absent' })]);
    expect(t.free).toEqual({ n: 1, names: 'B' });
  });

});

describe('actionError', () => {
  it('keeps the message of a known refusal code', () => expect(actionError({ code: 'HAS_BOOKINGS', message: 'Has bookings.' })).toBe('Has bookings.'));
  it('hides raw database text behind the fallback', () => {
    expect(actionError({ code: '57014', message: 'canceling statement due to statement timeout' })).toBe("Couldn't save. Try again.");
    expect(actionError({ code: 'ACTION_FAILED', message: 'The action failed.' }, 'Could not add.')).toBe('Could not add.');
  });
});
