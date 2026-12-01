import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
vi.mock('@astryxdesign/core/Toast', () => ({ useToast: () => () => {}, ToastViewport: ({ children }) => children }));
let role = 'manager';
vi.mock('../../../contexts/AuthContext', () => ({ useAuth: () => ({ profile: { id: 'u1', role, dentist_id: null } }) }));
vi.mock('../../../contexts/BranchContext', () => ({ useBranch: () => ({ branchId: 'b1', branchName: 'Lalitpur' }) }));
const { default: PeoplePage } = await import('./PeoplePage');

const render = () => renderToStaticMarkup(<MemoryRouter><PeoplePage /></MemoryRouter>);

describe('Team People (first paint)', () => {
  it('manager: title, the branch, the tab strip with People, the search and the filters', () => {
    role = 'manager';
    const out = render();
    for (const t of ['Team', 'Lalitpur', 'People', 'Schedule', 'Leave', 'Search name, phone or email', 'Show deactivated', 'Export', 'Add person']) expect(out).toContain(t);
  });
  it('the read-only viewer has no Export and no Add person', () => {
    role = 'admin_viewer';
    const out = render();
    expect(out).not.toContain('Export'); expect(out).not.toContain('Add person');
  });
  it('staff and practitioner get the "Team is for managers and the owner" page and nothing of the list', () => {
    for (const r of ['staff', 'practitioner']) {
      role = r;
      const out = render();
      expect(out).toContain('Team is for managers and the owner'); expect(out).toContain('Open my work');
      expect(out).not.toContain('Search name, phone or email');
    }
  });
});
