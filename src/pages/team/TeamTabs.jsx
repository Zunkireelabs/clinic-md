import React from 'react';
import { NavLink, useParams } from 'react-router-dom';
import { LeavePage } from './optionalLeave';

/**
 * The Team tab strip (boards: People | Schedule | Leave | Attendance). A tab whose screen does not exist yet is hidden, not a dead link:
 * People and Attendance have no screen, Leave appears once pages/team/leave/LeavePage.jsx exists (CMD-191).
 */
export const teamTabs = ({ canManage }) => [
  { key: 'schedule', label: 'Schedule', path: 'schedule', visible: canManage },
  { key: 'leave', label: 'Leave', path: 'leave', visible: canManage && !!LeavePage },
];

export default function TeamTabs({ canManage }) {
  const { orgSlug } = useParams();
  const tabs = teamTabs({ canManage }).filter((t) => t.visible);
  if (tabs.length < 2) return null; // one tab is not a strip
  return (
    <nav aria-label="Team" style={{ display: 'flex', gap: 24, borderBottom: '1px solid var(--color-border)' }}>
      {tabs.map((t) => (
        <NavLink key={t.key} to={`/${orgSlug}/team/${t.path}`} end style={({ isActive }) => ({ height: 40, display: 'inline-flex', alignItems: 'center', textDecoration: 'none', color: 'inherit',
          fontWeight: isActive ? 600 : 500, opacity: isActive ? 1 : 0.7, borderBottom: `2px solid ${isActive ? 'currentColor' : 'transparent'}` })}>{t.label}</NavLink>
      ))}
    </nav>
  );
}
