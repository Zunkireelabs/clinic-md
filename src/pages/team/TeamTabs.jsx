import React from 'react';
import { NavLink, useParams } from 'react-router-dom';
import { LeavePage } from './optionalLeave';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { NEW_AREAS, getVisibleTabs } from '../branch-manager-dashboard/components/Area/areaTabsRegistry';

// shortcut: these two open the old dashboard pages until their replacements ship: Practitioners -> CMD-195, Payroll -> CMD-197. Delete each entry with its ticket.
// Attendance is the new screen (CMD-196): the old dashboard view=attendance entry becomes the /team/attendance tab, in the same place in the strip.
const OLD_LABELS = { dentists: 'Practitioners', payroll: 'Payroll' };

/**
 * The Team tab strip (boards: People | Schedule | Leave | Attendance). A tab whose screen does not exist yet is hidden, not a dead link:
 * People and Attendance have no screen, Leave appears once pages/team/leave/LeavePage.jsx exists (CMD-191).
 */
// oldViews: the dashboard `?view=` pages this role can open today (same role/branch gates as the old Team area).
export const teamTabs = ({ canManage, oldViews = [] }) => [
  { key: 'schedule', label: 'Schedule', path: 'schedule', visible: canManage },
  { key: 'leave', label: 'Leave', path: 'leave', visible: canManage && !!LeavePage },
  ...oldViews.map((v) => (v === 'attendance'
    ? { key: v, label: 'Attendance', path: 'attendance', visible: canManage }
    : { key: v, label: OLD_LABELS[v] || v, path: `../dashboard?view=${v}`, visible: canManage })),
];

export default function TeamTabs({ canManage }) {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const { isOverall } = useBranch();
  const team = NEW_AREAS.find((a) => a.id === 'team');
  const oldViews = team ? getVisibleTabs(team, { role: profile?.role, isOverall }).map((t) => t.view) : [];
  const tabs = teamTabs({ canManage, oldViews }).filter((t) => t.visible);
  if (tabs.length < 2) return null; // one tab is not a strip
  return (
    <nav aria-label="Team" style={{ display: 'flex', gap: 24, borderBottom: '1px solid var(--color-border)' }}>
      {tabs.map((t) => (
        <NavLink key={t.key} to={`/${orgSlug}/${t.path.startsWith('..') ? t.path.slice(3) : `team/${t.path}`}`} end={t.key !== 'attendance'} style={({ isActive }) => ({ height: 40, display: 'inline-flex', alignItems: 'center', textDecoration: 'none', color: 'inherit',
          fontWeight: isActive ? 600 : 500, opacity: isActive ? 1 : 0.7, borderBottom: `2px solid ${isActive ? 'currentColor' : 'transparent'}` })}>{t.label}</NavLink>
      ))}
    </nav>
  );
}
