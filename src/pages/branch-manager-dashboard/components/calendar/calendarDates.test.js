import { describe, it, expect } from 'vitest';
import { getDateRange } from './calendarDates';

// CMD-223: Retry must refetch the whole visible range (refreshCalendar uses this), not one day.
describe('getDateRange', () => {
  it('4day spans start..start+3 days', () => {
    expect(getDateRange('2026-12-01', '4day')).toEqual({ start: '2026-12-01', end: '2026-12-04' });
    expect(getDateRange('2026-12-29', '4day')).toEqual({ start: '2026-12-29', end: '2027-01-01' });
  });
  it('day view is one day', () => {
    expect(getDateRange('2026-12-01', 'day')).toEqual({ start: '2026-12-01', end: '2026-12-01' });
  });
});
