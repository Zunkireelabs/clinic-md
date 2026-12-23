import { describe, it, expect } from 'vitest';
import { autonomyCopy, countLine, greetingName, greetingWord, homeRole, numberLabel, pausedAtLabel, blockedReason, notConfirmedSub, whyLine, tomorrowLine, setupSteps } from './homeCopy';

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

import { activitySentence, groupActivity, groupSentence } from './homeCopy';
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
    expect(attendanceBadge({ state: 'late', person_kind: 'dentist', late_minutes: 296 }).label).toBe('Running 4 h 56 min late');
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

describe('setupSteps (Setup checklist, CMD-162)', () => {
  const step = (key, done, detail) => ({ key, done, detail });
  const fresh = { done: 0, total: 5, steps: [
    step('hours', false, { branches: [{ name: 'Lalitpur', open: null, close: null }] }), step('services', false, { count: 0 }), step('team', false, { people: 1, dentists: 0, linked: 0 }),
    step('channels', false, { channels: [] }), step('reminders', false, { agent_on: false, playbooks: [] })] };
  it('keeps the board order and only the five steps that have a feature (no pack, brain or import)', () => {
    expect(setupSteps(fresh).map((r) => r.key)).toEqual(['hours', 'services', 'team', 'channels', 'reminders']);
    expect(setupSteps(null)).toEqual([]);
  });
  it('writes the board sentences for the undone channels and reminders rows', () => {
    const r = setupSteps(fresh);
    expect(r[3].text).toBe('SMS sender and WhatsApp, so agents can message patients');
    expect(r[4].text).toBe('Starts at level 1: you approve each message at first');
    expect(r.every((x) => !x.done)).toBe(true);
  });
  it('builds the done sentences from the data only', () => {
    const r = setupSteps({ done: 4, total: 5, steps: [
      step('hours', true, { branches: [{ name: 'Lalitpur', open: '09:00', close: '18:00' }] }), step('services', true, { count: 42 }), step('team', true, { people: 5, dentists: 3, linked: 3 }),
      step('channels', true, { channels: ['sms', 'whatsapp'] }), step('reminders', false, { agent_on: false, playbooks: [] })] });
    expect(r[0].text).toBe('Lalitpur · 9 am to 6 pm');
    expect(r[1].text).toBe('42 services');
    expect(r[2].text).toBe('5 people · 3 dentists linked to their logins');
    expect(r[3].text).toBe('SMS, WhatsApp');
    expect(r.map((x) => x.done)).toEqual([true, true, true, true, false]);
  });
  it('says which branch still needs hours, and singulars', () => {
    const r = setupSteps({ steps: [step('hours', false, { branches: [{ name: 'A', open: '09:00', close: '18:00' }, { name: 'B', open: null, close: null }] }),
      step('services', true, { count: 1 }), step('team', true, { people: 2, dentists: 1, linked: 1 })] });
    expect(r[0].text).toBe('Add opening hours for B');
    expect(r[1].text).toBe('1 service');
    expect(r[2].text).toBe('2 people · 1 dentist linked to their login');
  });
});

it('says when agents paused, in Kathmandu time', () => {
  const now = new Date('2026-11-21T06:00:00Z');
  expect(pausedAtLabel('2026-11-21T03:25:00Z', now)).toBe('Paused at 9:10 am');
  expect(pausedAtLabel('2026-11-20T15:55:00Z', now)).toBe('Paused yesterday at 9:40 pm');
  expect(pausedAtLabel('2026-11-18T03:25:00Z', now)).toBe('Paused 18 Nov at 9:10 am');
});
it('blocks only on the proven consent code', () => {
  expect(blockedReason('NO_CONSENT', 'whatsapp')).toBe('no consent for WhatsApp');
  expect(blockedReason('NO_CONSENT')).toBe('no consent for this channel');
  expect(blockedReason('ITEM_EXPIRED', 'sms')).toBeNull();
});

