// Phone bottom bar (CMD-151, DESIGN-DIRECTION §6, boards tools/mockups/phone.py): up to four tabs + More. A flex sibling of the content
// frame (not fixed), so it can never cover the bottom of a page.
import React from 'react';
import { Link } from 'react-router-dom';
import Icon from 'components/AppIcon';

const Tab = ({ to, icon, label, on, badge }) => (
  <Link
    to={to}
    aria-current={on ? 'page' : undefined}
    className="focus-visible:outline-2 focus-visible:outline-solid focus-visible:outline-offset-[-2px] focus-visible:outline-gray-900"
    style={{ position: 'relative', flex: '1 1 0', minWidth: 0, minHeight: 56, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', gap: 2, textDecoration: 'none', fontSize: 12, fontWeight: on ? 600 : 500, color: on ? 'var(--color-text-primary)' : 'var(--color-text-secondary)' }}
  >
    <span style={{ width: 56, height: 28, borderRadius: 9999, display: 'flex', alignItems: 'center', justifyContent: 'center', background: on ? 'var(--color-background-gray)' : 'transparent' }}><Icon name={icon} size={22} strokeWidth={1.8} /></span>
    {label}
    {badge > 0 && <span aria-label={`${badge} waiting`} style={{ position: 'absolute', top: 2, left: 'calc(50% + 6px)', minWidth: 20, height: 20, boxSizing: 'border-box', padding: '0 6px', borderRadius: 9999, background: 'var(--color-text-primary)', color: 'var(--color-background-body)', fontSize: 12, fontWeight: 600, lineHeight: '20px', textAlign: 'center' }}>{badge > 99 ? '99+' : badge}</span>}
  </Link>
);

// tabs: getPhoneNav().tabs; currentView: the ?view= (null off the dashboard, then nothing is active). More is active on any dashboard page that is not a tab.
const PhoneBottomBar = ({ tabs, basePath, currentView, badges = {} }) => {
  const tabOn = (t) => currentView !== null && t.isActive(currentView);
  const moreOn = currentView !== null && !tabs.some(tabOn); // Team, Reports, Settings... live under More (board: More stays lit)
  return (
    <nav aria-label="Main" style={{ flex: '0 0 auto', display: 'flex', padding: '4px 4px calc(4px + env(safe-area-inset-bottom))', background: 'var(--color-surface)', borderTop: '1px solid var(--color-border)' }}>
      {tabs.map((t) => <Tab key={t.id} to={`${basePath}?view=${t.view}`} icon={t.icon} label={t.label} on={tabOn(t)} badge={badges[t.id]} />)}
      <Tab to={`${basePath}?view=more`} icon="Ellipsis" label="More" on={moreOn} />
    </nav>
  );
};

export default PhoneBottomBar;
