import React from 'react';
import { describe, it, expect } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import SectionState from './components/SectionState';
import ActivityRow from './components/ActivityRow';
import { groupActivity, groupSentence, groupUndoable } from './homeCopy';

// Server-rendered markup of the section states (no DOM library in this repo): each section shows its own error or empty copy,
// and a loading section renders nothing until the 300 ms delay (effects do not run on the server).
const html = (props) => renderToStaticMarkup(<SectionState {...props}><p>CONTENT</p></SectionState>);
const base = { errorTitle: 'Today failed', errorText: 'Your bookings are safe.', emptyTitle: 'Nothing needs you', emptyText: 'New items will appear.' };

describe('SectionState', () => {
  it('shows the children when there is data', () => {
    expect(html({ ...base, section: { data: [1], error: null, loading: false } })).toContain('CONTENT');
  });
  it('shows only this section\'s error and a Try again button when its request failed', () => {
    const out = html({ ...base, section: { data: null, error: { code: 'X', message: 'm' }, loading: false, retry() {} } });
    expect(out).toContain('Today failed'); expect(out).toContain('Your bookings are safe.'); expect(out).toContain('Try again'); expect(out).not.toContain('CONTENT');
  });
  it('shows the empty card with its title and line', () => {
    const out = html({ ...base, section: { data: [], error: null, loading: false }, isEmpty: true });
    expect(out).toContain('Nothing needs you'); expect(out).toContain('New items will appear.');
  });
  it('renders no skeleton in the first 300 ms of loading', () => {
    expect(html({ ...base, section: { data: null, error: null, loading: true } })).toBe('');
  });
});

// Done by agents (CMD-166): a grouped row offers no Undo, a single row with undo_available does.
describe('Done by agents rows', () => {
  const row = (id, undo) => ({ action: 'booking.reschedule', action_id: id, actor_agent: 'front_desk', actor_kind: 'agent', inputs: {}, undo_available: undo });
  const render = (rows) => groupActivity(rows).map((g) => renderToStaticMarkup(<ActivityRow what={groupSentence(g).what} meta="m" onUndo={groupUndoable(g) ? () => {} : null} />)).join('');
  it('no Undo on a group of two, even when both rows could be undone', () => {
    const out = render([row(1, true), row(2, true)]);
    expect(out).toContain('Moved 2 bookings'); expect(out).not.toContain('Undo');
  });
  it('Undo on a single row that declares it, none on a single row that does not', () => {
    expect(render([row(1, true)])).toContain('Undo');
    expect(render([row(1, false)])).not.toContain('Undo');
  });
});
