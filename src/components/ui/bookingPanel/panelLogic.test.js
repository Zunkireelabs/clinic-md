import { describe, it, expect } from 'vitest';
import { formatTimeRange, getPanelSubline, formatWhen, formatClockAfter } from './panelFormat';
import {
  hasBookingStarted, getNextStatuses, getBookingFlags, getDiscountLimits,
  resolveDiscountRows, getDiscountSummary, getCheckInState, getArrival, nepalToday, getDiscountView,
} from './panelLogic';

const b = (o = {}) => ({ status: 'pending', paymentStatus: 'unpaid', isLocked: false, ...o });

describe('getNextStatuses', () => {
  it('pending/confirmed/in-progress transitions; terminal states have none', () => {
    expect(getNextStatuses('pending')).toEqual(['confirmed', 'cancelled', 'no show']);
    expect(getNextStatuses('confirmed')).toEqual(['in-progress', 'cancelled', 'no show']);
    expect(getNextStatuses('in-progress')).toEqual(['completed']);
    for (const s of ['completed', 'cancelled', 'no show', 'weird']) expect(getNextStatuses(s)).toEqual([]);
  });
});

describe('hasBookingStarted (no-show gate)', () => {
  const bk = { date: '2026-12-01', startTime: '10:00:00' };
  it('false before, true at and after the start', () => {
    expect(hasBookingStarted(bk, new Date('2026-12-01T09:59:59'))).toBe(false);
    expect(hasBookingStarted(bk, new Date('2026-12-01T10:00:00'))).toBe(true);
    expect(hasBookingStarted(bk, new Date('2026-12-02T00:00:00'))).toBe(true);
  });
  it('false when date or time missing', () => {
    expect(hasBookingStarted({}, new Date())).toBe(false);
    expect(hasBookingStarted(null, new Date())).toBe(false);
  });
});

describe('getBookingFlags', () => {
  it('terminal statuses block mutation and assignment, label Rebook', () => {
    for (const status of ['completed', 'cancelled', 'no show']) {
      const f = getBookingFlags(b({ status }));
      expect(f).toMatchObject({ isTerminal: true, isMutationBlocked: true, isAssignmentBlocked: true, rebookLabel: 'Rebook' });
    }
  });
  it('in-progress blocks edit + assignment but still allows pay and discount', () => {
    const f = getBookingFlags(b({ status: 'in-progress' }));
    expect(f).toMatchObject({ isMutationBlocked: true, isAssignmentBlocked: true, canPay: true, canDiscount: true, rebookLabel: 'Reschedule' });
  });
  it('paid blocks edit, pay and discount but NOT assignment', () => {
    const f = getBookingFlags(b({ status: 'confirmed', paymentStatus: 'paid' }));
    expect(f).toMatchObject({ isMutationBlocked: true, isAssignmentBlocked: false, canPay: false, canDiscount: false });
  });
  it('partial stays payable and discountable', () => {
    expect(getBookingFlags(b({ status: 'confirmed', paymentStatus: 'partial' }))).toMatchObject({ canPay: true, canDiscount: true });
  });
  it('day-locked blocks everything', () => {
    expect(getBookingFlags(b({ status: 'confirmed', isLocked: true }))).toMatchObject({
      isMutationBlocked: true, isAssignmentBlocked: true, canPay: false, canDiscount: false,
    });
  });
  it('pending cannot be paid; completed unpaid can; cancelled/no show cannot be discounted', () => {
    expect(getBookingFlags(b({ status: 'pending' })).canPay).toBe(false);
    expect(getBookingFlags(b({ status: 'completed' })).canPay).toBe(true);
    expect(getBookingFlags(b({ status: 'completed' })).canDiscount).toBe(true);
    expect(getBookingFlags(b({ status: 'cancelled' })).canDiscount).toBe(false);
    expect(getBookingFlags(b({ status: 'no show' })).canDiscount).toBe(false);
  });
  it('primary status target follows the flow', () => {
    expect(getBookingFlags(b({ status: 'pending' })).primaryStatusTarget).toBe('confirmed');
    expect(getBookingFlags(b({ status: 'confirmed' })).primaryStatusTarget).toBe('in-progress');
    expect(getBookingFlags(b({ status: 'in-progress' })).primaryStatusTarget).toBe('completed');
    expect(getBookingFlags(b({ status: 'completed' })).primaryStatusTarget).toBe(null);
  });
});

