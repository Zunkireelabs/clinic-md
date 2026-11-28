// New app chrome (CMD-149): Astryx AppShell + SideNav around today's content frame. Every Astryx import and CSS file lives in this
// module, which components/ui/AppShell.jsx loads lazily and only when NEW_SHELL_ENABLED, so a flag-off build contains none of it.
import React, { forwardRef, useEffect, useState } from 'react';
import { Link, useLocation, useParams } from 'react-router-dom';
import '@astryxdesign/theme-neutral/fonts.css';
import '@astryxdesign/core/reset.css';
import '@astryxdesign/core/astryx.css';
import 'theme/clinic.css'; // built theme (astryx theme build src/theme/clinicTheme.js)
import '@fontsource/noto-sans-devanagari/devanagari-400.css';
import '@fontsource/noto-sans-devanagari/devanagari-600.css';
import { Theme } from '@astryxdesign/core/theme';
import { AppShell as AstryxShell } from '@astryxdesign/core/AppShell';
import { SideNav, SideNavItem } from '@astryxdesign/core/SideNav';
import { DropdownMenu } from '@astryxdesign/core/DropdownMenu';
import { Badge } from '@astryxdesign/core/Badge';
import { clinicTheme } from 'theme/clinic';
import Icon from 'components/AppIcon';
import { useAuth } from 'contexts/AuthContext';
import { useBranch, OVERALL_BRANCH_ID } from 'contexts/BranchContext';
import { useIndustry } from 'hooks/useIndustry';
import { useTransferFeature } from 'hooks/useTransferFeature';
import { fetchPendingApprovalCount } from 'services/api';
import { getNewNav, getPhoneNav } from 'navigation/newShellRegistry';
import PhoneBottomBar from './PhoneBottomBar';
import MorePage from './MorePage';
import NotificationBell from 'components/ui/NotificationBell';
import RealtimeStatus from 'components/ui/RealtimeStatus';

// Below md the sidebar becomes the bottom bar (DESIGN-DIRECTION §6). shortcut: the two trees differ, so crossing 768px remounts the page; fine for rotating a phone.
const usePhone = () => {
  const q = '(max-width: 767px)';
  const [phone, setPhone] = useState(() => window.matchMedia(q).matches);
  useEffect(() => { const m = window.matchMedia(q); const f = () => setPhone(m.matches); m.addEventListener('change', f); return () => m.removeEventListener('change', f); }, []);
  return phone;
};

// SideNavItem links through this so a click is a router navigation, not a page load.
const RouterLink = forwardRef(({ href, ...props }, ref) => <Link ref={ref} to={href} {...props} />);

const ROLE_LABELS = { admin: 'Admin', admin_viewer: 'Admin (view only)', practitioner: 'Practitioner', manager: 'Manager', staff: 'Staff' };
const initials = (name = '') => name.trim().split(/\s+/).filter(Boolean).map((p) => p[0]).slice(0, 2).join('').toUpperCase() || '?';

// Same pending-approval count the old sidebar showed on Dashboard; it now sits on Home.
const usePendingApprovals = (enabled, branchId, location) => {
  const [count, setCount] = useState(0);
  useEffect(() => {
    if (!enabled || !branchId) { setCount(0); return undefined; }
    let active = true;
    const load = async () => { const { count: c } = await fetchPendingApprovalCount(branchId); if (active) setCount(c); };
    load();
    const t = setInterval(load, 60000);
    window.addEventListener('pending-approvals-changed', load);
    return () => { active = false; clearInterval(t); window.removeEventListener('pending-approvals-changed', load); };
  }, [enabled, branchId, location.pathname, location.search]);
  return count;
};

