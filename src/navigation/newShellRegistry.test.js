import { describe, it, expect, vi } from 'vitest';

// The new shell only exists when the flag is on; the registries read it at import time.
vi.mock('../lib/featureFlags', async (orig) => ({ ...(await orig()), NEW_SHELL_ENABLED: true, MEMBERSHIP_ENABLED: true, VOUCHER_ENABLED: true, OUTREACH_ENABLED: true }));

const { getNav } = await import('./navRegistry');
const { AREAS, getVisibleTabs } = await import('../pages/branch-manager-dashboard/components/Area/areaTabsRegistry');
const { getNewNav, getPhoneNav, itemHref } = await import('./newShellRegistry');
const { getVisibleSettings } = await import('../pages/branch-manager-dashboard/components/Settings/settingsRegistry');

const ROLES = ['staff', 'manager', 'admin', 'admin_viewer', 'practitioner'];

// Every view a role can open today: nav items (and the tabs of their areas), reachable by sidebar or tab.
const todayViews = (ctx) => {
  const nav = getNav(ctx);
  const views = new Set([...nav.sections.flatMap((s) => s.items), ...nav.footer].map((i) => i.view));
  AREAS.forEach((a) => getVisibleTabs(a, ctx).forEach((t) => views.add(t.view)));
  return views;
};
const newViews = (ctx) => {
  const { items, footer } = getNewNav(ctx);
  return new Set([...items, ...footer].flatMap((i) => [i.view, ...i.tabs.map((t) => t.view)]).filter(Boolean)); // Team's own page (/team) adds no dashboard view
};
const hasOutreach = (ctx) => getVisibleSettings({ role: ctx.role, isOverall: ctx.isOverall, enableChairs: true }).some((s) => s.view === 'outreach');

describe.each(ROLES)('new shell mapping, %s', (role) => {
  it.each([false, true])('opens exactly the pages today opens (all branches: %s)', (isOverall) => {
    const ctx = { role, isOverall, transfersAvailable: true, staffLabelPlural: 'Dentists' };
    const today = todayViews(ctx);
    const now = newViews(ctx);
    // Outreach moves into Settings (a Settings page, not a sidebar view).
    if (hasOutreach(ctx)) now.add('outreach');
    expect([...now].sort()).toEqual([...today].sort());
  });
});

describe('new shell sidebar', () => {
  const ctx = (role, isOverall = false) => ({ role, isOverall, transfersAvailable: true, staffLabelPlural: 'Dentists' });
  const ids = (role, o) => { const n = getNewNav(ctx(role, o)); return { items: n.items.map((i) => i.id), footer: n.footer.map((i) => i.id) }; };

  it('admin sees every item in the target order, Settings last', () => {
    expect(ids('admin')).toEqual({ items: ['home', 'calendar', 'patients', 'money', 'team', 'reports'], footer: ['settings'] });
  });
  // The ONE deliberate exception to "nobody gains a page" (CMD-76 brief §3): with the new shell the practitioner gets Home (own patients only).
  it('practitioner keeps Calendar and Patients and gains Home (the one exception); every role gets Team (CMD-185)', () => {
    expect(ids('practitioner')).toEqual({ items: ['home', 'calendar', 'patients', 'team'], footer: [] });
  });
  it('every role gets Patients, which opens /patients (its own page), including front desk that has no old CRM page', () => {
    ROLES.forEach((r) => {
      const p = getNewNav(ctx(r)).items.find((i) => i.id === 'patients');
      expect(p).toBeTruthy();
      expect(itemHref(p, 'bright-smile', '/bright-smile/dashboard')).toBe('/bright-smile/patients');
    });
    expect(ids('staff')).toEqual({ items: ['home', 'calendar', 'patients', 'team'], footer: [] });
  });
  it('never shows Inbox or Agents', () => {
    expect(ids('admin').items).not.toContain('inbox');
    expect(ids('admin').items).not.toContain('agents');
  });
  it('Calendar tabs: Calendar then today\'s Bookings tabs, in order', () => {
    const tabs = getNewNav(ctx('staff')).items.find((i) => i.id === 'calendar').tabs.map((t) => t.view);
    expect(tabs).toEqual(['calendar', 'bookings', 'new-booking', 'check-booking', 'collect-payment', 'new-membership', 'new-voucher']);
  });
  it('old URLs light up their new parent', () => {
    const nav = getNewNav(ctx('admin'));
    const active = (v) => nav.items.find((i) => i.isActive(v))?.id;
    expect(active('payroll')).toBe('team');
    expect(active('attendance')).toBe('team');
    expect(active('bookings')).toBe('calendar');
    expect(active('vouchers')).toBe('money');
    expect(active('all-reports')).toBe('reports');
  });
  it('Outreach is the last Settings page for admin only', () => {
    expect(hasOutreach(ctx('admin'))).toBe(true);
    expect(hasOutreach(ctx('manager'))).toBe(false);
  });
});

describe('phone bottom bar', () => {
  const ctx = (role, isOverall = false) => ({ role, isOverall, transfersAvailable: true, staffLabelPlural: 'Dentists' });
  const phone = (role) => { const n = getPhoneNav(ctx(role)); return { tabs: n.tabs.map((i) => i.id), more: n.more.map((i) => i.id) }; };
  it('owner and manager: Home, Calendar, Patients, Money; the rest and Settings under More', () => {
    ['admin', 'manager'].forEach((r) => expect(phone(r)).toEqual({ tabs: ['home', 'calendar', 'patients', 'money'], more: ['team', 'reports', 'settings'] }));
  });
  it('view-only admin has no Money page today, so only three tabs', () => {
    expect(phone('admin_viewer')).toEqual({ tabs: ['home', 'calendar', 'patients'], more: ['team', 'reports', 'settings'] });
  });
  it('front desk: Home, Calendar, Patients, Team under More (CMD-101: Patients has its own page); practitioner: Home, Calendar, Patients, Team under More', () => {
    expect(phone('staff')).toEqual({ tabs: ['home', 'calendar', 'patients'], more: ['team'] });
    expect(phone('practitioner')).toEqual({ tabs: ['home', 'calendar', 'patients'], more: ['team'] });
  });
  it.each(ROLES)('no page is lost: tabs + More open what the sidebar opens (%s)', (role) => {
    const n = getPhoneNav(ctx(role));
    const all = getNewNav(ctx(role));
    expect([...n.tabs, ...n.more].map((i) => i.id).sort()).toEqual([...all.items, ...all.footer].map((i) => i.id).sort());
  });
});
