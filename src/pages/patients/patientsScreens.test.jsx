import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
let role = 'staff';
vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ profile: { id: 'u1', role } }) }));
vi.mock('../../contexts/BranchContext', () => ({ useBranch: () => ({ branchId: 'b1', branchName: 'Lalitpur', isOverall: false }) }));
vi.mock('../../contexts/OrgContext', () => ({ useOrg: () => ({ orgName: 'Bright Smile' }) }));
const { default: PatientsPage, Row } = await import('./PatientsPage');

const page = () => renderToStaticMarkup(<MemoryRouter><PatientsPage /></MemoryRouter>);
const row = (r, money) => renderToStaticMarkup(<MemoryRouter><table><tbody><Row r={r} orgSlug="bright-smile" money={money} /></tbody></table></MemoryRouter>);
const suman = { id: 'c1', patient_no: 1287, full_name: 'Suman Khadka', phone: '98510 23456', date_of_birth: '1985-05-10', gender: 'male', family_label: 'Khadka family',
  next_visit: '2026-12-01', next_visit_today: true, next_visit_time: '12:15:00', last_visit: '2026-11-03', practitioner_name: 'Dr. Ritu Joshi', balance: 1500,
  alerts: [{ text: 'Allergy: penicillin', severity: 'danger', confirmed: true }], unconfirmed_alerts: 1 };

describe('Patients list (first paint)', () => {
  it('staff: title, branch, search and the view tabs (counts are empty until the data arrives)', () => {
    role = 'staff';
    const out = page();
    for (const t of ['Patients', 'Lalitpur', 'Patient views']) expect(out).toContain(t);
    for (const t of ['Today', 'Upcoming', 'Needs attention', 'Lapsed 6+ months', 'New this month']) expect(out).toContain(t);
  });
  it('practitioner: their own tabs and subtitle', () => {
    role = 'practitioner';
    const out = page();
    for (const t of ['My patients', 'All patients', 'Alerts to confirm', 'Patients you have treated or are booked with']) expect(out).toContain(t);
    expect(out).not.toContain('Needs attention');
  });
});

describe('Patients list row', () => {
  it('shows name, P-number, Today chip, balance and alert chips; links to the record', () => {
    const out = row(suman, true);
    for (const t of ['Suman Khadka', 'P-01287', 'Khadka family', 'Today', '12:15 pm', '3 Nov', 'Dr. Ritu Joshi', 'NPR 1,500 due', 'Allergy: penicillin', '1 to confirm', '/bright-smile/patients/c1']) expect(out).toContain(t);
  });
  it('without money access there is no balance cell, even if a value arrives', () => {
    expect(row(suman, false)).not.toContain('NPR 1,500');
  });
  it('a patient with nothing booked or flagged shows dashes and no Today chip', () => {
    const out = row({ id: 'c2', patient_no: 5, full_name: 'Anjali Karki', alerts: [], unconfirmed_alerts: 0 }, true);
    expect(out).toContain('Anjali Karki'); expect(out).not.toContain('Today'); expect(out).toContain('—');
  });
  it('a selected row is marked selected (the preview panel is open for it)', () => {
    const out = renderToStaticMarkup(<MemoryRouter><table><tbody><Row r={suman} orgSlug="bright-smile" money selected onSelect={() => {}} /></tbody></table></MemoryRouter>);
    expect(out).toContain('aria-selected="true"');
    expect(row(suman, true)).not.toContain('aria-selected');
  });
});
