import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { ToastViewport } from '@astryxdesign/core/Toast';

let mockRole = 'admin_viewer';
vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ profile: { id: 'u1', role: mockRole } }) }));
const { Today } = await import('./HomePage');

// Smoke: Today must render for each role without throwing (a missing variable here once broke Home for everyone while all unit tests passed).
const owner = { view: 'owner', rows: [], branches: [{ bookings: 0 }], my_patients: { rows: [] } };
const html = (role, data, setupOpen) => renderToStaticMarkup(<ToastViewport><Today section={{ data, error: null, loading: false, retry() {} }} role={role} branchName="Kathmandu Main" setupOpen={setupOpen} team={{ data: [] }} /></ToastViewport>);

describe('Today', () => {
  it('first-use owner empty state: a viewer gets no New booking button, an admin does', () => {
    mockRole = 'admin_viewer';
    expect(html('owner', owner, true)).not.toContain('New booking');
    mockRole = 'admin';
    expect(html('owner', owner, true)).toContain('New booking');
  });
  it('renders for a manager without throwing', () => {
    mockRole = 'manager';
    expect(() => html('manager', { view: 'manager', rows: [], seen_today: 0, no_shows_today: 0, tomorrow_total: 1, tomorrow_confirmed: 1 }, false)).not.toThrow();
  });
});
