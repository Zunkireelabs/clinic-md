import { describe, it, expect } from 'vitest';
import { countLine, greetingName, greetingWord, homeRole, numberLabel, setupSteps } from './homeCopy';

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
    expect(r[0].text).toBe('Lalitpur · 9:00 to 6:00');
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
