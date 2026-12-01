import { describe, it, expect } from 'vitest';
import { canMarkPresent, checkedInText, dayCsv, dayTitle, inWindow, monthCell, monthRange, shiftMonth, statusChip, workingDaysSoFar, attErr, lateLabel } from './attendanceCopy';

const at = (hh, mm) => new Date(Date.UTC(2026, 10, 24, hh, mm) - (5 * 60 + 45) * 60000).toISOString(); // Kathmandu clock time on 24 Nov 2026

describe('attendanceCopy', () => {
  it('the edit window is today and the 7 days before, not tomorrow, not 8 days ago', () => {
    expect(inWindow('2026-11-24', '2026-11-24')).toBe(true);
    expect(inWindow('2026-11-17', '2026-11-24')).toBe(true);
    expect(inWindow('2026-11-16', '2026-11-24')).toBe(false);
    expect(inWindow('2026-11-25', '2026-11-24')).toBe(false);
  });
  it('titles the day: "Today, Tue 24 Nov" or the full date', () => {
    expect(dayTitle('2026-11-24', '2026-11-24')).toBe('Today, Tue 24 Nov');
    expect(dayTitle('2026-11-23', '2026-11-24')).toBe('Mon 23 Nov 2026');
  });
  it('reads how someone checked in: desk PIN, phone, marked by a manager, an old row with no source, nobody', () => {
    expect(checkedInText({ checked_in_at: at(8, 52), source: 'desk_pin' })).toBe('8:52 am · desk PIN');
    expect(checkedInText({ checked_in_at: at(10, 14), source: 'phone' })).toBe('10:14 am · phone');
    expect(checkedInText({ checked_in_at: at(9, 1), source: 'manager', marked_by_name: 'Suresh' })).toBe('9:01 am · marked by Suresh');
    expect(checkedInText({ checked_in_at: at(13, 5) })).toBe('1:05 pm');
    expect(checkedInText({})).toBe('—');
  });
  it('chips follow team_day states', () => {
    expect(statusChip({ state: 'on_time' })).toEqual({ variant: 'green', label: 'In' });
    expect(statusChip({ state: 'late', late_minutes: 14 })).toEqual({ variant: 'yellow', label: 'Late 14 min' });
    expect(statusChip({ state: 'on_leave', leave_kind: 'sick', leave_part: 'full' }).label).toBe('Sick leave');
    expect(statusChip({ state: 'on_leave', leave_kind: 'annual', leave_part: 'morning' }).label).toBe('Annual leave (morning)');
    expect(statusChip({ state: 'day_off' }).label).toBe('Day off');
    expect(statusChip({ state: 'not_checked_in' })).toEqual({ variant: 'red', label: 'Not checked in' });
    expect(statusChip({ state: 'not_due_yet', shift_start: '10:00:00' }).label).toBe('Due 10:00 am');
  });
  it('only people who are not in and not on leave can be marked present', () => {
    expect(['on_time', 'late', 'checked_in', 'on_leave'].some((s) => canMarkPresent({ state: s }))).toBe(false);
    expect(['not_checked_in', 'not_due_yet', 'day_off', 'absent'].every((s) => canMarkPresent({ state: s }))).toBe(true);
  });
  it('exports the loaded rows as CSV, quoting commas and quotes', () => {
    const csv = dayCsv([{ name: 'Rai, Sanjay', branch_id: 'b1', state: 'on_time', note: 'said "hi"', shift_start: '09:00:00', shift_end: '17:00:00' }], () => 'Lalitpur');
    expect(csv.split('\n')).toEqual(['Person,Branch,Shift,Checked in,Checked out,Status,Note', '"Rai, Sanjay",Lalitpur,9:00 am – 5:00 pm,—,—,In,"said ""hi"""']);
  });
  it('month cells: P, P late, L, S, A (past only), day off, nothing for a day to come', () => {
    const today = '2026-11-24';
    expect(monthCell({ state: 'on_time', day: '2026-11-20' }, today)).toMatchObject({ text: 'P', late: false });
    expect(monthCell({ state: 'late', day: '2026-11-20' }, today)).toMatchObject({ text: 'P', late: true });
    expect(monthCell({ state: 'on_leave', leave_kind: 'annual', day: '2026-11-20' }, today).text).toBe('L');
    expect(monthCell({ state: 'on_leave', leave_kind: 'sick', day: '2026-11-20' }, today).text).toBe('S');
    expect(monthCell({ state: 'not_checked_in', day: '2026-11-20' }, today).text).toBe('A');
    expect(monthCell({ state: 'not_checked_in', day: '2026-11-24' }, today)).toBeNull();
    expect(monthCell({ state: 'not_due_yet', day: '2026-11-26' }, today)).toBeNull();
    expect(monthCell({ state: 'day_off', day: '2026-11-21' }, today).text).toBe('·');
    expect(monthCell(undefined, today)).toBeNull();
  });
  it('counts the working days so far from has_shift', () => {
    const rows = [{ day: '2026-11-20', has_shift: true }, { day: '2026-11-20', has_shift: true }, { day: '2026-11-21', has_shift: false }, { day: '2026-11-22', has_shift: true }, { day: '2026-11-30', has_shift: true }];
    expect(workingDaysSoFar(rows, '2026-11-24')).toBe(2);
  });
  it('month ranges: the whole calendar month, and stepping across a year', () => {
    expect(monthRange('2026-02-14')).toEqual({ from: '2026-02-01', to: '2026-02-28' });
    expect(shiftMonth('2026-12-01', 1)).toBe('2027-01-01');
    expect(shiftMonth('2026-01-01', -1)).toBe('2025-12-01');
  });
  it('error text: known codes get plain sentences, the rest keeps the server message', () => {
    expect(attErr({ code: 'OUT_OF_WINDOW' })).toMatch(/past 7 days/);
    expect(attErr({ code: 'X', message: 'boom' })).toBe('boom');
    expect(attErr(null)).toMatch(/Nothing was changed/);
  });
});

describe('lateLabel', () => {
  it('shows minutes up to 59, then hours and minutes', () => {
    expect(lateLabel(45)).toBe('Late 45 min'); expect(lateLabel(59)).toBe('Late 59 min');
    expect(lateLabel(60)).toBe('Late 1 h'); expect(lateLabel(296)).toBe('Late 4 h 56 min');
  });
});
