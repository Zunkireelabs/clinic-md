import { describe, it, expect } from 'vitest';
import { attentionCounts, minutesOver, statusLine, alertChip } from './calendarChrome';

const row = (o) => ({ id: 'x', date: '2026-12-01', status: 'Confirmed', start_time: '10:00:00', customer_name: 'A', dentist_id: 'd1', booking_dentists: [], ...o });
const now = (h, m) => new Date(2026, 11, 1, h, m);

describe('attentionCounts', () => {
  it('counts only today, picks the earliest as first', () => {
    const r = attentionCounts([
      row({ id: '1', dentist_id: null, customer_name: 'Late', start_time: '15:00:00' }),
      row({ id: '2', dentist_id: null, customer_name: 'Early', start_time: '13:00:00' }),
      row({ id: '3', dentist_id: null, date: '2026-12-02' }),
      row({ id: '4', status: 'Pending' }),
      row({ id: '5', dentist_id: null, status: 'Completed' }),
      row({ id: '6', dentist_id: null, booking_dentists: [{ dentist_id: 'd2' }] }),
    ], '2026-12-01');
    expect(r.unassigned).toEqual({ count: 2, first: { id: '2', name: 'Early', time: '13:00' } });
    expect(r.pending.count).toBe(1);
  });
  it('nothing: zero and null', () => {
    expect(attentionCounts([], '2026-12-01')).toEqual({ unassigned: { count: 0, first: null }, pending: { count: 0, first: null } });
  });
});

describe('minutesOver / statusLine', () => {
  const ip = { status: 'In-Progress', date: '2026-12-01', endTime: '11:00:00' };
  it('minutes past end for In-Progress today only', () => {
    expect(minutesOver(ip, now(11, 10))).toBe(10);
    expect(minutesOver(ip, now(10, 50))).toBe(0);
    expect(minutesOver({ ...ip, date: '2026-11-30' }, now(11, 10))).toBe(0);
    expect(minutesOver({ ...ip, status: 'Confirmed' }, now(11, 10))).toBe(0);
  });
  it('labels by status', () => {
    expect(statusLine({ status: 'Pending' }, now(9, 0)).label).toBe('Not confirmed');
    expect(statusLine({ status: 'Confirmed' }, now(9, 0)).label).toBe('Confirmed');
    expect(statusLine({ status: 'Confirmed', arrivedAt: '2026-12-01T04:00:00Z' }, now(9, 0)).label).toBe('Arrived');
    expect(statusLine(ip, now(11, 10)).label).toBe('In chair · 10 min over');
    expect(statusLine({ status: 'Completed' }, now(9, 0)).label).toBe('Done');
  });
});

describe('alertChip', () => {
  it('null when none', () => { expect(alertChip([])).toBeNull(); expect(alertChip(undefined)).toBeNull(); });
  it('most severe wins, truncates, counts the rest', () => {
    const c = alertChip([{ text: 'Left handed', severity: 'note' }, { text: 'Allergy: penicillin and more', severity: 'danger' }]);
    expect(c).toMatchObject({ label: 'Allergy: penicill…', tone: 'red', more: 1, full: 'Allergy: penicillin and more' });
  });
  it('a note alone is neutral', () => { expect(alertChip([{ text: 'x', severity: 'note' }]).tone).toBe('neutral'); });
});

import { calendarViewState, time12 } from './calendarChrome';
describe('calendarViewState', () => {
  it('error only when there is no data to show', () => {
    expect(calendarViewState({ error: 'boom', calendarData: null })).toBe('error');
    expect(calendarViewState({ error: 'boom', calendarData: { bookings: [{}] } })).toBe('ready');
  });
  it('loading without data, empty with no bookings, ready otherwise', () => {
    expect(calendarViewState({ error: null, calendarData: null })).toBe('loading');
    expect(calendarViewState({ error: null, calendarData: { bookings: [] } })).toBe('empty');
    expect(calendarViewState({ error: null, calendarData: { bookings: [{ id: 1 }] } })).toBe('ready');
  });
});
describe('time12', () => {
  it('formats', () => { expect(time12('13:00:00')).toBe('1:00 pm'); expect(time12('00:05')).toBe('12:05 am'); expect(time12(null)).toBe(''); });
});
