import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
vi.mock('@astryxdesign/core/Toast', () => ({ useToast: () => () => {}, ToastViewport: ({ children }) => children }));
let role = 'staff';
vi.mock('../../../contexts/AuthContext', () => ({ useAuth: () => ({ profile: { id: 'u1', role, dentist_id: null } }) }));
vi.mock('../../../contexts/BranchContext', () => ({ useBranch: () => ({ branchId: 'b1', branchName: 'Lalitpur' }) }));
const { default: MyLeaveCard } = await import('./MyLeaveCard');
const { default: LeavePage } = await import('./LeavePage');
const { default: CancelLeaveDialog } = await import('./CancelLeaveDialog');

// the closed drawer also carries its title as a label, so look for a real button
const hasButton = (html, label) => new RegExp(`<button[^>]*>(?:(?!</button>)[\\s\\S])*${label}`).test(html);

describe('Team leave screens (first paint)', () => {
  it('My leave card: title and Request leave for a staff member', () => {
    role = 'staff';
    const out = renderToStaticMarkup(<MyLeaveCard />);
    expect(out).toContain('Leave this year'); expect(hasButton(out, 'Request leave')).toBe(true);
  });
  it('My leave card: no Request leave for the owner or a viewer (they use Add leave)', () => {
    for (const r of ['admin', 'admin_viewer']) { role = r; expect(hasButton(renderToStaticMarkup(<MyLeaveCard />), 'Request leave')).toBe(false); }
  });
  it('Leave page: manager sees the sections and Add leave for someone; a viewer does not get the add button', () => {
    role = 'manager';
    let out = renderToStaticMarkup(<MemoryRouter><LeavePage /></MemoryRouter>);
    for (const t of ['Waiting for you', 'Coming up', 'Balances', 'Lalitpur']) expect(out).toContain(t);
    expect(hasButton(out, 'Add leave for someone')).toBe(true);
    expect(out).not.toMatch(/Export|Front desk would be empty|patients moved/);
    role = 'admin_viewer';
    out = renderToStaticMarkup(<MemoryRouter><LeavePage /></MemoryRouter>);
    expect(hasButton(out, 'Add leave for someone')).toBe(false);
  });
  it('the cancel dialog renders nothing without a row', () => {
    expect(renderToStaticMarkup(<CancelLeaveDialog row={null} />)).toBe('');
  });
});
