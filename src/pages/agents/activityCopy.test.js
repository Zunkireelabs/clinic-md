import { describe, it, expect } from 'vitest';
import { dayHeading, timeOnly, agentColumn, whatHappened, howParts, outcomeOf, groupByDay, summaryLine } from './activityCopy';

const now = new Date('2026-11-29T06:00:00Z'); // 11:45 in Kathmandu
describe('activityCopy', () => {
  it('names the day by Kathmandu date and shows the time', () => {
    expect(dayHeading('2026-11-29T03:25:00Z', now)).toBe('Today');
    expect(dayHeading('2026-11-28T15:55:00Z', now)).toBe('Yesterday');
    expect(dayHeading('2026-11-20T03:25:00Z', now)).toBe('20 Nov');
    expect(timeOnly('2026-11-29T03:25:00Z')).toBe('9:10 am');
  });
  it('writes the agent column and the sentence with the patient', () => {
    expect(agentColumn({ actor_kind: 'agent', actor_agent: 'follow_up' })).toBe('Follow-up');
    expect(agentColumn({ actor_kind: 'rule', actor_agent: null })).toBe('Rule');
    expect(agentColumn({ actor_kind: 'system' })).toBe('System');
    expect(whatHappened({ action: 'booking.set_status', inputs: { status: 'Confirmed' }, actor_kind: 'rule', patient_name: 'Rajan Shakya' })).toBe('Marked a booking confirmed · Rajan Shakya');
  });
  it('lists only the how-parts the row has', () => {
    expect(howParts({ ok: true, actor_kind: 'agent', approved_by_name: 'Anita Karki' })).toEqual(['Approved by Anita Karki']);
    expect(howParts({ ok: false, actor_kind: 'rule', error_message: 'The patient has not agreed to service messages on this channel.', error_code: 'NO_CONSENT' })).toEqual(['Rule', 'The patient has not agreed to service messages on this channel.']);
    expect(howParts({ ok: true, actor_kind: 'agent', approved: true, approved_by_name: null })).toEqual(['Approved by a colleague']);
    expect(howParts({ ok: true, actor_kind: 'agent' })).toEqual([]);
  });
  it('picks the outcome: undone, failed, the message status, else done', () => {
    expect(outcomeOf({ ok: true, undone: true, undone_by_name: 'Anita Karki', message_status: 'delivered' })).toEqual({ label: 'Undone by Anita', tone: 'neutral' });
    expect(outcomeOf({ ok: true, undone: true, undone_by_name: null })).toEqual({ label: 'Undone', tone: 'neutral' });
    expect(outcomeOf({ ok: false })).toEqual({ label: 'Failed', tone: 'red' });
    expect(outcomeOf({ ok: true, message_status: 'delivered' })).toEqual({ label: 'Delivered', tone: 'green' });
    expect(outcomeOf({ ok: true, message_status: null })).toEqual({ label: 'Done', tone: 'neutral' });
  });
  it('groups rows by day in order and writes the summary line', () => {
    const g = groupByDay([{ created_at: '2026-11-29T03:00:00Z' }, { created_at: '2026-11-29T02:00:00Z' }, { created_at: '2026-11-28T10:00:00Z' }], now);
    expect(g.map((x) => [x.heading, x.rows.length])).toEqual([['Today', 2], ['Yesterday', 1]]);
    expect(summaryLine({ actions: 128, went_through: 127, failed: 1 }, 'Lalitpur')).toBe('Today at Lalitpur: 128 actions · 127 went through · 1 failed to send');
    expect(summaryLine({ actions: 1, went_through: 1, failed: 0 }, 'both branches')).toBe('Today at both branches: 1 action · 1 went through');
  });
});
