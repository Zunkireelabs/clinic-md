import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import TeamTabs, { teamTabs } from './TeamTabs';

vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ profile: { role: 'manager' } }) }));
vi.mock('../../contexts/BranchContext', () => ({ useBranch: () => ({ isOverall: false }) }));

describe('TeamTabs', () => {
  it('shows People, Schedule and Leave for people who can manage; Attendance has no screen yet and never shows', () => {
    expect(teamTabs({ canManage: true }).filter((t) => t.visible).map((t) => t.key)).toEqual(['people', 'schedule', 'leave']);
    expect(teamTabs({ canManage: false }).filter((t) => t.visible)).toEqual([]);
  });
  it('adds the old Attendance / Payroll pages after Leave; the old Practitioners page is gone (People replaces it)', () => {
    expect(teamTabs({ canManage: true, oldViews: ['dentists', 'attendance', 'payroll'] }).filter((t) => t.visible).map((t) => t.label)).toEqual(['People', 'Schedule', 'Leave', 'Attendance', 'Payroll']);
    expect(teamTabs({ canManage: true, oldViews: ['attendance'] }).find((t) => t.key === 'attendance').path).toBe('attendance'); // the new screen, not ?view=attendance
    expect(teamTabs({ canManage: false, oldViews: ['dentists'] }).filter((t) => t.visible)).toEqual([]);
  });
  it('renders the strip with People, Schedule and Leave for a manager, and none for someone with no tab', () => {
    const out = renderToStaticMarkup(<MemoryRouter><TeamTabs canManage /></MemoryRouter>);
    expect(out).toContain('People'); expect(out).toContain('Schedule'); expect(out).toContain('Leave');
    expect(renderToStaticMarkup(<MemoryRouter><TeamTabs canManage={false} /></MemoryRouter>)).toBe('');
  });
});