const BranchMenu = () => {
  const { branchId, branchName, branches, isAdmin, isManager, isOverall, switchBranch } = useBranch();
  const { profile } = useAuth();
  const orgName = profile?.organizations?.name || 'ClinicMD';
  const withOverall = isAdmin && branches.length > 0;
  const switchable = withOverall || (isManager && branches.length > 1);
  const current = isOverall ? 'All branches' : (branches.find((b) => b.id === branchId)?.name || branchName || 'Select branch');

  const row = (
    <span style={{ display: 'flex', alignItems: 'center', gap: 10, textAlign: 'left', width: '100%' }}>
      <span aria-hidden style={{ flex: '0 0 32px', height: 32, borderRadius: 10, background: 'var(--color-text-primary)', color: 'var(--color-background-body)', display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 700, fontSize: 12 }}>{initials(orgName)}</span>
      <span style={{ flex: 1, minWidth: 0 }}>
        <span style={{ display: 'block', fontWeight: 600, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{orgName}</span>
        <span style={{ display: 'block', fontSize: 12, color: 'var(--color-text-secondary)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{current}</span>
      </span>
      {switchable && <Icon name="ChevronsUpDown" size={16} />}
    </span>
  );
  if (!switchable) return <div style={{ padding: '6px 8px' }}>{row}</div>;

  const items = [
    ...(withOverall ? [{ label: 'All branches', description: 'Read-only', icon: <Icon name="Globe" size={16} />, onClick: () => switchBranch(OVERALL_BRANCH_ID), endContent: isOverall ? <Icon name="Check" size={16} /> : null }, { type: 'divider' }] : []),
    ...branches.map((b) => ({ id: b.id, label: b.is_active ? b.name : `${b.name} (inactive)`, onClick: () => switchBranch(b.id), endContent: !isOverall && branchId === b.id ? <Icon name="Check" size={16} /> : null })),
  ];
  return (
    <DropdownMenu
      items={items}
      menuWidth={240}
      renderTrigger={(props) => (
        <button type="button" className="focus-visible:outline-2 focus-visible:outline-solid focus-visible:outline-offset-2 focus-visible:outline-gray-900" aria-label={`Switch branch: ${orgName}, ${current}`} {...props} style={{ width: '100%', padding: '6px 8px', border: 0, borderRadius: 10, background: 'transparent', color: 'inherit', cursor: 'pointer' }}>{row}</button>
      )}
    />
  );
};

const UserMenu = () => {
  const { profile, signOut } = useAuth();
  const name = profile?.full_name || 'Account';
  const onCalendar = new URLSearchParams(window.location.search).get('view') === 'calendar';
  const items = [
    ...(onCalendar ? [{ label: 'Keyboard shortcuts', icon: <Icon name="Keyboard" size={16} />, endContent: '?', onClick: () => setTimeout(() => document.dispatchEvent(new KeyboardEvent('keydown', { key: '?' })), 0) }] : []),
    { label: 'Sign out', icon: <Icon name="LogOut" size={16} />, onClick: () => signOut() },
  ];
  return (
    <DropdownMenu
      items={items}
      placement="above"
      menuWidth={220}
      renderTrigger={(props) => (
        <button type="button" className="focus-visible:outline-2 focus-visible:outline-solid focus-visible:outline-offset-2 focus-visible:outline-gray-900" aria-label="Account menu" {...props} style={{ width: '100%', display: 'flex', alignItems: 'center', gap: 10, padding: '8px 10px', border: 0, borderTop: '1px solid var(--color-border)', background: 'transparent', color: 'inherit', textAlign: 'left', cursor: 'pointer' }}>
          <span aria-hidden style={{ flex: '0 0 28px', height: 28, borderRadius: 9999, background: 'var(--color-border)', display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600, fontSize: 12 }}>{initials(name)}</span>
          <span style={{ minWidth: 0 }}>
            <span style={{ display: 'block', fontWeight: 500, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{name}</span>
            <span style={{ display: 'block', fontSize: 12, color: 'var(--color-text-secondary)' }}>{ROLE_LABELS[profile?.role] || 'Staff'}</span>
          </span>
        </button>
      )}
    />
  );
};

// `header` is AppShell's header prop (realtimeStatus, assistant toggle, notification props); `fill` and `children` come from AppShell.
const NewShellChrome = ({ header = {}, banner = null, floating = null, children }) => {
  const location = useLocation();
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const { branchId, isOverall } = useBranch();
  const { staffLabelPlural } = useIndustry();
  const transfersAvailable = useTransferFeature();

  const role = profile?.role || 'staff';
  const isManagerOrAdmin = ['manager', 'admin', 'admin_viewer'].includes(role);
  const orgPath = orgSlug || profile?.organizations?.slug;
  const basePath = orgPath ? `/${orgPath}/dashboard` : (isManagerOrAdmin || role === 'practitioner' ? '/branch-manager-dashboard' : '/branch-staff-dashboard');
  // The bare dashboard URL lands on the dashboard for managers/admins and on the calendar for staff, as in the old sidebar.
  const currentView = location.pathname === basePath
    ? (new URLSearchParams(location.search).get('view') || (role === 'staff' || role === 'practitioner' ? 'calendar' : 'dashboard'))
    : null;

  const { items, footer } = getNewNav({ role, isOverall, transfersAvailable, staffLabelPlural });
  const pending = usePendingApprovals(isManagerOrAdmin, branchId, location);

  const renderItem = (item) => (
    <SideNavItem
      key={item.id}
      as={RouterLink}
      href={`${basePath}?view=${item.view}`}
      label={item.label}
      icon={<Icon name={item.icon} size={18} />}
      isSelected={currentView !== null && item.isActive(currentView)}
      endContent={item.id === 'home' && pending > 0 ? <Badge label={pending > 99 ? '99+' : String(pending)} variant="neutral" /> : undefined}
    />
  );

  const phone = usePhone();
  if (phone) {
    const { tabs, more } = getPhoneNav({ role, isOverall, transfersAvailable, staffLabelPlural });
    const initialsOf = initials(profile?.full_name);
    return (
      <Theme theme={clinicTheme} mode="light">
        {/* header.leftExtra (the old dashboard's period filter) is dropped on phone; CMD-76's Home hides that filter. */}
        <div className="app-tokens" style={{ height: '100dvh', display: 'flex', flexDirection: 'column', minHeight: 0 }}>
          <header style={{ flex: '0 0 auto', display: 'flex', alignItems: 'center', gap: 4, minHeight: 56, boxSizing: 'border-box', padding: '0 8px 0 8px', borderBottom: '1px solid var(--color-border)', background: 'var(--color-background-body)' }}>
            <div style={{ flex: '1 1 auto', minWidth: 0 }}><BranchMenu /></div>
            <RealtimeStatus status={header.realtimeStatus} phone />
            <div className="[&>button]:h-11 [&>button]:w-11 [&>button]:p-0 [&>button]:flex [&>button]:items-center [&>button]:justify-center [&>button]:rounded-full">
              <NotificationBell notifications={header.notifications} unreadCount={header.unreadCount} onMarkAllRead={header.onMarkAllRead} onItemClick={header.onItemClick} />
            </div>
            <Link to={`${basePath}?view=more`} aria-label="Your account" style={{ flex: '0 0 44px', height: 44, display: 'flex', alignItems: 'center', justifyContent: 'center', textDecoration: 'none', color: 'inherit' }}>
              <span style={{ width: 32, height: 32, borderRadius: 9999, background: 'var(--color-border)', display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600, fontSize: 12 }}>{initialsOf}</span>
            </Link>
          </header>
          {banner}
          {floating}
          <div style={{ flex: '1 1 auto', minHeight: 0, display: 'flex', flexDirection: 'column' }}>
            {currentView === 'more'
              ? <div style={{ flex: '1 1 auto', minHeight: 0, overflowY: 'auto' }}><MorePage more={more} basePath={basePath} onToggleAssistant={header.onToggleAssistant} /></div>
              : children}
          </div>
          {/* Inbox takes this badge when it exists (it is on Home today, as in the sidebar). */}
          <PhoneBottomBar tabs={tabs} basePath={basePath} currentView={currentView} badges={{ home: pending }} />
        </div>
      </Theme>
    );
  }

  return (
    <Theme theme={clinicTheme} mode="light">
      <AstryxShell
        banner={banner}
        sideNav={
          <SideNav header={<BranchMenu />} footer={<>{footer.map(renderItem)}<UserMenu /></>}>
            {items.map(renderItem)}
          </SideNav>
        }
      >
        <div className="app-tokens" style={{ height: '100%', display: 'flex', flexDirection: 'column', minHeight: 0 }}>
          {/* Slim top strip inside the content frame, right-aligned (Sadin, 2026-11-28): live status, Assistant, bell. */}
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, padding: '6px 12px', flex: '0 0 auto' }}>
            <div style={{ minWidth: 0 }}>{header.leftExtra}</div>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <RealtimeStatus status={header.realtimeStatus} />
            {header.onToggleAssistant && (
              <button
                type="button"
                onClick={header.onToggleAssistant}
                aria-pressed={!!header.assistantOpen}
                aria-label="Assistant"
                className="h-(--control-h) flex items-center gap-2 px-2.5 sm:px-3 border rounded-spa-lg bg-transparent border-border text-text-primary hover:bg-black/4"
              >
                <Icon name="Sparkles" size={16} />
                <span className="hidden sm:inline text-sm font-body font-body-medium">Assistant</span>
              </button>
            )}
            <div className="[&>button]:h-(--control-h) [&>button]:w-(--control-h) [&>button]:p-0 [&>button]:flex [&>button]:items-center [&>button]:justify-center [&>button]:rounded-spa-lg [&>button]:text-text-secondary [&>button:hover]:bg-black/4">
              <NotificationBell
                notifications={header.notifications}
                unreadCount={header.unreadCount}
                onMarkAllRead={header.onMarkAllRead}
                onItemClick={header.onItemClick}
              />
            </div>
            </div>
          </div>
          {floating}
          <div style={{ flex: '1 1 auto', minHeight: 0, display: 'flex', flexDirection: 'column' }}>{children}</div>
        </div>
      </AstryxShell>
    </Theme>
  );
};

export default NewShellChrome;
