import { describe, it, expect } from 'vitest';
import { countLine, greetingName, greetingWord, homeRole, numberLabel } from './homeCopy';

const noon = new Date('2026-11-21T04:30:00Z'); // 10:15 in Kathmandu
describe('homeCopy', () => {
  it('maps roles and greets by Kathmandu time', () => {
    expect(homeRole('admin_viewer')).toBe('owner');
    expect(greetingWord(noon)).toBe('Good morning');
    expect(greetingWord(new Date('2026-11-21T14:00:00Z'))).toBe('Good evening');
  });
  it('names the person', () => {
    expect(greetingName('Anita Karki', 'staff')).toBe('Anita');
    expect(greetingName('Dr. Anil Sharma', 'admin')).toBe('Dr. Sharma');
    expect(greetingName('Ritu Joshi', 'practitioner')).toBe('Dr. Joshi');
  });
  it('leaves out what failed to load', () => {
    expect(countLine({ role: 'front_desk', now: noon, counts: { patients_today: 14 }, needsCount: 4 })).toBe('Saturday 21 November · 14 patients today · 4 things need you');
    expect(countLine({ role: 'front_desk', now: noon, counts: null, needsCount: 1 })).toBe('Saturday 21 November · 1 thing needs you');
  });
  it('hides the number when there is nothing to measure', () => {
    expect(numberLabel('front_desk', { value: null, previous: null })).toBeNull();
    expect(numberLabel('front_desk', { value: 68, previous: 61 })).toEqual({ title: 'Handled by agents this week', value: '68%', delta: 'Up from 61%' });
  });
});

import { activitySentence } from './homeCopy';
describe('activitySentence', () => {
  it('uses the row fields only and falls back to the action label', () => {
    expect(activitySentence({ action: 'booking.set_status', inputs: { status: 'Confirmed' }, actor_agent: 'follow_up', actor_kind: 'agent' })).toEqual({ what: 'Marked a booking confirmed', who: 'Follow-up agent' });
    expect(activitySentence({ action: 'weird.thing', actor_kind: 'rule' })).toEqual({ what: 'Weird thing', who: 'Rule' });
  });
});

import { sinceLabel, shortClock } from './homeCopy';
describe('sinceLabel and shortClock', () => {
  it('names the default window and a stored last view', () => {
    const now = new Date('2026-11-28T05:00:00Z');
    expect(sinceLabel('2026-11-27T12:15:00Z', now)).toBe('Since 6:00 pm yesterday'); // 18:00 Kathmandu
    expect(sinceLabel('2026-11-28T03:00:00Z', now)).toBe('Since you last looked');
    expect(shortClock('15:00:00')).toBe('3:00');
    expect(shortClock('12:15:00')).toBe('12:15');
  });
});

import { agentLabel, dayWord, stamp } from './homeCopy';
describe('card copy helpers', () => {
  const now = new Date('2026-11-28T05:00:00Z');
  it('labels agents, days and stamps', () => {
    expect(agentLabel('follow_up')).toBe('Follow-up agent');
    expect(agentLabel('front_desk')).toBe('Front desk agent');
    expect(dayWord('2026-11-29', now)).toBe('tomorrow');
    expect(dayWord('2026-11-30', now)).toBe('on Monday 30 November');
    expect(stamp('2026-11-28T02:44:00Z', now)).toBe('8:29 am');
    expect(stamp('2026-11-27T16:00:00Z', now)).toMatch(/^Yesterday /);
  });
});

import { reasonLabel } from './homeCopy';
it('labels hand-off reasons and ignores unknown ones', () => { expect(reasonLabel('discount')).toBe('Discount request'); expect(reasonLabel('zzz')).toBeNull(); });

import { channelLabel } from './homeCopy';
it('names channels as the boards do', () => { expect(channelLabel('whatsapp')).toBe('WhatsApp'); expect(channelLabel('sms')).toBe('SMS'); });

import { attendanceBadge, dueText, notCheckedIn, teamRowFor } from './homeCopy';
describe('attendance (CMD-163)', () => {
  const at = '2026-11-21T02:40:00Z'; // 08:25 in Kathmandu
  it('badges follow the board: practitioners On time, other staff Checked in 8:25, late, not checked in, on leave', () => {
    expect(attendanceBadge({ state: 'on_time', person_kind: 'dentist', checked_in_at: at })).toEqual({ variant: 'green', label: 'On time' });
    expect(attendanceBadge({ state: 'on_time', person_kind: 'user', checked_in_at: at })).toEqual({ variant: 'neutral', label: 'Checked in 8:25' });
    expect(attendanceBadge({ state: 'late', person_kind: 'dentist', late_minutes: 20 })).toEqual({ variant: 'yellow', label: 'Running 20 min late' });
    expect(attendanceBadge({ state: 'not_checked_in', person_kind: 'user' })).toEqual({ variant: 'red', label: 'Not checked in' });
    expect(attendanceBadge({ state: 'on_leave' })).toEqual({ variant: 'neutral', label: 'On leave' });
    expect(attendanceBadge({ state: 'checked_in', checked_in_at: at })).toEqual({ variant: 'neutral', label: 'Checked in 8:25' });
  });
  it('no team row, a day off or a shift not due yet = no badge', () => {
    expect(attendanceBadge(undefined)).toBeNull();
    expect(attendanceBadge({ state: 'day_off' })).toBeNull();
    expect(attendanceBadge({ state: 'not_due_yet' })).toBeNull();
  });
  it('writes the due time and finds the people for the card and for the staff row', () => {
    expect(dueText({ shift_start: '08:30:00' })).toBe('due 8:30');
    expect(dueText(undefined)).toBeNull();
    const rows = [{ state: 'on_time', dentist_id: 'd1' }, { state: 'not_checked_in', user_id: 'u1' }];
    expect(notCheckedIn(rows)).toEqual([rows[1]]);
    expect(notCheckedIn(null)).toEqual([]);
    expect(teamRowFor(rows, { kind: 'dentist', id: 'd1' })).toBe(rows[0]);
    expect(teamRowFor(rows, { kind: 'user', id: 'u1' })).toBe(rows[1]);
    expect(teamRowFor(rows, { kind: 'user', id: 'nobody' })).toBeUndefined();
    expect(teamRowFor(null, { kind: 'user', id: 'u1' })).toBeUndefined();
  });
});
