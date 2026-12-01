import React from 'react';
import { NavLink, useParams } from 'react-router-dom';

// Day | Month switch of the Attendance boards: two links, the current one raised.
const base = { height: 30, padding: '0 12px', borderRadius: 8, display: 'inline-flex', alignItems: 'center', textDecoration: 'none', color: 'inherit', fontWeight: 500, fontSize: 14 };
export default function ViewToggle() {
  const { orgSlug } = useParams();
  return (
    <nav aria-label="Attendance view" style={{ display: 'inline-flex', gap: 2, padding: 2, borderRadius: 10, background: 'var(--color-background-muted)' }}>
      {[['Day', 'team/attendance'], ['Month', 'team/attendance/month']].map(([label, path]) => (
        <NavLink key={label} to={`/${orgSlug}/${path}`} end style={({ isActive }) => ({ ...base, background: isActive ? 'var(--color-background)' : 'transparent', boxShadow: isActive ? '0 1px 2px rgba(0,0,0,0.12)' : 'none' })}>{label}</NavLink>
      ))}
    </nav>
  );
}
