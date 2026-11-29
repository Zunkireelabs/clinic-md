import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
vi.mock('@astryxdesign/core/Toast', () => ({ useToast: () => () => {}, ToastViewport: ({ children }) => children }));
const { default: AutonomyCard } = await import('./AutonomyCard');

const item = { kind: 'autonomy_suggestion', ref: { playbook_id: 'p1' }, payload: { agent: 'follow_up', playbook_id: 'p1', key: 'day_before_reminder', name: 'Day-before reminder', from: 1, to: 2, approved: 42, total: 44, window_days: 28 } };
describe('AutonomyCard', () => {
  const out = renderToStaticMarkup(<AutonomyCard item={item} onChanged={() => {}} />);
  it('shows the board card: chips, title, body, window', () => {
    expect(out).toContain('Follow-up agent'); expect(out).toContain('Reminders playbook · level 1'); expect(out).toContain('Last 4 weeks');
    expect(out).toContain('Reminders are ready to send without approval'); expect(out).toContain('42 of the last 44 reminders were approved unchanged.');
  });
  it('has exactly Move to level 2 and Not now (no scorecard or drafts links)', () => {
    expect(out).toContain('Move to level 2'); expect(out).toContain('Not now'); expect(out.match(/<button/g)).toHaveLength(2);
    expect(out).not.toMatch(/scorecard|See the/i);
  });
});
