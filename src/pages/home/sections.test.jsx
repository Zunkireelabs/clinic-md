import React from 'react';
import { describe, it, expect } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import SectionState from './components/SectionState';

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
