import React from 'react';
import { describe, it, expect } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import TeamTabs, { teamTabs } from './TeamTabs';

describe('TeamTabs', () => {
  it('hides tabs without a screen: People and Attendance never show; Leave shows with its page (CMD-191)', () => {
    expect(teamTabs({ canManage: true }).filter((t) => t.visible).map((t) => t.key)).toEqual(['schedule', 'leave']);
    expect(teamTabs({ canManage: false }).filter((t) => t.visible)).toEqual([]);
  });
  it('renders the strip with Schedule and Leave for a manager, and none for someone with no tab', () => {
    const out = renderToStaticMarkup(<MemoryRouter><TeamTabs canManage /></MemoryRouter>);
    expect(out).toContain('Schedule'); expect(out).toContain('Leave');
    expect(renderToStaticMarkup(<MemoryRouter><TeamTabs canManage={false} /></MemoryRouter>)).toBe('');
  });
});
