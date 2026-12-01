// Pure status + money rules of the booking panel, moved verbatim out of BookingActionModal.jsx
// (CMD-154 split, no behaviour change). Pinned by panelLogic.test.js.

export function getNepalNow() {
  return new Date(new Date().toLocaleString('en-US', { timeZone: 'Asia/Kathmandu' }));
}

// True when `date` + "HH:MM" is before `now` (Kathmandu clock): a day before today, or earlier today.
export function isPastSlot(date, hhmm, now = getNepalNow()) {
  if (!date || !hhmm) return false;
  const pad = (n) => String(n).padStart(2, '0');
  const today = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
  if (date !== today) return date < today;
  const [h, m] = String(hhmm).slice(0, 5).split(':').map(Number);
  return h * 60 + m < now.getHours() * 60 + now.getMinutes();
}

// "No Show" only becomes selectable once the booking's scheduled start time
// has passed — otherwise staff could mark a client a no-show before they were
// even due.
export function hasBookingStarted(booking, now = getNepalNow()) {
  if (!booking?.date || !booking?.startTime) return false;
  const start = new Date(`${booking.date}T${booking.startTime}`);
  return now >= start;
}

// Kathmandu calendar date as YYYY-MM-DD (never the browser's own date).
export function nepalToday(now = getNepalNow()) {
  const p = (n) => String(n).padStart(2, '0');
  return `${now.getFullYear()}-${p(now.getMonth() + 1)}-${p(now.getDate())}`;
}

// Patient check in (migration 041, CMD-216). 'check-in' = the button shows; 'arrived' = already checked in (undo link shows); null = neither.
// `checkInSupported` is false when the booking row has no arrived_at column, i.e. 041 is not applied on this database: the panel then hides it all.
// The arrival line vs the Undo link are different things: the line shows whenever arrivedAt is set (any status, even Cancelled or No-show);
// Undo only while it is still a mistake that can be taken back: Confirmed, today, day open (the server also refuses otherwise).
export function getArrival(booking, today = nepalToday()) {
  if (!booking || booking.checkInSupported === false || !booking.arrivedAt) return { shown: false, undoable: false };
  return { shown: true, undoable: booking.status === 'confirmed' && !booking.isLocked && booking.date === today };
}

export function getCheckInState(booking, today = nepalToday()) {
  if (!booking || booking.checkInSupported === false || booking.status !== 'confirmed' || booking.isLocked) return null;
  if (booking.arrivedAt) return 'arrived';
  return booking.date === today ? 'check-in' : null;
}

// Valid next-status transitions (lowercase UI values)
export function getNextStatuses(currentStatus) {
  const transitions = {
    'pending': ['confirmed', 'cancelled', 'no show'],
    'confirmed': ['in-progress', 'cancelled', 'no show'],
    'in-progress': ['completed'],
  };
  return transitions[currentStatus] || [];
}

// What each status / lock / payment state allows. Same expressions the panel used inline.
export function getBookingFlags(booking) {
  const isTerminal = ['completed', 'cancelled', 'no show'].includes(booking.status);
  const isLocked = booking.isLocked || false;
  const isSettled = booking.paymentStatus === 'paid';
  const isTreatmentStarted = booking.status === 'in-progress';
  return {
    isTerminal,
    isLocked,
    isSettled,
    isTreatmentStarted,
    // Clicking Start locks everything except Discount/Payment; being paid locks those too.
    isMutationBlocked: isTerminal || isLocked || isTreatmentStarted || isSettled,
    // Dentist/chair lock once treatment starts (or terminal/day-closed), NOT merely because paid.
    isAssignmentBlocked: isTerminal || isLocked || isTreatmentStarted,
    rebookLabel: isTerminal ? 'Rebook' : 'Reschedule',
    // A patient who has arrived (checked in) can't be marked a no-show.
    nextStatuses: getNextStatuses(booking.status).filter((st) => !(st === 'no show' && booking.arrivedAt)),
    // Payment also allowed on Completed; only day-lock and already-paid block it.
    canPay: ['confirmed', 'in-progress', 'completed'].includes(booking.status) && booking.paymentStatus !== 'paid' && !isLocked,
    // 'partial' stays discountable; paid is locked.
    canDiscount: booking.paymentStatus !== 'paid' && !isLocked && !['cancelled', 'no show'].includes(booking.status),
    // The status the footer's primary button moves to (null when none).
    primaryStatusTarget: booking.status === 'pending' ? 'confirmed' : booking.status === 'confirmed' ? 'in-progress' : booking.status === 'in-progress' ? 'completed' : null,
  };
}

