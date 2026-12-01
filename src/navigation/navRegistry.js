import { MEMBERSHIP_ENABLED, VOUCHER_ENABLED, OUTREACH_ENABLED, NEW_SHELL_ENABLED } from '../lib/featureFlags';
import { isReportView } from '../pages/branch-manager-dashboard/components/Reports/reportRegistry';
import { isSettingsView } from '../pages/branch-manager-dashboard/components/Settings/settingsRegistry';

/**
 * The module registry: every top-level page of the app, who may open it, and how to get there.
 *
 * The sidebar is generated from this file. It is deliberately also the source the ⌘K "search or ask" palette and the
 * Assistant will read later, so they know every page, the roles / flags / Overall rules that gate it, and its `?view=` URL.
 * (Pages that live inside an area — report pages, settings pages, tabs — are described by that area's own registry:
 * Reports/reportRegistry.js, Settings/settingsRegistry.js, Area/areaTabsRegistry.js.)
 *
 * item: { id, label (string | ({staffLabelPlural}) => string), icon, view, roles, flag?, overallHidden?,
 *         activeViews?: string[]   - the item is also active on these views (e.g. the other tabs of its area)
 *         isActiveView?: (view)=>bool - same, for areas that have their own registry (Reports, Settings) }
 */
const ALL = ['staff', 'manager', 'admin', 'admin_viewer'];
const STAFF_UP = ['manager', 'admin', 'admin_viewer'];
const MGR_ADMIN = ['manager', 'admin'];
// practitioner (CMD-79): Calendar and Patients only. No Dashboard (money), Bookings, Reports, Money, Payroll or Settings.
const WITH_PRACTITIONER = (roles) => [...roles, 'practitioner'];
// CMD-76: the practitioner gets Home (their own patients and hand-offs only; the home_* SQL scopes them). ONLY with the new-shell flag:
// flag off, 'dashboard' is the old dashboard, which shows clinic money, so the practitioner must not gain it.
const DASHBOARD_ROLES = NEW_SHELL_ENABLED ? WITH_PRACTITIONER(ALL) : ALL;
// The views a practitioner may open (page guard in branch-manager-dashboard); anything else falls back to the calendar.
// The view a role opens when the URL has no ?view= (after sign-in too). With the new shell everyone starts the day from Home (PRODUCT-BRIEF §11);
// flag off it is today's rule: staff and practitioner open the calendar, the rest the dashboard. An explicit ?view= always wins.
export const landingView = (role) => (NEW_SHELL_ENABLED || !(role === 'staff' || role === 'practitioner') ? 'dashboard' : 'calendar');
// 'more' is the phone More page (CMD-151)
export const PRACTITIONER_VIEWS = NEW_SHELL_ENABLED ? ['dashboard', 'calendar', 'customers', 'more'] : ['calendar', 'customers'];

const flagged = (enabled, items) => (enabled ? items : []);

export const NAV_SECTIONS = [
  { id: 'main', label: null, items: [
    { id: 'dashboard', label: 'Home', icon: 'LayoutDashboard', view: 'dashboard', roles: DASHBOARD_ROLES },
    { id: 'calendar', label: 'Calendar', icon: 'CalendarDays', view: 'calendar', keywords: 'schedule diary appointments', roles: WITH_PRACTITIONER(ALL) },
    { id: 'reports', label: 'Reports', icon: 'BarChart3', view: 'all-reports', keywords: 'analytics insights', roles: STAFF_UP, isActiveView: isReportView },
  ] },
  { id: 'operations', label: 'Operations', items: [
    { id: 'bookings', label: 'Bookings', icon: 'ClipboardList', view: 'bookings', keywords: 'appointments all bookings list', roles: ALL,
      activeViews: ['bookings', 'new-booking', 'check-booking', 'collect-payment', 'new-membership', 'new-voucher'] },
    { id: 'customers', label: 'Patients', icon: 'Users', view: 'customers', keywords: 'patients customers clients', roles: WITH_PRACTITIONER(STAFF_UP) },
  ] },
  { id: 'sales', label: 'Sales', items: [
    { id: 'packages', label: 'Packages', icon: 'Layers', view: 'package-overview', keywords: 'sessions bundles', roles: MGR_ADMIN, activeViews: ['package-overview', 'packages'] },
    ...flagged(MEMBERSHIP_ENABLED, [
      { id: 'memberships', label: 'Memberships', icon: 'CreditCard', view: 'memberships', keywords: 'wallet tiers', roles: MGR_ADMIN, activeViews: ['memberships', 'membership-collection', 'wallet-usage'] },
    ]),
    ...flagged(VOUCHER_ENABLED, [
      { id: 'vouchers', label: 'Vouchers', icon: 'Ticket', view: 'voucher-overview', keywords: 'gift', roles: MGR_ADMIN, activeViews: ['voucher-overview', 'vouchers'] },
    ]),
  ] },
  { id: 'people', label: 'People', items: [ // the future HRMS module
    { id: 'dentists', label: ({ staffLabelPlural }) => staffLabelPlural || 'Staff', icon: 'Stethoscope', view: 'dentists', keywords: 'doctors team', roles: STAFF_UP },
    { id: 'attendance', label: 'Attendance', icon: 'Clock', view: 'attendance', keywords: 'check in leave', roles: STAFF_UP, overallHidden: true },
    { id: 'payroll', label: 'Payroll', icon: 'Banknote', view: 'payroll', keywords: 'salary wages pay', roles: ['admin', 'admin_viewer'] },
  ] },
  { id: 'marketing', label: 'Marketing', items: [
    ...flagged(OUTREACH_ENABLED, [
      { id: 'outreach', label: 'Outreach', icon: 'Megaphone', view: 'outreach', keywords: 'campaign messages', roles: ['admin'] },
    ]),
  ] },
];

// Pinned to the bottom of the nav column.
export const NAV_FOOTER = [
  { id: 'settings', label: 'Settings', icon: 'Settings', view: 'settings', keywords: 'preferences setup configuration', roles: STAFF_UP, isActiveView: isSettingsView },
];

export const navPath = (item, basePath) => `${basePath}?view=${item.view}`;

// Is `item` the current page? `view` is the `?view=` value, with the bare-URL landing already resolved by the caller.
export const isNavItemActive = (item, view) =>
  view === item.view || !!item.activeViews?.includes(view) || !!item.isActiveView?.(view);

/**
 * What a user may see. Sections with no visible items are dropped. A role that sees at most MAX_UNLABELLED items in total
 * (excluding the footer) gets no section labels — they are noise on a short list.
 */
export const MAX_UNLABELLED = 4;

export const getNav = ({ role, isOverall, transfersAvailable, staffLabelPlural }) => {
  const visible = (item) => item.roles.includes(role) && !(isOverall && item.overallHidden)
    && !(item.id === 'transfer-report' && transfersAvailable !== true);
  const resolve = (item) => ({ ...item, label: typeof item.label === 'function' ? item.label({ staffLabelPlural }) : item.label });

  const sections = NAV_SECTIONS
    .map((s) => ({ ...s, items: s.items.filter(visible).map(resolve) }))
    .filter((s) => s.items.length > 0);
  const footer = NAV_FOOTER.filter(visible).map(resolve);
  const total = sections.reduce((n, s) => n + s.items.length, 0);

  return { sections, footer, showLabels: total > MAX_UNLABELLED };
};
