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
    expect(out).toContain('1 booking</strong> has no practitioner yet: Pooja Rana, 1:00 pm.');
    expect(out).toContain('2 not confirmed</strong> for today');
    expect(out).toContain('>Assign<'); expect(out).toContain('>See who<');
  });
  it('plural wording, and the day label off today', () => {
    const out = renderToStaticMarkup(<AttentionStrip dayLabel="this day" counts={{ ...some, unassigned: { count: 2, first: some.unassigned.first } }} onAssign={noop} onSeeWho={noop} />);
    expect(out).toContain('2 bookings</strong> have no practitioner yet');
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
