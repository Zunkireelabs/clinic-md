import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import AttentionStrip from './AttentionStrip';
import { CalendarSkeleton, CalendarError, EmptyDayNote } from './CalendarStates';
import CalendarLegend from './CalendarLegend';

const none = { unassigned: { count: 0, first: null }, pending: { count: 0, first: null } };
const some = { unassigned: { count: 1, first: { id: 'u1', name: 'Pooja Rana', time: '13:00' } }, pending: { count: 2, first: { id: 'p1', name: 'A', time: '10:00' } } };
const noop = () => {};

describe('AttentionStrip', () => {
  it('nothing: the one-line state, no buttons', () => {
    const out = renderToStaticMarkup(<AttentionStrip counts={none} onAssign={noop} onSeeWho={noop} />);
    expect(out).toContain('Nothing needs attention on the calendar today.');
    expect(out).not.toContain('<button');
  });
  it('shows both items with Assign and See who; first unassigned named with its time', () => {
    const out = renderToStaticMarkup(<AttentionStrip counts={some} onAssign={noop} onSeeWho={noop} />);
    expect(out).toContain('Needs attention');
    expect(out).toContain('1 online booking</strong> has no practitioner yet: Pooja Rana, 1:00 pm.');
    expect(out).toContain('2 not confirmed</strong> for today');
    expect(out).toContain('>Assign<'); expect(out).toContain('>See who<');
  });
  it('plural wording, and the day label off today', () => {
    const out = renderToStaticMarkup(<AttentionStrip dayLabel="this day" counts={{ ...some, unassigned: { count: 2, first: some.unassigned.first } }} onAssign={noop} onSeeWho={noop} />);
    expect(out).toContain('2 online bookings</strong> have no practitioner yet');
    expect(out).toContain('on this day');
  });
  it('checking while loading', () => {
    expect(renderToStaticMarkup(<AttentionStrip counts={some} checking onAssign={noop} onSeeWho={noop} />)).toContain('Checking what needs attention…');
  });
});

describe('calendar states', () => {
  it('loading is aria-busy', () => { expect(renderToStaticMarkup(<CalendarSkeleton />)).toContain('aria-busy="true"'); });
  it('error: Try again always, bookings list only when allowed', () => {
    const withList = renderToStaticMarkup(<CalendarError onRetry={noop} onOpenList={noop} />);
    expect(withList).toContain('Try again'); expect(withList).toContain('Open bookings list');
    expect(renderToStaticMarkup(<CalendarError onRetry={noop} />)).not.toContain('Open bookings list');
  });
  it('empty note and legend hint', () => {
    expect(renderToStaticMarkup(<EmptyDayNote label="today" />)).toContain('No bookings today.');
    expect(renderToStaticMarkup(<CalendarLegend canCreate />)).toContain('Press N for a new booking');
    expect(renderToStaticMarkup(<CalendarLegend canCreate={false} />)).not.toContain('Press N');
  });
});

describe('AttentionStrip demo items', () => {
  const late = { name: 'Dr. Joshi', minutes: 20, next: 2 };
  it('running late shows only when given (demo), with Tell them; paused swaps the wording and button', () => {
    expect(renderToStaticMarkup(<AttentionStrip counts={none} onAssign={noop} onSeeWho={noop} />)).not.toContain('running');
    const on = renderToStaticMarkup(<AttentionStrip counts={none} late={late} onAssign={noop} onSeeWho={noop} onLateAction={noop} />);
    expect(on).toContain('Dr. Joshi is running 20 min late.'); expect(on).toContain('Tell them'); expect(on).toContain('2 patients are next.');
    const paused = renderToStaticMarkup(<AttentionStrip counts={none} late={late} agentsPaused onAssign={noop} onSeeWho={noop} onLateAction={noop} />);
    expect(paused).toContain('Write to them'); expect(paused).toContain('Agents are paused: message the next 2 patients yourself.'); expect(paused).not.toContain('Tell them');
  });
  it('asked twice only from demo data', () => {
    expect(renderToStaticMarkup(<AttentionStrip counts={some} onAssign={noop} onSeeWho={noop} />)).not.toContain('asked twice');
    expect(renderToStaticMarkup(<AttentionStrip counts={some} askedTwice onAssign={noop} onSeeWho={noop} />)).toContain('The agent asked twice; call them.');
  });
  it('legend agent entry only on request', () => {
    expect(renderToStaticMarkup(<CalendarLegend canCreate />)).not.toContain('by an agent');
    expect(renderToStaticMarkup(<CalendarLegend canCreate agentEntry />)).toContain('Confirmed or booked by an agent');
  });
});

import { ClosedDayCard, AgentsPausedBanner } from './CalendarStates';
describe('closed day and paused banner', () => {
  it('closed card: board copy and both actions', () => {
    const out = renderToStaticMarkup(<ClosedDayCard label="Saturday 28 November" closedText="This branch is closed on Saturdays." nextLabel="Go to Monday" onNext={noop} onHours={noop} />);
    expect(out).toContain('No bookings on Saturday 28 November'); expect(out).toContain('Go to Monday'); expect(out).toContain('Change opening hours');
  });
  it('paused banner copy', () => { expect(renderToStaticMarkup(<AgentsPausedBanner />)).toContain('Agents are paused.'); });
});
