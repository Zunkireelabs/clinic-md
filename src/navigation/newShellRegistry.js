import { getNav, isNavItemActive } from './navRegistry';
import { NEW_AREAS, getVisibleTabs } from '../pages/branch-manager-dashboard/components/Area/areaTabsRegistry';

/**
 * The new shell's sidebar (CMD-149, SITEMAP §2): each item points at an old nav item (`navId`) or at a regrouped area of tabs
 * (`areaId`, areaTabsRegistry NEW_AREAS). Visibility is not re-decided here: an item shows when today's rules show at least one of
 * its pages, so nobody gains or loses a page. Every old `?view=` URL keeps working and lights up its new parent.
 * shortcut: Inbox and Agents go between Calendar/Home and Money/Reports when their screens ship (CMD-76 follow-ups).
 */
export const NEW_ITEMS = [
  { id: 'home', label: 'Home', icon: 'Home', navId: 'dashboard' },
  { id: 'calendar', label: 'Calendar', icon: 'CalendarDays', areaId: 'calendar' },
  { id: 'patients', label: 'Patients', icon: 'Users', navId: 'customers', path: 'patients' },
  { id: 'money', label: 'Money', icon: 'Banknote', areaId: 'money' },
  { id: 'team', label: 'Team', icon: 'Stethoscope', areaId: 'team', path: 'team' },
  { id: 'reports', label: 'Reports', icon: 'BarChart3', navId: 'reports' },
];
export const NEW_FOOTER = [{ id: 'settings', label: 'Settings', icon: 'Settings', navId: 'settings' }];

// Where an item opens: its own page (`path`, e.g. /:org/team) or the dashboard's `?view=`.
export const itemHref = (item, orgPath, basePath) => (item.path && orgPath ? `/${orgPath}/${item.path}` : `${basePath}?view=${item.view}`);

// Visible items for a role / branch, each with the `?view=` it opens (its first visible page) and `isActive(view)`.
export const getNewNav = (ctx) => {
  const nav = getNav(ctx);
  const navById = Object.fromEntries([...nav.sections.flatMap((s) => s.items), ...nav.footer].map((i) => [i.id, i]));
  const resolve = (def) => {
    if (def.navId) {
      const n = navById[def.navId];
      if (n) return { ...def, view: n.view, tabs: [], isActive: (v) => isNavItemActive(n, v) };
      // An item with its own page (`path`, Patients: CMD-101) shows for every role that can open it, even one with no old page behind navId (front desk).
      return def.path ? { ...def, view: undefined, tabs: [], isActive: () => false } : false;
    }
    const tabs = getVisibleTabs(NEW_AREAS.find((a) => a.id === def.areaId), ctx);
    // An item with its own page (`path`) shows for every role: /team forwards each role to what it may see (CMD-185).
    return (tabs.length > 0 || !!def.path) && { ...def, view: tabs[0]?.view, tabs, isActive: (v) => tabs.some((t) => t.view === v) };
  };
  return { items: NEW_ITEMS.map(resolve).filter(Boolean), footer: NEW_FOOTER.map(resolve).filter(Boolean) };
};

// Phone bottom bar (CMD-151, DESIGN-DIRECTION §6): the first four of these a role can see, in board order; everything else (and Settings) is under More.
// Only items that exist can show, so Inbox / Agents slot in when they are added to NEW_ITEMS (owner: Home, Inbox, Calendar, Agents).
// Move the Home pending-approvals badge to Inbox at that point (NewShellChrome).
export const PHONE_TAB_ORDER = ['home', 'inbox', 'calendar', 'agents', 'patients', 'money'];
export const getPhoneNav = (ctx) => {
  const { items, footer } = getNewNav(ctx);
  const tabs = PHONE_TAB_ORDER.map((id) => items.find((i) => i.id === id)).filter(Boolean).slice(0, 4);
  return { tabs, more: [...items.filter((i) => !tabs.includes(i)), ...footer] };
};
