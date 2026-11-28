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
    expect(activitySentence({ action: 'booking.set_status', inputs: { status: 'Confirmed' }, actor_agent: 'follow_up', actor_kind: 'agent' })).toEqual({ what: 'Marked a booking confirmed', who: 'Follow up agent' });
    expect(activitySentence({ action: 'weird.thing', actor_kind: 'rule' })).toEqual({ what: 'Weird thing', who: 'Rule' });
  });
});
