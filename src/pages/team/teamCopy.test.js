import { describe, it, expect } from 'vitest';
import { addDays, weekStart, weekLabel, dayLabel, shortRange, clock12, groupWeek, cellView, currentPattern, roleLabel, initials } from './teamCopy';

describe('dates', () => {
  it('finds the Sunday and labels the week like the board', () => {
    expect(weekStart('2026-11-24')).toBe('2026-11-22'); expect(weekStart('2026-11-22')).toBe('2026-11-22');
    expect(weekLabel('2026-11-22')).toBe('22 – 28 Nov 2026'); expect(weekLabel('2026-11-29')).toBe('29 Nov – 5 Dec 2026');
    expect(weekLabel('2026-12-27')).toBe('27 Dec 2026 – 2 Jan 2027');
    expect(addDays('2026-12-30', 3)).toBe('2027-01-02'); expect(dayLabel('2026-11-24')).toBe('Tue 24');
  });
  it('writes hours as 9–5, 10–6:30 and 12-hour clocks in sentences', () => {
    expect(shortRange('09:00:00', '17:00:00')).toBe('9 am–5 pm'); expect(shortRange('10:00:00', '18:30:00')).toBe('10 am–6:30 pm'); expect(shortRange('00:00:00', '12:00:00')).toBe('12 am–12 pm');
    expect(clock12('13:30:00')).toBe('1:30 pm'); expect(clock12('00:05:00')).toBe('12:05 am');
  });
});

describe('week grid', () => {
  const row = (o) => ({ day: '2026-11-22', branch_id: 'b1', person_kind: 'user', user_id: 'u', dentist_id: null, name: 'A', role: 'staff', position: null, shift_start: null, shift_end: null, shift_source: null, override_kind: null, reason: null, is_me: false, ...o });
  it('groups rows per person and puts practitioners first, then owner, manager, front desk', () => {
    const rows = [row({ user_id: 'f', name: 'Anita', role: 'staff' }), row({ user_id: 'm', name: 'Suresh', role: 'manager' }), row({ user_id: null, dentist_id: 'd', person_kind: 'dentist', name: 'Dr. Ritu', role: 'practitioner', position: 'dentist' }),
      row({ user_id: 'm', name: 'Suresh', role: 'manager', day: '2026-11-23' })];
    const g = groupWeek(rows);
    expect(g.map((p) => p.name)).toEqual(['Dr. Ritu', 'Suresh', 'Anita']); expect(g[1].cells).toHaveLength(2); expect(g[0].label).toBe('Dentist'); expect(g[2].label).toBe('Front desk');
  });
  it('reads each cell: pattern, changed, extra, off, and no shift', () => {
    expect(cellView({ start: '09:00:00', end: '17:00:00', source: 'pattern' })).toEqual({ text: '9 am–5 pm', sub: null, tone: 'pattern' });
    expect(cellView({ start: '09:00:00', end: '13:00:00', source: 'override', kind: 'hours' }).tone).toBe('changed');
    expect(cellView({ start: '10:00:00', end: '14:00:00', source: 'override', kind: 'extra' }).sub).toBe('extra day');
    expect(cellView({ start: null, source: 'override', kind: 'off' }).tone).toBe('off-changed');
    expect(cellView({ start: null, source: null })).toEqual({ text: '—', sub: null, tone: 'off' });
  });
  it('labels people and makes initials without the Dr. prefix', () => {
    expect(roleLabel({ person_kind: 'user', role: 'admin' })).toBe('Owner'); expect(initials('Dr. Ritu Joshi')).toBe('RJ');
  });
});

describe('currentPattern', () => {
  const r = (o) => ({ weekday: 0, start_time: '09:00:00', end_time: '17:00:00', break_start: null, break_end: null, every_n_weeks: 1, applies_from: '2026-11-01', applies_to: null, ...o });
  it('takes the version in force today, not a closed one', () => {
    const p = currentPattern([r({ applies_to: '2026-11-14', start_time: '08:00:00' }), r({ applies_from: '2026-11-15' }), r({ weekday: 1, applies_from: '2026-11-15', break_start: '13:00:00', break_end: '13:30:00' })], '2026-11-29');
    expect(p.appliesFrom).toBe('2026-11-15'); expect(p.days.map((d) => d.weekday)).toEqual([0, 1]); expect(p.days[1].break_start).toBe('13:00'); expect(p.days[0].start).toBe('09:00');
  });
  it('falls back to the soonest future version, and to nothing', () => {
    expect(currentPattern([r({ applies_from: '2026-12-20' }), r({ applies_from: '2026-12-06' })], '2026-11-29').appliesFrom).toBe('2026-12-06');
    expect(currentPattern([], '2026-11-29')).toEqual({ days: [], everyN: 1, appliesFrom: null });
  });
});