describe('getDiscountLimits', () => {
  it('staff 50 cap/50 direct; manager+admin 100/100', () => {
    expect(getDiscountLimits('staff')).toEqual({ limitLabel: '50%', hardCap: 50, maxPercent: 50 });
    expect(getDiscountLimits('manager')).toEqual({ limitLabel: '100%', hardCap: 100, maxPercent: 100 });
    expect(getDiscountLimits('admin')).toEqual({ limitLabel: '100%', hardCap: 100, maxPercent: 100 });
  });
  it('unknown role: 50 direct but 100 cap (as before)', () => {
    expect(getDiscountLimits('admin_viewer')).toEqual({ limitLabel: '50%', hardCap: 100, maxPercent: 50 });
  });
});

describe('resolveDiscountRows (money)', () => {
  const rowBases = { a: 1000, b: 500, c: 500 };
  it('percentage: same % on each row base, rounded to 2dp', () => {
    const { resolveRow } = resolveDiscountRows({ checkedRowIds: ['a', 'b'], rowBases, overrides: {}, discountType: 'percentage', discountValue: '10' });
    expect(resolveRow('a')).toMatchObject({ amount: 100, effPercent: 10, hasOverride: false });
    expect(resolveRow('b').amount).toBe(50);
  });
  it('fixed: prorated across the pool so the total equals the value', () => {
    const { resolveRow, pooledBase } = resolveDiscountRows({ checkedRowIds: ['a', 'b', 'c'], rowBases, overrides: {}, discountType: 'fixed', discountValue: '200' });
    expect(pooledBase).toBe(2000);
    const total = ['a', 'b', 'c'].reduce((s, id) => s + resolveRow(id).amount, 0);
    expect(total).toBe(200);
    expect(resolveRow('a').amount).toBe(100);
  });
  it('fixed with an override: override row takes its own amount and leaves the pool', () => {
    const { resolveRow, pooledBase, overriddenRowIds } = resolveDiscountRows({ checkedRowIds: ['a', 'b'], rowBases, overrides: { a: '300' }, discountType: 'fixed', discountValue: '50' });
    expect(overriddenRowIds).toEqual(['a']);
    expect(pooledBase).toBe(500);
    expect(resolveRow('a')).toMatchObject({ amount: 300, hasOverride: true });
    expect(resolveRow('b').amount).toBe(50);
  });
  it('percentage with an override uses the row rate', () => {
    const { resolveRow } = resolveDiscountRows({ checkedRowIds: ['a', 'b'], rowBases, overrides: { b: '20' }, discountType: 'percentage', discountValue: '10' });
    expect(resolveRow('a').amount).toBe(100);
    expect(resolveRow('b').amount).toBe(100);
  });
  it('empty-string override is ignored; zero base gives 0 effPercent; empty pool gives 0', () => {
    const r = resolveDiscountRows({ checkedRowIds: ['z'], rowBases: { z: 0 }, overrides: { z: '' }, discountType: 'fixed', discountValue: '50' });
    expect(r.overriddenRowIds).toEqual([]);
    expect(r.resolveRow('z')).toMatchObject({ amount: 0, effPercent: 0 });
  });
  it('rounds to 2dp', () => {
    const { resolveRow } = resolveDiscountRows({ checkedRowIds: ['x'], rowBases: { x: 333 }, overrides: {}, discountType: 'percentage', discountValue: '7.5' });
    expect(resolveRow('x').amount).toBe(24.98);
  });
});