it('writes the Why line from the facts and leaves out a missing part', () => {
  expect(whyLine({ last_visit: '2026-05-18', has_upcoming: false, channel: 'whatsapp', consent: 'agreed' })).toBe('Why: last visit 18 May · no upcoming booking · messages allowed on WhatsApp.');
  expect(whyLine({ last_visit: null, has_upcoming: true, channel: 'sms', consent: 'stopped' })).toBeNull();
  expect(whyLine({ last_visit: '2026-05-18', has_upcoming: true, channel: null, consent: null })).toBe('Why: last visit 18 May.');
  expect(whyLine(null)).toBeNull();
});
it('says what tomorrow holds for a practitioner', () => {
  expect(tomorrowLine(6, '10:00:00')).toBe('Tomorrow you have 6 patients, the first at 10:00.');
  expect(tomorrowLine(1, null)).toBe('Tomorrow you have 1 patient.');
  expect(tomorrowLine(0, null)).toBeNull();
});
it('says "reminded twice" only when something is not confirmed', () => {
  expect(notConfirmedSub(3)).toBe('reminded twice');
  expect(notConfirmedSub(0)).toBeUndefined();
});

describe('autonomyCopy (CMD-164)', () => {
  it('writes the board sentences from the numbers', () => {
    const c = autonomyCopy({ key: 'day_before_reminder', name: 'Day-before reminder', from: 1, to: 2, approved: 42, total: 44 });
    expect(c.chip).toBe('Reminders playbook · level 1'); expect(c.window).toBe('Last 4 weeks');
    expect(c.title).toBe('Reminders are ready to send without approval');
    expect(c.body).toBe('42 of the last 44 reminders were approved unchanged. At level 2 they send on the fixed template without asking. You can move back to level 1 at any time.');
    expect(c.moveLabel).toBe('Move to level 2'); expect(c.movedToast).toBe('Moved to level 2');
  });
  it('names other playbooks after themselves', () => {
    expect(autonomyCopy({ key: 'booking_confirmation', from: 1, to: 2, approved: 30, total: 30 }).title).toBe('Confirmations are ready to send without approval');
    expect(autonomyCopy({ key: 'x', name: 'Review request', from: 1, to: 2, approved: 30, total: 30 }).title).toBe('Review request drafts are ready to send without approval');
  });
});

describe('groupActivity', () => {
  const r = (action, id, extra = {}) => ({ action, action_id: id, actor_agent: 'follow_up', actor_kind: 'agent', inputs: {}, ...extra });
  it('groups by action and agent, newest first, singles stay as they were', () => {
    const g = groupActivity([r('message.send', 1), r('booking.reschedule', 2), r('message.send', 3), r('message.send', 4, { actor_agent: 'front_desk' })]);
    expect(g.map((x) => x.count)).toEqual([2, 1, 1]);
    expect(groupSentence(g[0])).toEqual({ what: 'Sent 2 messages', who: 'Follow-up agent' });
    expect(groupSentence(g[1])).toEqual(activitySentence(r('booking.reschedule', 2)));
  });
  it('same status reads as one status, mixed as a change; unknown actions get a count', () => {
    const c = (id, st) => r('booking.set_status', id, { inputs: { status: st } });
    expect(groupSentence(groupActivity([c(1, 'Confirmed'), c(2, 'Confirmed')])[0]).what).toBe('Marked 2 bookings confirmed');
    expect(groupSentence(groupActivity([c(1, 'Confirmed'), c(2, 'Cancelled')])[0]).what).toBe('Changed the status of 2 bookings');
    expect(groupSentence(groupActivity([r('weird.thing', 1), r('weird.thing', 2)])[0]).what).toBe('Weird thing ×2');
  });
  it('shows a floor when the read hit its cap', () => {
    const rows = Array.from({ length: 50 }, (_, i) => r('message.send', i));
    expect(groupSentence(groupActivity(rows)[0]).what).toBe('Sent 50+ messages');
  });
});
