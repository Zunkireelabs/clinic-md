import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn(), from: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
const { default: CalendarToolbar } = await import('./CalendarToolbar');

const base = {
  staffLabel: 'Dentist', staffLabelPlural: 'Dentists', locationLabel: 'Chair', enableChairs: true,
  columnMode: 'dentist', setColumnMode() {}, awayList: [], currentDate: '2026-12-01', setCurrentDate() {},
  viewMode: 'day', setViewMode() {}, goToday() {}, goPrev() {}, goNext() {}, tipOpen: false, setTipOpen() {},
  showTreatmentOnly: true, setShowTreatmentOnly() {}, selectedPositions: [], setSelectedPositions() {}, calendarPositionOptions: [], branchId: 'b1',
};

describe('CalendarToolbar', () => {
  it('shows New booking when allowed, View only when not', () => {
    expect(renderToStaticMarkup(<CalendarToolbar {...base} onNewBooking={() => {}} />)).toContain('New booking');
    const ro = renderToStaticMarkup(<CalendarToolbar {...base} />);
    expect(ro).toContain('View only');
    expect(ro).not.toContain('New booking');
  });
  it('keeps every shortcut hook and only the two views that exist', () => {
    const out = renderToStaticMarkup(<CalendarToolbar {...base} onNewBooking={() => {}} />);
    for (const k of ['aria-keyshortcuts="t"', 'aria-keyshortcuts="j ArrowLeft"', 'aria-keyshortcuts="k ArrowRight"', 'aria-keyshortcuts="d"', 'aria-keyshortcuts="f"', 'aria-keyshortcuts="n"', 'aria-keyshortcuts="?"']) expect(out).toContain(k);
    expect(out).toContain('4 days');
    expect(out).not.toMatch(/>Week<|>Month</);
    expect(out).toContain('aria-pressed="true"');
  });
  it('the ⋯ popover holds the shortcuts', () => {
    expect(renderToStaticMarkup(<CalendarToolbar {...base} tipOpen onNewBooking={() => {}} />)).toContain('Keyboard shortcuts');
  });
});