// What the panel's Discount tab shows. 'closed' = no form at all (fully paid, day closed, cancelled, no-show; `why` says which).
// 'open' = the apply form, with a Waiting section above it when a request is pending and an Applied section when an approved discount exists
// (the form stays usable: overwriting in place and discounting siblings work as before).
export function getDiscountView(booking, relatedBookings = []) {
  const { canDiscount, isLocked } = getBookingFlags(booking);
  if (!canDiscount) {
    const why = booking.paymentStatus === 'paid' ? 'paid' : isLocked ? 'locked' : booking.status === 'cancelled' ? 'cancelled' : booking.status === 'no show' ? 'no-show' : 'other';
    return { view: 'closed', why, waiting: false, applied: false };
  }
  const siblings = relatedBookings || [];
  const waiting = booking.discountStatus === 'pending' || siblings.some((r) => r.discount_status === 'pending');
  const applied = (Number(booking.discountAmount) > 0 && booking.discountStatus !== 'pending') || siblings.some((r) => Number(r.discount_amount) > 0 && r.discount_status !== 'pending');
  return { view: 'open', waiting, applied };
}

// TEMPORARY (2026-08-31): staff direct-apply limit raised from 15% to 50%; see DISCOUNT_LIMITS in services/api.js.
export function getDiscountLimits(userRole) {
  return {
    limitLabel: userRole === 'admin' ? '100%' : userRole === 'manager' ? '100%' : '50%',
    hardCap: userRole === 'staff' ? 50 : 100,
    maxPercent: userRole === 'admin' ? 100 : userRole === 'manager' ? 100 : 50,
  };
}

// Per-row discount resolution. Every checked booking resolves from its own override, or from the
// shared type/value (a fixed NPR amount is prorated over the non-overridden "pool").
// `rowBases` = { [bookingId]: base amount }, `checkedRowIds` = ids selected, in order.
export function resolveDiscountRows({ checkedRowIds, rowBases, overrides, discountType, discountValue }) {
  const overriddenRowIds = checkedRowIds.filter((id) => overrides[id] !== undefined && overrides[id] !== '');
  const pooledBase = checkedRowIds
    .filter((id) => !overriddenRowIds.includes(id))
    .reduce((s, id) => s + (rowBases[id] || 0), 0);
  const resolveRow = (id) => {
    const rowBase = rowBases[id] || 0;
    const hasOverride = overriddenRowIds.includes(id);
    const value = Number(hasOverride ? overrides[id] : discountValue) || 0;
    let amount;
    if (discountType === 'percentage') {
      amount = Math.round(rowBase * value / 100 * 100) / 100;
    } else if (hasOverride) {
      amount = value;
    } else {
      const pct = pooledBase > 0 ? value / pooledBase : 0;
      amount = Math.round(rowBase * pct * 100) / 100;
    }
    const effPercent = rowBase > 0 ? (amount / rowBase) * 100 : 0;
    return { value, amount, base: rowBase, effPercent, hasOverride };
  };
  return { overriddenRowIds, pooledBase, resolveRow };
}

// Cap / limit flags shown under the discount form.
export function getDiscountSummary({ checkedRowIds, resolveRow, limits }) {
  const rows = checkedRowIds.map((id) => resolveRow(id));
  const effPercent = rows.length > 0 ? Math.max(...rows.map((r) => r.effPercent)) : 0;
  const hasInput = rows.some((r) => r.value > 0);
  const exceedsCap = hasInput && effPercent > limits.hardCap;
  return {
    effPercent,
    hasInput,
    exceedsCap,
    // Routable request range only — above the hard cap it's blocked, not requestable.
    exceedsLimit: hasInput && effPercent > limits.maxPercent && !exceedsCap,
    previewAmount: rows.reduce((s, r) => s + r.amount, 0),
  };
}
