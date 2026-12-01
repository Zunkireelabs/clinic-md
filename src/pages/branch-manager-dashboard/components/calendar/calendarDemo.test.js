import { describe, it, expect } from 'vitest';
import { isDemoOn, withDemo, demoAgentsPaused } from './calendarDemo';

const data = { branchHours: { openTime: '10:00:00', closeTime: '20:00:00' }, chairs: [{ name: 'Chair 1' }], dentists: [{ id: 'a', name: 'A' }, { id: 'b', name: 'B' }, { id: 'c', name: 'C' }], bookings: [{ id: '1', status: 'Confirmed' }, { id: '2', status: 'Pending' }, { id: '3', status: 'Completed' }] };

describe('calendar demo data', () => {
  it('is off without the flag, in any environment shape', () => {
    expect(isDemoOn({})).toBe(false);
    expect(isDemoOn(undefined)).toBe(false);
    expect(isDemoOn({ VITE_CALENDAR_DEMO_DATA: 'false' })).toBe(false);
    expect(isDemoOn({ VITE_CALENDAR_DEMO_DATA: 'true' })).toBe(true);
  });
  it('the test build itself has the flag off (so prod without it is off)', () => { expect(isDemoOn()).toBe(false); });
  it('returns the very same object when off', () => { expect(withDemo(data, false)).toBe(data); expect(withDemo(data)).toBe(data); expect(withDemo(null, true)).toBeNull(); });
  it('when on, decorates without mutating the input', () => {
    const out = withDemo(data, true);
    expect(out).not.toBe(data);
    expect(data.dentists[0].chairHours).toBeUndefined();
    expect(out.dentists[0].chairHours).toBe('Chair 1 · 10:00–1:00');
    expect(out.dentists[1]).toMatchObject({ lateMinutes: 20, lunch: { from: '13:00', to: '13:30' } });
    expect(out.demo.late).toEqual({ name: 'B', minutes: 20, next: 2 });
    expect(out.bookings.filter(b => b.demoAgent).map(b => b.id)).toEqual(['1']);
  });
  it('paused flag only from the URL', () => { expect(demoAgentsPaused('?agents=paused')).toBe(true); expect(demoAgentsPaused('')).toBe(false); expect(withDemo(data, true, { agentsPaused: true }).demo.agentsPaused).toBe(true); });
});