describe('getDiscountSummary (cap / approver routing)', () => {
  const sum = (role, value, type = 'percentage') => {
    const checkedRowIds = ['a'];
    const { resolveRow } = resolveDiscountRows({ checkedRowIds, rowBases: { a: 1000 }, overrides: {}, discountType: type, discountValue: value });
    return getDiscountSummary({ checkedRowIds, resolveRow, limits: getDiscountLimits(role) });
  };
  it('no input: nothing exceeded', () => {
    expect(sum('staff', '')).toMatchObject({ hasInput: false, exceedsCap: false, exceedsLimit: false, previewAmount: 0 });
  });
  it('staff 50% is fine, 51% is over the hard cap (blocked, not routable)', () => {
    expect(sum('staff', '50')).toMatchObject({ exceedsCap: false, exceedsLimit: false, previewAmount: 500 });
    expect(sum('staff', '51')).toMatchObject({ exceedsCap: true, exceedsLimit: false });
  });
  it('manager up to 100% direct; nothing routable', () => {
    expect(sum('manager', '100')).toMatchObject({ exceedsCap: false, exceedsLimit: false });
  });
  it('unknown role over 50% is routable to an approver', () => {
    expect(sum('admin_viewer', '60')).toMatchObject({ exceedsCap: false, exceedsLimit: true });
  });
  it('no checked rows gives 0', () => {
    expect(getDiscountSummary({ checkedRowIds: [], resolveRow: () => ({}), limits: getDiscountLimits('staff') })).toMatchObject({ effPercent: 0, hasInput: false, previewAmount: 0 });
  });
});

describe('check in (migration 041)', () => {
  const T = '2031-03-01';
  const c = (o = {}) => b({ status: 'confirmed', date: T, arrivedAt: null, checkInSupported: true, ...o });
  it('nepalToday is the Kathmandu date, zero padded', () => {
    expect(nepalToday(new Date(2031, 0, 5, 23, 59))).toBe('2031-01-05');
  });
  it('Confirmed, today, not arrived -> check-in', () => expect(getCheckInState(c(), T)).toBe('check-in'));
  it('Confirmed, other day -> null (today only)', () => {
    expect(getCheckInState(c({ date: '2031-03-08' }), T)).toBeNull();
    expect(getCheckInState(c({ date: '2031-02-28' }), T)).toBeNull();
  });
  it('arrived while Confirmed -> arrived, even if the day has moved on', () => {
    expect(getCheckInState(c({ arrivedAt: '2031-03-01T06:00:00Z' }), T)).toBe('arrived');
    expect(getCheckInState(c({ arrivedAt: '2031-02-28T06:00:00Z', date: '2031-02-28' }), T)).toBe('arrived');
  });
  it('Pending shows Confirm, not Check in; later statuses and closed days show neither', () => {
    for (const status of ['pending', 'in-progress', 'completed', 'cancelled', 'no show']) expect(getCheckInState(c({ status }), T)).toBeNull();
    expect(getCheckInState(c({ isLocked: true }), T)).toBeNull();
  });
  it('hidden when 041 is not applied (no arrived_at column)', () => {
    expect(getCheckInState(c({ checkInSupported: false }), T)).toBeNull();
    expect(getCheckInState(null, T)).toBeNull();
  });
});

describe('no-show after arrival', () => {
  it('is offered before check in and withheld once arrivedAt is set', () => {
    expect(getBookingFlags(b({ status: 'confirmed' })).nextStatuses).toContain('no show');
    expect(getBookingFlags(b({ status: 'confirmed', arrivedAt: '2031-03-01T06:00:00Z' })).nextStatuses).toEqual(['in-progress', 'cancelled']);
    expect(getBookingFlags(b({ status: 'pending' })).nextStatuses).toContain('no show');
  });
});

describe('panel header subline', () => {
  it('formats time ranges across am/pm', () => {
    expect(formatTimeRange('12:15:00', 45)).toBe('12:15–1:00pm');
    expect(formatTimeRange('11:30', 45)).toBe('11:30am–12:15pm');
    expect(formatTimeRange('09:00', 0)).toBe('9:00am');
    expect(formatTimeRange('', 30)).toBe('');
  });
  it('joins day, time, practitioners and chair, skipping what is missing', () => {
    const bk = { date: '2026-11-24', time: '12:15', duration: '45 min', dentists: [{ name: 'Dr. Ritu Joshi' }], chairName: 'Chair 2' };
    expect(getPanelSubline(bk)).toBe('Tue 24 Nov · 12:15–1:00pm · Dr. Ritu Joshi · Chair 2');
    expect(getPanelSubline({ date: '2026-11-24', time: '12:15', duration: '', dentists: [], dentist: null })).toBe('Tue 24 Nov · 12:15pm');
  });
});

