import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
vi.mock('@astryxdesign/core/Toast', () => ({ useToast: () => () => {}, ToastViewport: ({ children }) => children }));
const { default: SetupChecklist } = await import('./SetupChecklist');

const step = (key, done, detail) => ({ key, done, detail });
const setup = { done: 2, total: 5, steps: [
  step('hours', true, { branches: [{ name: 'Lalitpur', open: '09:00', close: '18:00' }] }), step('services', true, { count: 42 }), step('team', false, { people: 1, dentists: 0, linked: 0 }),
  step('channels', false, { channels: [] }), step('reminders', false, { agent_on: false, playbooks: [{ id: 'p1', key: 'booking_confirmation', enabled: false }] })] };
const html = (props) => renderToStaticMarkup(<SetupChecklist setup={setup} orgName="Bright Smile" onChanged={() => {}} {...props} />);

describe('SetupChecklist', () => {
  it('shows the title, the count of five, the progress bar and the rows in order', () => {
    const out = html({ canAct: true });
    expect(out).toContain('Finish setting up Bright Smile'); expect(out).toContain('2 of 5 done');
    expect(out).toContain('aria-valuenow="2"'); expect(out).toContain('aria-valuemax="5"'); expect(out).toContain('width:40%');
    const order = ['Branches and hours', 'Services and prices', 'Team', 'Connect channels', 'Turn on confirmations and reminders'].map((t) => out.indexOf(t));
    expect(order.every((n, i) => n > -1 && (i === 0 || n > order[i - 1]))).toBe(true);
    expect(out).not.toMatch(/specialty pack|clinic brain|Import patients|Copilot/i);
  });
  it('has a Turn on button for the owner, and none for the read-only admin; no other buttons', () => {
    expect(html({ canAct: true })).toContain('Turn on</');
    const ro = html({ canAct: false });
    expect(ro).not.toContain('Turn on</'); expect(ro).not.toContain('<button');
    expect(html({ canAct: true }).match(/<button/g)).toHaveLength(1);
  });
  it('has no dismiss control', () => { expect(html({ canAct: true })).not.toMatch(/dismiss|close|hide/i); });
});
