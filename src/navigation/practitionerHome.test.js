import { describe, it, expect, vi, beforeEach } from 'vitest';

// CMD-76: the practitioner gets Home ONLY with the new-shell flag. Flag off, ?view=dashboard is the old dashboard (clinic money): it must stay out of reach.
const load = async (flag) => {
  vi.resetModules();
  vi.doMock('../lib/featureFlags', async (orig) => ({ ...(await orig()), NEW_SHELL_ENABLED: flag }));
  return import('./navRegistry');
};
const ctx = { role: 'practitioner', isOverall: false, transfersAvailable: true, staffLabelPlural: 'Dentists' };
const views = (nav) => [...nav.sections.flatMap((s) => s.items), ...nav.footer].map((i) => i.view);

describe('practitioner access to the dashboard view', () => {
  beforeEach(() => vi.resetModules());

  it('flag on: the practitioner can open Home', async () => {
    const m = await load(true);
    expect(m.PRACTITIONER_VIEWS).toContain('dashboard');
    expect(views(m.getNav(ctx))).toContain('dashboard');
  });

  it('flag off: ?view=dashboard still redirects (not allowed, not in the nav)', async () => {
    const m = await load(false);
    expect(m.PRACTITIONER_VIEWS).toEqual(['calendar', 'customers']);
    expect(views(m.getNav(ctx))).not.toContain('dashboard');
  });

  it('no other role changes with the flag', async () => {
    for (const role of ['staff', 'manager', 'admin', 'admin_viewer']) {
      const c = { ...ctx, role };
      expect(views((await load(true)).getNav(c))).toEqual(views((await load(false)).getNav(c)));
    }
  });

  it('landing: flag on, every role starts from Home; flag off, staff and practitioner keep the calendar', async () => {
    const on = await load(true); const off = await load(false);
    for (const role of ['staff', 'manager', 'admin', 'admin_viewer', 'practitioner']) expect(on.landingView(role)).toBe('dashboard');
    expect(off.landingView('staff')).toBe('calendar');
    expect(off.landingView('practitioner')).toBe('calendar');
    expect(off.landingView('manager')).toBe('dashboard');
    expect(off.landingView('admin')).toBe('dashboard');
  });
});
