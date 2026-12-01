import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import TeamTabs, { teamTabs } from './TeamTabs';

vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ profile: { role: 'manager' } }) }));
vi.mock('../../contexts/BranchContext', () => ({ useBranch: () => ({ isOverall: false }) }));

describe('TeamTabs', () => {
  it('hides tabs without a screen: People and Attendance never show; Leave only once its page exists (none in this branch)', () => {
    expect(teamTabs({ canManage: true }).filter((t) => t.visible).map((t) => t.key)).toEqual(['schedule']);
    expect(teamTabs({ canManage: false }).filter((t) => t.visible)).toEqual([]);
  });
  it('adds the old Practitioners / Attendance / Payroll pages after Schedule for people who can manage', () => {
    expect(teamTabs({ canManage: true, oldViews: ['dentists', 'payroll'] }).filter((t) => t.visible).map((t) => t.label)).toEqual(['Schedule', 'Practitioners', 'Payroll']);
    expect(teamTabs({ canManage: false, oldViews: ['dentists'] }).filter((t) => t.visible)).toEqual([]);
  });
  it('renders no strip at all while there is only one tab', () => {
    expect(renderToStaticMarkup(<MemoryRouter><TeamTabs canManage={false} /></MemoryRouter>)).toBe('');
  });
});
