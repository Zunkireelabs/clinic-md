import React from 'react';
import { describe, it, expect } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import TeamTabs, { teamTabs } from './TeamTabs';

describe('TeamTabs', () => {
  it('hides tabs without a screen: People and Attendance never show; Leave only once its page exists (none in this branch)', () => {
    expect(teamTabs({ canManage: true }).filter((t) => t.visible).map((t) => t.key)).toEqual(['schedule']);
    expect(teamTabs({ canManage: false }).filter((t) => t.visible)).toEqual([]);
  });
  it('renders no strip at all while there is only one tab', () => {
    expect(renderToStaticMarkup(<MemoryRouter><TeamTabs canManage /></MemoryRouter>)).toBe('');
  });
});
