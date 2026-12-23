import { describe, it, expect, vi, beforeEach } from 'vitest';

// Pins what the patients-list reads send to the migration-040 functions and how they shape the result.
const rpc = vi.fn();
vi.mock('lib/supabase', () => ({ supabase: { rpc: (...a) => rpc(...a) }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
const api = await import('./api');

beforeEach(() => { rpc.mockReset(); vi.spyOn(console, 'error').mockImplementation(() => {}); });

describe('patients list reads', () => {
  it('fetchPatientList maps the options to the RPC arguments and returns rows + total', async () => {
    rpc.mockResolvedValue({ data: [{ id: 'a', total_count: '7' }, { id: 'b', total_count: '7' }], error: null });
    const r = await api.fetchPatientList({ view: 'owes', q: 'sita', sort: 'balance', dir: 'desc', limit: 25, offset: 50 });
    expect(rpc).toHaveBeenCalledWith('patient_list', {
      p_branch: null, p_view: 'owes', p_q: 'sita', p_practitioner: null, p_treatment: null, p_last_visit: null,
      p_sort: 'balance', p_dir: 'desc', p_limit: 25, p_offset: 50, p_archived: false,
    });
    expect(r).toEqual({ data: { rows: [{ id: 'a', total_count: '7' }, { id: 'b', total_count: '7' }], total: 7 }, error: null });
  });
  it('fetchPatientList on an empty page has total 0, and returns the error (e.g. 42501) instead of throwing', async () => {
    rpc.mockResolvedValueOnce({ data: [], error: null });
    expect((await api.fetchPatientList()).data).toEqual({ rows: [], total: 0 });
    const err = { code: '42501', message: 'money is not available to your role' };
    rpc.mockResolvedValueOnce({ data: null, error: err });
    expect(await api.fetchPatientList({ view: 'owes' })).toEqual({ data: null, error: err });
  });
  it('fetchPatientViewCounts returns the single row', async () => {
    rpc.mockResolvedValue({ data: [{ all: 3, owes: null }], error: null });
    expect(await api.fetchPatientViewCounts({ branchId: 'b1', q: 'x' })).toEqual({ data: { all: 3, owes: null }, error: null });
    expect(rpc).toHaveBeenCalledWith('patient_view_counts', { p_branch: 'b1', p_q: 'x' });
  });
  it('duplicates, merge preview and practitioner today call their RPCs', async () => {
    rpc.mockResolvedValue({ data: null, error: null });
    expect((await api.fetchPatientDuplicatePairs()).data).toEqual([]);
    expect((await api.fetchPractitionerToday()).data).toEqual([]);
    await api.fetchPatientMergePreview('k', 'd');
    expect(rpc).toHaveBeenCalledWith('patient_duplicate_pairs');
    expect(rpc).toHaveBeenCalledWith('practitioner_today');
    expect(rpc).toHaveBeenCalledWith('patient_merge_preview', { p_keep: 'k', p_drop: 'd' });
  });
});
