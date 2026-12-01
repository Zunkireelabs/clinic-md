import { describe, it, expect, vi } from 'vitest';
vi.mock('lib/supabase', () => ({ supabase: {}, supabaseCustomer: {}, supabasePlatform: {} }));
const { groupPatientAlerts } = await import('./api');

describe('groupPatientAlerts', () => {
  it('groups by customer, trims, defaults severity, drops blank text', () => {
    expect(groupPatientAlerts([
      { customer_id: 'c1', text: ' Penicillin ', severity: 'danger', type: 'allergy' },
      { customer_id: 'c1', text: 'Left handed', severity: null, type: 'other' },
      { customer_id: 'c2', text: '   ', severity: 'note' },
    ])).toEqual({ c1: [{ text: 'Penicillin', severity: 'danger', type: 'allergy' }, { text: 'Left handed', severity: 'note', type: 'other' }] });
  });
  it('no rows: empty', () => { expect(groupPatientAlerts(undefined)).toEqual({}); });
});
