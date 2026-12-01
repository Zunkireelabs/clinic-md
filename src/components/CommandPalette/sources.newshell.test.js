import { describe, it, expect, vi } from 'vitest';

// CMD-226: with the new shell the area tab row is gone, so the palette is the way to the four booking views.
vi.mock('../../lib/featureFlags', async (orig) => ({ ...(await orig()), NEW_SHELL_ENABLED: true }));
vi.mock('../../services/api', () => ({ searchCustomers: vi.fn(), searchBookings: vi.fn() }));

const { matchLocal } = await import('./sources');

const labels = (role, q) => { const r = matchLocal(q, { role, isOverall: false, transfersAvailable: false, staffLabelPlural: 'Dentists', enableChairs: true, basePath: '/o/dashboard', orgSlug: 'o' }); return [...r.pages, ...r.actions].map((x) => x.view); };

describe('palette reaches the booking views with the new shell', () => {
  it.each([
    ['staff', 'all bookings', 'bookings'],
    ['staff', 'new booking', 'new-booking'],
    ['staff', 'check booking', 'check-booking'],
    ['staff', 'collect payment', 'collect-payment'],
    ['manager', 'all bookings', 'bookings'],
    ['manager', 'new booking', 'new-booking'],
    ['manager', 'check booking', 'check-booking'],
    ['admin', 'check booking', 'check-booking'],
  ])('%s: "%s" -> %s', (role, q, view) => { expect(labels(role, q)).toContain(view); });
});
