import { describe, it, expect } from 'vitest';
import { dateRange, leaveDays, daysText, leftAfter, ofText, liveLine, initials, myRowTitle, yearFooter, decidedLine, isToday, bookedLine } from './leaveCopy';

describe('leaveCopy (boards TeamLeave, TeamLeaveRequest)', () => {
  it('writes date ranges as the boards do', () => {
    expect(dateRange('2026-12-07', '2026-12-09')).toBe('Mon 7 – Wed 9 Dec');
    expect(dateRange('2026-12-14', '2026-12-14')).toBe('Mon 14 Dec');
    expect(dateRange('2026-11-30', '2026-12-02')).toBe('Mon 30 Nov – Wed 2 Dec');
    expect(dateRange('2026-12-30', '2027-01-01')).toBe('Wed 30 Dec 2026 – Fri 1 Jan 2027');
  });
  it('counts calendar days inclusive and a half day as 0.5, like the database', () => {
    expect(leaveDays('2026-12-07', '2026-12-09')).toBe(3);
    expect(leaveDays('2026-12-07', '2026-12-07')).toBe(1);
    expect(leaveDays('2026-12-07', '2026-12-07', 'morning')).toBe(0.5);
    expect(leaveDays('2026-12-09', '2026-12-07')).toBe(0);
    expect(leaveDays(undefined, '2026-12-07')).toBe(0);
    expect(daysText(3)).toBe('3 days'); expect(daysText(1)).toBe('1 day'); expect(daysText(0.5)).toBe('half day');
  });
  it('shows "9 of 18 left after", and "over by" past the allowance', () => {
    expect(leftAfter(9, 18)).toBe('9 of 18 left after');
    expect(leftAfter(-2, 18)).toBe('over by 2 days');
    expect(leftAfter(-1, 18)).toBe('over by 1 day');
    expect(leftAfter(null, null)).toBeNull();
    expect(ofText(12, 18)).toBe('12 of 18'); expect(ofText('11.5', 12)).toBe('11.5 of 12');
  });
  it('builds the live line of the request form', () => {
    expect(liveLine({ days: 2, kind: 'annual', left: 12, allowance: 18, booked: 3 })).toBe('2 days. You will have 10 of 18 annual days left. 3 patients are booked with you then.');
    expect(liveLine({ days: 1, kind: 'sick', left: 10, allowance: 12, booked: 1 })).toBe('1 day. You will have 9 of 12 sick days left. 1 patient is booked with you then.');
    expect(liveLine({ days: 0.5, kind: 'unpaid', left: null, allowance: null, booked: 0 })).toBe('Half day.');
    expect(liveLine({ days: 3, kind: 'annual', left: 1, allowance: 18, booked: 0 })).toBe('3 days. That is 2 days more than you have left.');
    expect(liveLine({ days: 0, kind: 'annual' })).toBe('Pick the first and last day.');
    expect(liveLine({ days: 2, kind: 'annual', left: 12, allowance: 18, booked: 3 })).not.toMatch(/moves them/);
  });
  it('small helpers', () => {
    expect(initials('Kabita Lama')).toBe('KL'); expect(initials('Madonna')).toBe('M');
    expect(myRowTitle({ kind: 'annual', from_date: '2026-12-14', to_date: '2026-12-15', days: 2 })).toBe('Annual leave · Mon 14 – Tue 15 Dec (2 days)');
    expect(yearFooter({ year_start: '2026-07-17', annual_total: 18, sick_total: 12 })).toBe('The year runs from 17 Jul. 18 annual and 12 sick days a year, set in Settings › Team rules.');
    expect(decidedLine({ source: 'manager', decided_by_name: 'Suresh' })).toBe('Marked by Suresh');
    expect(decidedLine({ source: 'request', decided_by_name: 'Suresh' })).toBe('Approved by Suresh');
    expect(isToday({ status: 'approved', from_date: '2026-12-01', to_date: '2026-12-01' }, '2026-12-01')).toBe(true);
    expect(isToday({ status: 'pending', from_date: '2026-12-01', to_date: '2026-12-01' }, '2026-12-01')).toBe(false);
    expect(bookedLine(5)).toBe('5 patients booked'); expect(bookedLine(1)).toBe('1 patient booked'); expect(bookedLine(0)).toBeNull();
  });
});