describe('getDiscountView', () => {
  const d = (o = {}) => b({ status: 'confirmed', discountAmount: 0, discountStatus: 'none', ...o });
  it('closed with a reason: paid, locked day, cancelled, no-show', () => {
    expect(getDiscountView(d({ paymentStatus: 'paid' })).why).toBe('paid');
    expect(getDiscountView(d({ isLocked: true })).why).toBe('locked');
    expect(getDiscountView(d({ status: 'cancelled' })).why).toBe('cancelled');
    expect(getDiscountView(d({ status: 'no show' })).why).toBe('no-show');
    expect(getDiscountView(d({ status: 'cancelled' })).view).toBe('closed');
  });
  it('closed wins over an applied or pending discount', () => {
    const v = getDiscountView(d({ paymentStatus: 'paid', discountAmount: 500, discountStatus: 'approved' }));
    expect(v).toMatchObject({ view: 'closed', waiting: false, applied: false });
  });
  it('open with a waiting section when this booking or a sibling has a pending request (not counted as applied)', () => {
    expect(getDiscountView(d({ discountStatus: 'pending', discountAmount: 850 }))).toEqual({ view: 'open', waiting: true, applied: false });
    expect(getDiscountView(d(), [{ discount_status: 'pending', discount_amount: 100 }])).toEqual({ view: 'open', waiting: true, applied: false });
  });
  it('open with an applied section when an approved discount sits on this booking or a sibling', () => {
    expect(getDiscountView(d({ discountAmount: 350, discountStatus: 'approved' }))).toEqual({ view: 'open', waiting: false, applied: true });
    expect(getDiscountView(d(), [{ discount_status: 'approved', discount_amount: 150 }])).toEqual({ view: 'open', waiting: false, applied: true });
  });
  it('plain open form otherwise; a partly paid booking can still be discounted', () => {
    expect(getDiscountView(d())).toEqual({ view: 'open', waiting: false, applied: false });
    expect(getDiscountView(d({ paymentStatus: 'partial' })).view).toBe('open');
  });
});

describe('formatWhen', () => {
  it('Kathmandu day and 12-hour time', () => {
    expect(formatWhen('2026-12-01T06:17:00Z')).toBe('1 Dec, 12:02 pm');
    expect(formatWhen(null)).toBe('');
  });
});

describe('arrival line vs Undo', () => {
  const T = '2031-03-01';
  const a = (o = {}) => b({ status: 'confirmed', date: T, arrivedAt: '2031-03-01T06:00:00Z', checkInSupported: true, ...o });
  it('shown in every status once arrivedAt is set; undoable only Confirmed + today + day open', () => {
    expect(getArrival(a(), T)).toEqual({ shown: true, undoable: true });
    for (const status of ['in-progress', 'completed', 'cancelled', 'no show']) expect(getArrival(a({ status }), T)).toEqual({ shown: true, undoable: false });
    expect(getArrival(a({ isLocked: true }), T)).toEqual({ shown: true, undoable: false });
    expect(getArrival(a({ date: '2031-02-28' }), T)).toEqual({ shown: true, undoable: false });
  });
  it('nothing without arrivedAt or when 041 is not applied', () => {
    expect(getArrival(a({ arrivedAt: null }), T)).toEqual({ shown: false, undoable: false });
    expect(getArrival(a({ checkInSupported: false }), T)).toEqual({ shown: false, undoable: false });
  });
});

describe('formatClockAfter', () => {
  it('adds minutes and formats 12-hour', () => {
    expect(formatClockAfter('12:15:00', 60)).toBe('1:15 pm');
    expect(formatClockAfter('11:30', 45)).toBe('12:15 pm');
    expect(formatClockAfter('', 30)).toBe('');
  });
});
