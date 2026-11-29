import { describe, it, expect, vi, beforeEach } from 'vitest';

// The Home reads run in the database (migration-025). Here the RPC is mocked: these tests pin down the argument mapping (All branches and "no branch" become NULL,
// a branch id passes through, the previous view passes as p_since) and the { data, error } result shape, which never throws.
const rpc = vi.fn();
vi.mock('lib/supabase', () => ({ supabase: { rpc: (...a) => rpc(...a) }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));

const home = await import('./homeApi');
const { OVERALL_BRANCH_ID } = await import('./api');
const BRANCH = '00000000-0000-0000-0000-000000000101';

beforeEach(() => { rpc.mockReset(); });

const READS = [
  ['getHomeCounts', 'home_counts'], ['getHomeNumber', 'home_number'], ['getHomeNeedsYou', 'home_needs_you'],
  ['getHomeToday', 'home_today'], ['getHomeAgentsStatus', 'home_agents_status'],
];

describe('getTeamDay', () => {
  it('calls team_day with the branch (All branches = NULL) and the date', async () => {
    rpc.mockResolvedValue({ data: [], error: null });
    await home.getTeamDay(BRANCH);
    await home.getTeamDay(OVERALL_BRANCH_ID, '2026-11-29');
    expect(rpc.mock.calls).toEqual([['team_day', { p_branch: BRANCH, p_date: null }], ['team_day', { p_branch: null, p_date: '2026-11-29' }]]);
  });
  it('never throws: a refused call comes back as { data: null, error }', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: '42501', message: 'home: that branch is outside your scope' } });
    expect(await home.getTeamDay(BRANCH)).toEqual({ data: null, error: { code: '42501', message: 'home: that branch is outside your scope' } });
  });
});

describe('branch argument', () => {
  it.each(READS)('%s calls %s with the branch id as p_branch', async (fn, rpcName) => {
    rpc.mockResolvedValue({ data: { ok: 1 }, error: null });
    const res = await home[fn](BRANCH);
    expect(rpc).toHaveBeenCalledWith(rpcName, { p_branch: BRANCH });
    expect(res).toEqual({ data: { ok: 1 }, error: null });
  });

  it.each(READS)('%s maps All branches (the sentinel), undefined and null to p_branch NULL', async (fn, rpcName) => {
    rpc.mockResolvedValue({ data: [], error: null });
    for (const v of [OVERALL_BRANCH_ID, undefined, null, '']) await home[fn](v);
    expect(rpc.mock.calls.every(([name, args]) => name === rpcName && args.p_branch === null)).toBe(true);
    expect(rpc).toHaveBeenCalledTimes(4);
  });

  it('never turns the All branches sentinel into a default branch id', async () => {
    rpc.mockResolvedValue({ data: {}, error: null });
    await home.getHomeCounts(OVERALL_BRANCH_ID);
    expect(rpc.mock.calls[0][1].p_branch).toBeNull();
  });
});

describe('Done by agents and the last view', () => {
  it('passes the previous view as p_since (NULL when there is none)', async () => {
    rpc.mockResolvedValue({ data: { since: 'x', rows: [] }, error: null });
    await home.getHomeDoneByAgents(BRANCH, '2026-11-27T10:00:00+00:00');
    await home.getHomeDoneByAgents(OVERALL_BRANCH_ID);
    expect(rpc).toHaveBeenNthCalledWith(1, 'home_done_by_agents', { p_branch: BRANCH, p_since: '2026-11-27T10:00:00+00:00' });
    expect(rpc).toHaveBeenNthCalledWith(2, 'home_done_by_agents', { p_branch: null, p_since: null });
  });

  it('homeMarkSeen takes no arguments and returns the previous view', async () => {
    rpc.mockResolvedValue({ data: '2026-11-26T09:00:00+00:00', error: null });
    expect(await home.homeMarkSeen()).toEqual({ data: '2026-11-26T09:00:00+00:00', error: null });
    expect(rpc).toHaveBeenCalledWith('home_mark_seen', {});
  });

  it('returns null data (not undefined) for the first view', async () => {
    rpc.mockResolvedValue({ data: null, error: null });
    expect(await home.homeMarkSeen()).toEqual({ data: null, error: null });
  });
});

describe('Setup checklist', () => {
  it('getHomeSetup calls home_setup with no arguments (clinic-level: no branch)', async () => {
    rpc.mockResolvedValue({ data: { steps: [], done: 0, total: 5 }, error: null });
    expect(await home.getHomeSetup(BRANCH)).toEqual({ data: { steps: [], done: 0, total: 5 }, error: null });
    expect(rpc).toHaveBeenCalledWith('home_setup', {});
  });
});

describe('errors', () => {
  it('maps a database error to { code, message } and data null', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: '42501', message: 'home: that branch is outside your scope' } });
    expect(await home.getHomeToday(BRANCH)).toEqual({ data: null, error: { code: '42501', message: 'home: that branch is outside your scope' } });
  });

  it('gives a default code and message when the error has none', async () => {
    rpc.mockResolvedValue({ data: null, error: {} });
    const res = await home.getHomeNumber(BRANCH);
    expect(res.data).toBeNull();
    expect(res.error.code).toBe('HOME_FAILED');
    expect(res.error.message).toMatch(/could not load/i);
  });

  it.each([...READS.map(([fn]) => fn), 'getHomeDoneByAgents', 'homeMarkSeen', 'getHomeSetup'])('%s never throws, even when the call itself throws', async (fn) => {
    rpc.mockRejectedValue(new Error('network down'));
    const res = await home[fn](BRANCH);
    expect(res).toEqual({ data: null, error: { code: 'HOME_FAILED', message: 'network down' } });
  });
});
