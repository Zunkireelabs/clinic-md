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
