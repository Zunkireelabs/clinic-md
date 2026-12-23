import { undoActionFor } from '../components/ui/bookingPanel/historyLogic';
import { supabase, supabaseCustomer } from '../lib/supabase';
import { transformMembership, transformMemberships, toTitleCase } from './bookingTransformers';
import { capture } from '../lib/analytics';
import { MEMBERSHIP_ENABLED, CUSTOMER_REFERRALS_ENABLED, VOUCHER_ENABLED } from '../lib/featureFlags';
import { toE164, samePhone } from '../utils/phone';
import { consultationAiError } from '../utils/consultationAiError';
import { isAfterCheckout } from './dentistBranchWindow';
import { runAction } from './actions';
import { expandBlockOccurrences } from '../utils/blockRecurrence';
import { dedupeTransfersByKey, sortTransfersByTime } from './transferDedup';
import { transferWindowOccurrencesForDate } from '../utils/transferOccurrences';
import { buildPatientDirectory, localISO } from '../utils/patientDirectory';
import { summarizeMoney, classifyBooking, roundMoney, paidPaisa } from '../utils/bookingMoney';

// PostgREST puts .in() lists in the URL, which breaks (and supabase-js then retries the network error with backoff,
// ~7s) once it gets long — so id lists are always sent in chunks of at most this many.
const IN_CHUNK = 100;
const inChunks = async (ids, run) => {
  const results = [];
  for (let i = 0; i < ids.length; i += IN_CHUNK) {
    const { data, error } = await run(ids.slice(i, i + IN_CHUNK));
    if (error) throw error;
    results.push(...(data || []));
  }
  return results;
};
// Optional enrichment must never hold the calendar up: resolve to `fallback` if it takes longer than `ms`.
const failOpenAfter = (promise, ms, fallback) =>
  Promise.race([promise, new Promise((resolve) => setTimeout(() => resolve(fallback), ms))]);

// Sentinel "branch" meaning "all branches in the admin's org" (the Overall view).
// Admin RLS is already org-scoped, so dropping the per-branch filter for this value
// returns exactly the org's rows across every branch (never other orgs).
export const OVERALL_BRANCH_ID = '__overall__';
export const isOverallBranch = (branchId) => branchId === OVERALL_BRANCH_ID;

// MVP: single branch — resolve mock branch IDs to real DB UUID
function resolveBranchId(branchId) {
  if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(branchId)) {
    return branchId;
  }
  return 'b0000000-0000-0000-0000-000000000001';
}

// Conditionally apply a branch_id equality filter to a Supabase query builder.
// In the Overall view (sentinel branchId) the filter is omitted so org-wide RLS applies.
// NOTE: never route the sentinel through resolveBranchId — it would coerce to a default branch.
function withBranch(query, branchId, col = 'branch_id') {
  return isOverallBranch(branchId) ? query : query.eq(col, resolveBranchId(branchId));
}

function addMinutesToTime(timeStr, minutes) {
  const [h, m] = timeStr.split(':').map(Number);
  const total = h * 60 + m + minutes;
  const newH = Math.floor(total / 60) % 24; // Handle midnight overflow
  const newM = total % 60;
  return `${String(newH).padStart(2, '0')}:${String(newM).padStart(2, '0')}`;
}

// ============================================================
// Phase 6: Centralized Lifecycle Helpers
// ============================================================

const TERMINAL_STATUSES = ['Completed', 'Cancelled', 'No Show'];

const DISCOUNT_LIMITS = {
  // TEMPORARY (2026-08-31): raised from 0.15 to match STAFF_REQUEST_CEILING, so staff
  // can direct-apply up to 50% with no manager approval step. Revert by setting this
  // back to 0.15 — the request-to-manager path (STAFF_REQUEST_CEILING below) reactivates
  // automatically once this drops below it again.
  staff:        0.50,
  manager:      1.00, // 100%
  admin:        1.00, // 100%
  admin_viewer: 0,    // view-only role — RLS blocks writes regardless, this is just a safe default
  practitioner: 0,    // CMD-79: no discounts (no money access)
};

// Staff can request a discount up to this band (above their direct-apply limit).
// Manager/admin direct-apply is bounded by DISCOUNT_LIMITS above.
const STAFF_REQUEST_CEILING = 0.50;

/**
 * Fetch authenticated user + profile in one call.
 * Returns { user, profile } or a structured error.
 */
async function getAuthenticatedUser() {
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) {
    return { user: null, profile: null, error: { code: 'UNAUTHENTICATED', message: 'You must be logged in.' } };
  }
  const { data: profile, error: profileError } = await supabase
    .from('users')
    .select('id, role, branch_id, org_id, full_name')
    .eq('id', user.id)
    .single();

  if (profileError) {
    return { user, profile: null, error: { code: 'PROFILE_ERROR', message: 'Could not load user profile.' } };
  }
  return { user, profile, error: null };
}

/**
 * Centralized booking mutation validator.
 * Checks: lock, completed immutability, terminal status.
 * Returns null if valid, or a structured error object.
 */
export function getChairCapacity(chair) {
  return chair?.capacity ?? 1;
}

function validateBookingMutation(booking) {
  if (booking.is_locked) {
    return { code: 'DAY_LOCKED', message: 'This day has been closed. No further modifications allowed.' };
  }
  if (TERMINAL_STATUSES.includes(booking.status)) {
    return { code: 'BOOKING_IMMUTABLE', message: `${booking.status} bookings cannot be modified.` };
  }
  return null;
}

// ============================================================
// Read-only queries
// ============================================================

export async function fetchTreatments(branchId) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError || !profile?.org_id) {
      console.warn('[API] fetchTreatments: No authenticated user or org_id', authError);
      return { data: [], error: null };
    }

    const { data, error } = await supabase
      .from('treatments')
      .select('id, name, duration_minutes, price_npr, description, image_url, category')
      .eq('org_id', profile.org_id)
      .eq('is_active', true)
      .order('name');

    if (error) throw error;

    const resolvedBranchId = resolveBranchId(branchId || profile.branch_id);
    if (resolvedBranchId && data) {
      const { data: branch } = await supabase
        .from('branches')
        .select('excluded_treatment_categories')
        .eq('id', resolvedBranchId)
        .single();
      const excluded = branch?.excluded_treatment_categories;
      if (excluded?.length > 0) {
        return { data: data.filter(s => !excluded.includes(s.category)), error: null };
      }
    }

    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchTreatments error:', error.message);
    return { data: null, error };
  }
}

export async function fetchChairs(branchId) {
  try {
    const { data, error } = await supabase
      .from('chairs')
      .select('id, name, amenities, floor, capacity, requires_dentist')
      .eq('branch_id', branchId)
      .eq('is_active', true)
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchChairs error:', error.message);
    return { data: null, error };
  }
}

// Real, chair-capacity-aware availability for the customer booking flow — fetches active chairs
// (with capacity) plus every non-cancelled booking in the branch across a date range in one call,
// so the client can compute per-treatment, duration-aware slot availability without a fetch per date.
export async function fetchBranchAvailabilityWindow(branchId, startDate, endDate) {
  const [{ data: chairs, error: chairsError }, { data: bookings, error: bookingsError }] =
    await Promise.all([
      fetchChairs(branchId),
      supabase.rpc('public_check_branch_bookings_range', {
        p_branch_id: branchId,
        p_start_date: startDate,
        p_end_date: endDate,
      }),
    ]);

  if (chairsError) throw chairsError;
  if (bookingsError) throw bookingsError;

  return { chairs: chairs || [], bookings: bookings || [] };
}

export async function fetchDentists(branchId, { date } = {}) {
  try {
    let dentistsQuery = supabase
      .from('dentists')
      .select('id, name, gender, specialties, position, is_treatment_staff')
      .eq('is_active', true)
      .eq('is_treatment_staff', true)
      .order('name');
    dentistsQuery = withBranch(dentistsQuery, branchId);

    // Not branch-scoped: absentIds below is only matched against the
    // branch-scoped `dentists` list, and dentist_attendance is keyed by
    // (dentist_id, date) globally — filtering here would risk missing a
    // status marked at a different branch earlier the same day.
    let attendancePromise;
    if (date) {
      attendancePromise = supabase
        .from('dentist_attendance')
        .select('dentist_id, status')
        .eq('date', date)
        .in('status', ['Absent', ...LEAVE_LIKE_ATTENDANCE_STATUSES]);
    } else {
      attendancePromise = Promise.resolve({ data: [] });
    }

    const [dentistsResult, attendanceResult] = await Promise.all([
      dentistsQuery,
      attendancePromise,
    ]);

    if (dentistsResult.error) throw dentistsResult.error;

    const absentIds = new Set(
      (attendanceResult.data || []).map(a => a.dentist_id)
    );
    const data = absentIds.size > 0
      ? dentistsResult.data.filter(t => !absentIds.has(t.id))
      : dentistsResult.data;

    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchDentists error:', error.message);
    return { data: null, error };
  }
}

export async function fetchBookings(branchId, { date, dateFrom, dateTo, status } = {}) {
  try {
    let query = supabase
      .from('bookings')
      .select(`
        *,
        treatment:treatments(id, name, duration_minutes),
        dentist:dentists(id, name, gender),
        chair:chairs(id, name),
        payments(amount)
      `)
      .order('start_time');
    query = withBranch(query, branchId);

    if (date) {
      query = query.eq('date', date);
    } else if (dateFrom && dateTo) {
      query = query.gte('date', dateFrom).lte('date', dateTo);
    }

    if (status) {
      query = query.eq('status', status);
    }

    const { data, error } = await query;

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchBookings error:', error.message);
    return { data: null, error };
  }
}

/**
 * Fetch who created a booking + when. Returns { createdByName, createdAt }.
 * createdByName is null for anonymous customer self-bookings (online).
 */
export async function fetchBookingCreator(bookingId) {
  try {
    const { data, error } = await supabase
      .from('bookings')
      .select('created_at, creator:users!created_by(full_name)')
      .eq('id', bookingId)
      .single();

    if (error) throw error;

    return {
      data: {
        createdByName: data.creator?.full_name || null,
        createdAt: data.created_at || null,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchBookingCreator error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Booking Mutations (Phase 4 + Phase 6 hardened)
// ============================================================

export const PAYMENT_MODES = ['Cash', 'Card', 'MobileBanking', 'Cheque', 'Esewa', 'Khalti', 'Membership'];

// Wallet payment modes are internal credit only (Membership/Referral/Voucher balances) —
// like SessionPackage, their value was already recognized as revenue when the
// membership/voucher/referral credit was originally purchased or earned, not when it's
// later spent down. Shared by getTodayInsights, getDailySummary, and
// getDailyOperationalReport so all three revenue calculations agree on what to exclude.
const WALLET_MODES = new Set(['Membership', 'ReferralWallet', 'VoucherWallet', 'ReferralVoucher']);

// Bucket key ('cash' | 'card' | 'fonepay') for the simple 3-way cash/card/other
// split used by getDailySummary() and getDailyOperationalReport() (both the
// booking-payments and voucher-payments loops in each). Not used by
// getTodayInsights(), which returns a flat per-payment_mode total instead so the
// Dashboard can group by the org's own configured payment-method tree
// (WALLET_MODES above is shared across all three functions).
function classifyPaymentMode(mode) {
  if (mode === 'Cash') return 'cash';
  if (mode.includes('Card')) return 'card';
  return 'fonepay'; // MobileBanking, Esewa, Khalti, Cheque (+ legacy Fonepay) → digital/other
}

// Membership top-ups and package purchases on [date] — new cash in from selling
// a wallet-style product. Mirrors the voucher-sale pattern (voucherSalesTotal)
// already folded into getDailySummary/getDailyOperationalReport: recognized as
// revenue exactly once, on the day the customer actually pays, and excluded again
// via WALLET_MODES/'SessionPackage' on the day it's later redeemed against a
// booking — so neither figure double-counts the other.
async function getWalletProductSalesForDate(branchId, date) {
  const nextDayBoundary = new Date(`${date}T00:00:00+05:45`);
  nextDayBoundary.setUTCDate(nextDayBoundary.getUTCDate() + 1);

  let depositsQuery = supabase
    .from('membership_transactions')
    .select('amount')
    .eq('kind', 'deposit')
    .gte('created_at', `${date}T00:00:00+05:45`)
    .lt('created_at', nextDayBoundary.toISOString());
  depositsQuery = withBranch(depositsQuery, branchId);
  const { data: deposits, error: depositsError } = await depositsQuery;
  if (depositsError) throw depositsError;
  const membershipSoldTotal = (deposits || []).reduce((sum, d) => sum + Number(d.amount), 0);

  let packagesQuery = supabase
    .from('packages')
    .select('paid_amount')
    .eq('issued_date', date);
  packagesQuery = withBranch(packagesQuery, branchId);
  const { data: packagesIssued, error: packagesError } = await packagesQuery;
  if (packagesError) throw packagesError;
  const packageSoldTotal = (packagesIssued || []).reduce((sum, p) => sum + Number(p.paid_amount), 0);

  return { membershipSoldTotal, packageSoldTotal };
}

// Persists the org's admin-configured payment method list (organizations.settings
// .paymentMethods) via a SECURITY DEFINER RPC scoped to just that key — see
// migration-052-custom-payment-methods.sql. Each entry is either a plain string
// (leaf method) or { name, subMethods: string[] } (a group, e.g. Card -> Mastercard).
// Every name at any level is independently usable as a payment_mode value, so
// uniqueness is enforced across the whole flattened value space.
export async function updateOrgPaymentMethods(methods) {
  const seen = new Set();
  const cleanName = (raw) => {
    const name = (raw || '').trim();
    if (!name || name.length > 40) return null;
    const key = name.toLowerCase();
    if (seen.has(key)) return null;
    seen.add(key);
    return name;
  };

  const cleaned = (methods || [])
    .map((m) => {
      if (typeof m === 'string') return cleanName(m);
      if (m && typeof m === 'object') {
        const name = cleanName(m.name);
        if (!name) return null;
        const subMethods = (Array.isArray(m.subMethods) ? m.subMethods : [])
          .map((s) => cleanName(s))
          .filter(Boolean);
        return subMethods.length > 0 ? { name, subMethods } : name;
      }
      return null;
    })
    .filter(Boolean);

  if (cleaned.length === 0) {
    return { data: null, error: { code: 'EMPTY_LIST', message: 'At least one payment method is required.' } };
  }

  const { data, error } = await supabase.rpc('update_org_payment_methods', { p_methods: cleaned });
  if (error) {
    return { data: null, error: { code: error.code || 'UPDATE_FAILED', message: error.message || 'Failed to update payment methods.' } };
  }
  return { data, error: null };
}

// Record one or more payment tenders against a booking. Supports split payments
// (e.g. part cash + part card) and leaving a remaining balance as a due, which is
// attributed to a free-typed responsible person (dueHolderName).
//   recordPayment({ bookingId, tenders: [{ amount, paymentMode }], dueHolderName, notes })
// Backward-compatible single full payment: { bookingId, paymentMode, notes }.
export async function recordPayment({ bookingId, tenders, paymentMode, dueHolderName, notes }) {
  try {
    // 1. Fetch booking
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, branch_id, status, payment_status, final_amount, is_locked, due_holder_name')
      .eq('id', bookingId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }

    // 2. Lock check
    if (booking.is_locked) {
      return { data: null, error: { code: 'DAY_LOCKED', message: 'This day has been closed. No further modifications allowed.' } };
    }

    // 3. Already fully paid check (partial/unpaid may still receive tenders)
    if (booking.payment_status === 'paid') {
      return { data: null, error: { code: 'ALREADY_PAID', message: 'Payment has already been recorded for this booking.' } };
    }

    // 4. Status check — payment allowed for Confirmed, In-Progress, Completed
    if (!['Confirmed', 'In-Progress', 'Completed'].includes(booking.status)) {
      return { data: null, error: { code: 'INVALID_PAYMENT_STATE', message: 'Payment can only be recorded for Confirmed, In-Progress, or Completed bookings.' } };
    }

    // 5. Auth
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // 6. Determine already-collected and remaining
    const finalAmount = Number(booking.final_amount);
    const { data: existing, error: sumError } = await supabase
      .from('payments')
      .select('amount')
      .eq('booking_id', bookingId);
    if (sumError) throw sumError;
    const collected = (existing || []).reduce((s, p) => s + Number(p.amount), 0);
    const remaining = Math.round((finalAmount - collected) * 100) / 100;

    if (remaining <= 0) {
      // payment_status isn't 'paid' yet (checked in step 3) but there's genuinely
      // nothing left to collect — e.g. a 100% discount left final_amount at 0.
      // Settle it with a zero-amount row (same trigger-driven path applyDiscount's
      // auto-settle uses) instead of blocking a bundled payment that includes a
      // real balance on another booking.
      const { error: settleError } = await supabase
        .from('payments')
        .insert({
          booking_id: bookingId,
          amount: 0,
          payment_mode: (Array.isArray(tenders) && tenders[0]?.paymentMode) || paymentMode || 'No Charge',
          recorded_by: user.id,
          notes: notes || 'Auto-settled — no balance due',
        });
      if (settleError) throw settleError;
      return { data: { success: true, settledWithoutPayment: true }, error: null };
    }

    // 7. Normalize tenders. An explicit empty array means "leave the full
    // amount due" (no tenders to collect) — only fall back to a single
    // full-remaining tender when tenders wasn't provided at all (legacy
    // single-paymentMode callers).
    let tenderList = Array.isArray(tenders)
      ? tenders
      : [{ amount: remaining, paymentMode }];

    // SessionPackage tenders redeem one session from a customer's prepaid
    // package (migration-141). The session's value was already collected when
    // the package itself was purchased, so the caller never supplies an NPR
    // amount for it (unlike every other tender type) — pulled out here,
    // BEFORE the amount-normalization/filter step below (which drops any
    // tender with amount<=0 and would otherwise silently discard these).
    // They're re-priced further down (once `remaining` minus the other NPR
    // tenders is known) and folded back into `tenderTotal`/`leftover` so the
    // booking can actually settle — see the "settlement" comment below for
    // why v_paid/payment_status needs a real payments.amount, not $0.
    const sessionPackageTenders = tenderList.filter(t => t.paymentMode === 'SessionPackage');
    for (const t of sessionPackageTenders) {
      if (!t.packageId) {
        return { data: null, error: { code: 'INVALID_PAYMENT_MODE', message: 'Missing package reference for session package tender.' } };
      }
    }
    tenderList = tenderList.filter(t => t.paymentMode !== 'SessionPackage');

    tenderList = tenderList
      .map(t => ({
        amount: Math.round(Number(t.amount) * 100) / 100,
        paymentMode: t.paymentMode,
        ...(t.paymentMode === 'ReferralVoucher' ? { referralId: t.referralId } : {}),
        ...(t.paymentMode === 'VoucherWallet' ? { voucherId: t.voucherId } : {}),
      }))
      .filter(t => t.amount > 0);

    // Zero tenders is valid — it's how a booking gets left 100% due (dueHolderName
    // requirement enforced below at step 8). Only a genuinely malformed tender
    // (bad paymentMode, missing voucher ref) is rejected, in the loop below.
    for (const t of tenderList) {
      const mode = (t.paymentMode || '').trim();
      if (!mode || mode.length > 40) {
        return { data: null, error: { code: 'INVALID_PAYMENT_MODE', message: `Invalid payment method: ${t.paymentMode}.` } };
      }
      if (mode === 'ReferralVoucher' && !t.referralId) {
        return { data: null, error: { code: 'INVALID_PAYMENT_MODE', message: 'Missing voucher reference for referral voucher tender.' } };
      }
      // A VoucherWallet tender with no voucherId is a pooled combined-balance
      // draw (migration-090) — deliberately allowed, see voucherWalletPooledTenders below.
    }

    const nprTenderTotal = Math.round(tenderList.reduce((s, t) => s + t.amount, 0) * 100) / 100;
    if (nprTenderTotal > remaining) {
      return { data: null, error: { code: 'OVERPAYMENT', message: `Payment (NPR ${nprTenderTotal}) exceeds the remaining balance (NPR ${remaining}).` } };
    }

    // SessionPackage tenders settle whatever balance is left after the NPR
    // tenders above ("1 session, full treatment value" — a redemption is
    // expected to cover the rest of this booking's remaining balance, not a
    // caller-chosen amount). This residual — split evenly across multiple
    // SessionPackage tenders, if more than one, with any rounding remainder
    // folded into the last — becomes each tender's `payments.amount`. That's
    // required for update_booking_payment_status() (migration-042) to ever
    // mark the booking 'paid': it sums payments.amount directly (`v_paid`),
    // so a $0 row can never cross the `v_paid >= v_final` threshold. This
    // mirrors how Membership/VoucherWallet tenders also post a real
    // payments.amount despite not being new cash collected today — only
    // `nprTenderTotal` (computed above, before this block) represents an NPR
    // tender amount the payer is actively choosing a method for; this residual
    // is deliberately kept out of THAT sum and the OVERPAYMENT check above,
    // since it is by construction never able to overpay (it's exactly
    // `remaining - nprTenderTotal`, never more).
    const sessionPackageResidual = Math.round((remaining - nprTenderTotal) * 100) / 100;
    let sessionPackageAmounts = [];
    if (sessionPackageTenders.length > 0) {
      const share = Math.floor((sessionPackageResidual / sessionPackageTenders.length) * 100) / 100;
      sessionPackageAmounts = sessionPackageTenders.map(() => share);
      const distributed = Math.round(share * sessionPackageTenders.length * 100) / 100;
      const remainder = Math.round((sessionPackageResidual - distributed) * 100) / 100;
      sessionPackageAmounts[sessionPackageAmounts.length - 1] =
        Math.round((sessionPackageAmounts[sessionPackageAmounts.length - 1] + remainder) * 100) / 100;
    }
    const sessionPackageTotal = Math.round(sessionPackageAmounts.reduce((s, a) => s + a, 0) * 100) / 100;
    const tenderTotal = Math.round((nprTenderTotal + sessionPackageTotal) * 100) / 100;

    const leftover = Math.round((remaining - tenderTotal) * 100) / 100;
    const resolvedDueHolder = (dueHolderName || '').trim() || booking.due_holder_name || null;

    // 8. If a balance is being left as due, a responsible person is required
    if (leftover > 0 && !resolvedDueHolder) {
      return { data: null, error: { code: 'DUE_HOLDER_REQUIRED', message: 'Enter who the remaining due is under before leaving a balance unpaid.' } };
    }

    // 9. Insert tenders (notes attached to the first row). Membership and referral-
    // reward tenders are routed through their own SECURITY DEFINER RPCs so the
    // payments INSERT and the wallet/voucher deduction happen in the same
    // transaction. Multiple Membership/ReferralWallet tenders in one submission are
    // batched into a single ledger deduction to keep the audit log tidy. Each
    // ReferralVoucher tender is a discrete reward row (not poolable), so it's
    // redeemed one RPC call per tender.
    const membershipTenders = tenderList.filter((t) => t.paymentMode === 'Membership');
    const referralWalletTenders = tenderList.filter((t) => t.paymentMode === 'ReferralWallet');
    const referralVoucherTenders = tenderList.filter((t) => t.paymentMode === 'ReferralVoucher');
    // A VoucherWallet tender with a voucherId targets one specific voucher (a
    // walk-in/gift voucher, redeemed individually); one with no voucherId is a
    // pooled combined-balance draw against this booking's customer's own linked
    // vouchers (migration-090) — batched together just like Membership/ReferralWallet.
    const voucherWalletTenders = tenderList.filter((t) => t.paymentMode === 'VoucherWallet' && t.voucherId);
    const voucherWalletPooledTenders = tenderList.filter((t) => t.paymentMode === 'VoucherWallet' && !t.voucherId);
    const otherTenders = tenderList.filter((t) =>
      !['Membership', 'ReferralWallet', 'ReferralVoucher', 'VoucherWallet'].includes(t.paymentMode)
    );
    const insertedIds = [];

    if (otherTenders.length > 0) {
      const insertRows = otherTenders.map((t, i) => ({
        booking_id: bookingId,
        amount: t.amount,
        payment_mode: t.paymentMode,
        recorded_by: user.id,
        notes: i === 0 ? (notes || null) : null,
      }));
      const { data: inserted, error: insertError } = await supabase
        .from('payments')
        .insert(insertRows)
        .select('id');
      if (insertError) throw insertError;
      insertedIds.push(...(inserted || []).map((r) => r.id));
    }

    if (membershipTenders.length > 0) {
      const membershipTotal = Math.round(
        membershipTenders.reduce((s, t) => s + t.amount, 0) * 100
      ) / 100;
      const noteText = otherTenders.length === 0 ? (notes || null) : null;
      const { data: paymentId, error: rpcError } = await supabase.rpc('record_membership_payment', {
        p_booking_id: bookingId,
        p_amount: membershipTotal,
        p_notes: noteText,
      });
      if (rpcError) throw rpcError;
      if (paymentId) insertedIds.push(paymentId);
    }

    if (referralWalletTenders.length > 0) {
      const referralWalletTotal = Math.round(
        referralWalletTenders.reduce((s, t) => s + t.amount, 0) * 100
      ) / 100;
      const noteText = otherTenders.length === 0 && membershipTenders.length === 0
        ? (notes || null)
        : null;
      const { data: paymentId, error: rpcError } = await supabase.rpc('record_referral_wallet_payment', {
        p_booking_id: bookingId,
        p_amount: referralWalletTotal,
        p_notes: noteText,
      });
      if (rpcError) throw rpcError;
      if (paymentId) insertedIds.push(paymentId);
    }

    for (const t of referralVoucherTenders) {
      const { data: paymentId, error: rpcError } = await supabase.rpc('redeem_referral_voucher', {
        p_referral_id: t.referralId,
        p_booking_id: bookingId,
      });
      if (rpcError) throw rpcError;
      if (paymentId) insertedIds.push(paymentId);
    }

    // Each VoucherWallet tender references a distinct voucher (unlike Membership/
    // ReferralWallet's single pooled balance), so it's redeemed one RPC call per
    // tender — same approach as referralVoucherTenders above.
    for (const t of voucherWalletTenders) {
      const { data: paymentId, error: rpcError } = await supabase.rpc('record_voucher_wallet_payment', {
        p_booking_id: bookingId,
        p_voucher_id: t.voucherId,
        p_amount: t.amount,
        p_notes: notes || null,
      });
      if (rpcError) throw rpcError;
      if (paymentId) insertedIds.push(paymentId);
    }

    // Pooled VoucherWallet tenders (no voucherId) draw from every voucher linked
    // to this booking's customer as one combined balance (migration-090) — same
    // batching as Membership/ReferralWallet above, since it's a single pooled
    // balance, not a per-item pick.
    if (voucherWalletPooledTenders.length > 0) {
      const voucherPoolTotal = Math.round(
        voucherWalletPooledTenders.reduce((s, t) => s + t.amount, 0) * 100
      ) / 100;
      const noteText = otherTenders.length === 0 && membershipTenders.length === 0
        && referralWalletTenders.length === 0
        ? (notes || null)
        : null;
      const { data: paymentId, error: rpcError } = await supabase.rpc('record_voucher_wallet_payment_pooled', {
        p_booking_id: bookingId,
        p_amount: voucherPoolTotal,
        p_notes: noteText,
      });
      if (rpcError) throw rpcError;
      if (paymentId) insertedIds.push(paymentId);
    }

    // SessionPackage tenders: each redeems one session against a distinct
    // package (not poolable, like ReferralVoucher/VoucherWallet-by-id above),
    // so it's one redeem_package_session() call per tender. redeem_package_session()
    // itself has no amount param and only appends a package_redemptions row —
    // it does NOT insert a payments row (unlike record_voucher_wallet_payment),
    // so a payment row is inserted per tender here using the residual amount
    // computed above (sessionPackageAmounts), NOT $0 — see the settlement
    // comment above for why a non-zero payments.amount is required for
    // update_booking_payment_status() to ever mark the booking 'paid'.
    if (sessionPackageTenders.length > 0) {
      const priorTendersExist = otherTenders.length > 0 || membershipTenders.length > 0
        || referralWalletTenders.length > 0 || referralVoucherTenders.length > 0
        || voucherWalletTenders.length > 0 || voucherWalletPooledTenders.length > 0;
      for (let i = 0; i < sessionPackageTenders.length; i++) {
        const t = sessionPackageTenders[i];
        const { error: redeemError } = await supabase.rpc('redeem_package_session', {
          p_package_id: t.packageId,
          p_booking_id: bookingId,
          p_branch_claimed_id: booking.branch_id,
        });
        if (redeemError) throw redeemError;

        const { data: paymentRow, error: insertError } = await supabase
          .from('payments')
          .insert({
            booking_id: bookingId,
            amount: sessionPackageAmounts[i],
            payment_mode: 'SessionPackage',
            recorded_by: user.id,
            notes: (!priorTendersExist && i === 0) ? (notes || null) : null,
          })
          .select('id')
          .single();
        if (insertError) throw insertError;
        if (paymentRow?.id) insertedIds.push(paymentRow.id);
      }
    }

    // 10. If this payment just fully settled the balance and the booking is also
    // already Completed, credit any pending referral tied to it. Non-blocking —
    // same reasoning as updateBookingStatus()'s call to the same RPC: a crediting
    // failure must never block payment recording. The RPC itself now checks both
    // status='Completed' AND payment_status='paid' before crediting (migration-077),
    // so calling it unconditionally here is safe even if status isn't Completed yet.
    if (leftover === 0) {
      try {
        const { error: creditError } = await supabase.rpc('credit_pending_referral_for_booking', {
          p_booking_id: bookingId,
        });
        if (creditError) console.warn('[API] credit_pending_referral_for_booking failed:', creditError.message);
      } catch (creditErr) {
        console.warn('[API] credit_pending_referral_for_booking failed:', creditErr.message);
      }
    }

    // 11. Maintain due_holder_name: keep whoever was last responsible even once fully
    // settled (never erase it), so it stands as a permanent "who paid this off"
    // record for the Settled history view.
    const newDueHolder = resolvedDueHolder || null;
    if (newDueHolder !== (booking.due_holder_name || null)) {
      const { error: updateError } = await supabase
        .from('bookings')
        .update({ due_holder_name: newDueHolder })
        .eq('id', bookingId);
      if (updateError) throw updateError;
    }

    capture('staff_payment_recorded', {
      tender_modes: [...tenderList.map(t => t.paymentMode), ...sessionPackageTenders.map(() => 'SessionPackage')],
      total_amount: tenderTotal,
      fully_paid: leftover === 0,
    });
    return {
      data: {
        success: true,
        paymentIds: insertedIds,
        bookingId,
        amountPaid: tenderTotal,
        amountDue: leftover,
        fullyPaid: leftover === 0,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] recordPayment error:', error.message);
    return { data: null, error };
  }
}

// Distinct previously-used due-holder names for the settlement typeahead.
export async function fetchDueHolderNames(branchId) {
  try {
    let query = supabase
      .from('bookings')
      .select('due_holder_name')
      .not('due_holder_name', 'is', null);
    query = withBranch(query, branchId);
    const { data, error } = await query;
    if (error) throw error;
    const names = [...new Set((data || []).map(b => (b.due_holder_name || '').trim()).filter(Boolean))].sort();
    return { data: names, error: null };
  } catch (error) {
    console.error('[API] fetchDueHolderNames error:', error.message);
    return { data: null, error };
  }
}

// Assign / change the responsible person for a booking's outstanding balance.
export async function setDueHolder({ bookingId, dueHolderName }) {
  try {
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, is_locked')
      .eq('id', bookingId)
      .single();
    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }
    if (booking.is_locked) {
      return { data: null, error: { code: 'DAY_LOCKED', message: 'This day has been closed. No further modifications allowed.' } };
    }
    const name = toTitleCase(dueHolderName) || null;
    const { error: updateError } = await supabase
      .from('bookings')
      .update({ due_holder_name: name })
      .eq('id', bookingId);
    if (updateError) throw updateError;
    return { data: { success: true, bookingId, dueHolderName: name }, error: null };
  } catch (error) {
    console.error('[API] setDueHolder error:', error.message);
    return { data: null, error };
  }
}

// What is actually OWED, grouped by responsible person. "Owed" = rendered visits (In-Progress / Completed) with price − payments > 0,
// computed by bookingMoney (paisa-exact, from payments — never from payment_status). Future appointments are not owed.
// from/to are ISO dates (inclusive) on the booking date; omit for all-time.
// Why payment_status is NOT used to find debt: the update_booking_payment_status trigger only fires AFTER INSERT on payments, never on a
// payment update/delete or on a bookings.final_amount change (e.g. a treatment added after payment). So payment_status can be stale
// (a stale 'paid' would hide real debt). Payments are the source of truth. Candidates are chosen by status only: due can only exist on
// rendered visits (In-Progress / Completed); payments(amount) is always embedded and bookingMoney classifies each row.
export async function getOutstandingByStaff({ branchId, from, to } = {}) {
  try {
    const today = localISO(new Date());
    // payments is embedded (FK payments_booking_id_fkey) instead of a second `.in('booking_id', ids)` query: with "All Time" a busy
    // branch can have 1000+ outstanding bookings, and a bare id list that long gets rejected upstream with a bare 400.
    const rows = await pageAll(() => {
      let query = supabase
        .from('bookings')
        .select('id, booking_number, customer_name, customer_phone, date, status, final_amount, payment_status, due_holder_name, treatment_name_snapshot, is_locked, payments(amount), payment_refunds(amount)')
        .in('status', ['In-Progress', 'Completed'])
        .order('id');
      if (from) query = query.gte('date', from);
      if (to) query = query.lte('date', to);
      return withBranch(query, branchId);
    });

    const groups = {};
    for (const b of summarizeMoney(rows, { today }).dueBookings) {
      const rawName = (b.due_holder_name || '').trim();
      const key = rawName || '__unassigned__';
      if (!groups[key]) groups[key] = { dueHolderName: rawName || null, totalDue: 0, bookingCount: 0, bookings: [] };
      groups[key].totalDue = roundMoney(groups[key].totalDue + b.money.due);
      groups[key].bookingCount += 1;
      groups[key].bookings.push({
        bookingId: b.id,
        bookingNumber: b.booking_number,
        customerName: b.customer_name,
        customerPhone: b.customer_phone,
        date: b.date,
        treatmentName: b.treatment_name_snapshot || '—',
        finalAmount: b.money.price,
        amountPaid: b.money.paid,
        amountDue: b.money.due,
        paymentStatus: b.payment_status,
        isLocked: !!b.is_locked,
      });
    }
    return { data: Object.values(groups).sort((x, y) => y.totalDue - x.totalDue), error: null };
  } catch (error) {
    console.error('[API] getOutstandingByStaff error:', error.message);
    return { data: null, error };
  }
}

// Outstanding report extras: past Pending/Confirmed bookings that were never closed ("Needs closing"), plus the total of
// upcoming unpaid bookings (not owed yet). Same date filter semantics as getOutstandingByStaff.
export async function getNeedsClosing({ branchId, from, to } = {}) {
  try {
    const today = localISO(new Date());
    const rows = await pageAll(() => {
      let query = supabase
        .from('bookings')
        .select('id, booking_number, customer_id, customer_name, customer_phone, date, start_time, status, final_amount, treatment_name_snapshot, dentist_name_snapshot, is_locked, payments(amount), payment_refunds(amount)')
        .in('status', ['Pending', 'Confirmed', 'In-Progress']) // In-Progress only matters when from a previous day (stale)
        .order('id');
      if (from) query = query.gte('date', from);
      if (to) query = query.lte('date', to);
      return withBranch(query, branchId);
    });
    const m = summarizeMoney(rows, { today });
    const unclosed = m.unclosed
      .map((b) => ({
        bookingId: b.id, bookingNumber: b.booking_number, customerName: b.customer_name, customerId: b.customer_id, date: b.date,
        startTime: (b.start_time || '').slice(0, 5), treatmentName: b.treatment_name_snapshot || '—', dentistName: b.dentist_name_snapshot || '—',
        status: b.status, atStake: b.money.atStake, stillInProgress: false, isLocked: !!b.is_locked,
      }))
      .concat(m.staleInProgress.map((b) => ({
        bookingId: b.id, bookingNumber: b.booking_number, customerName: b.customer_name, customerId: b.customer_id, date: b.date,
        startTime: (b.start_time || '').slice(0, 5), treatmentName: b.treatment_name_snapshot || '—', dentistName: b.dentist_name_snapshot || '—',
        status: b.status, atStake: 0, stillInProgress: true, isLocked: !!b.is_locked, // the money is already in Outstanding; nothing extra at stake
      })))
      .sort((x, y) => (x.date + x.startTime < y.date + y.startTime ? -1 : 1));
    return { data: { unclosed, unclosedAtStake: m.unclosedAtStake, upcoming: m.upcoming, upcomingCount: m.upcomingCount }, error: null };
  } catch (error) {
    console.error('[API] getNeedsClosing error:', error.message);
    return { data: null, error };
  }
}

// Close a past Pending/Confirmed booking that never got a status ("Needs closing"). Uses the normal status path
// (updateBookingStatus), so locks, terminal-status and transition rules all apply. The state machine has no direct
// Confirmed → Completed, so completing walks Pending → Confirmed → In-Progress → Completed one valid step at a time.
export async function closePastBooking({ bookingId, outcome, reason }) {
  const { data: b, error } = await supabase.from('bookings').select('id, status').eq('id', bookingId).single();
  if (error) return { data: null, error };
  const steps = outcome === 'no_show'
    ? [['No Show', reason]]
    : { Pending: ['Confirmed', 'In-Progress', 'Completed'], Confirmed: ['In-Progress', 'Completed'], 'In-Progress': ['Completed'] }[b.status]?.map((st) => [st]);
  if (!steps) return { data: null, error: { code: 'NOT_OPEN', message: `This booking is already ${b.status}.` } };
  for (const [newStatus, why] of steps) {
    const res = await updateBookingStatus({ bookingId, newStatus, reason: why });
    if (res.error) return res;
  }
  return { data: { bookingId }, error: null };
}

// Local-DB audit helper: how many bookings have a payment_status that disagrees with their recorded payments?
export async function countPaymentStatusMismatches({ branchId } = {}) {
  const rows = await pageAll(() => withBranch(supabase.from('bookings').select('id, status, payment_status, final_amount, date, payments(amount), payment_refunds(amount)').order('id'), branchId));
  const today = localISO(new Date());
  return rows.filter((b) => {
    const m = classifyBooking(b, { today });
    const settled = m.paid >= m.price && m.price > 0;
    if (b.payment_status === 'paid') return !settled && m.kind !== 'void';
    if (b.payment_status === 'unpaid') return m.paid > 0;
    return false;
  });
}

// The "other bookings still owed" for one patient (matched by phone): calendar Prev. due, the booking-form warning and the
// Collect bundle. Only DUE counts (rendered visits), never future appointments; pass `excludeBookingId` where a current booking
// exists. Compared on the normalized phone, bounded and fail-open like before. customerName is cosmetic.
export async function getCustomerOutstandingBalance({ customerPhone, branchId, excludeBookingId } = {}) {
  try {
    const normalizedPhone = toE164(customerPhone);
    // Need a full number (country code + national) before matching — a stray fragment must not sweep up unrelated bookings.
    if (!normalizedPhone || normalizedPhone.length < 11) {
      return { data: { totalDue: 0, bookingCount: 0, collectableDue: 0, bookings: [], lockedDue: 0, lockedBookings: [] }, error: null };
    }
    const today = localISO(new Date());
    // Candidates by status only (see getOutstandingByStaff): payment_status can be stale, so it is never used as a filter.
    // Filtered on the server by the normalised phone (bookings.customer_phone is canonicalised on write), so this no longer
    // downloads the branch's whole history. samePhone below stays as a safety net for any legacy-format straggler.
    const rows = await pageAll(() => {
      let query = supabase
        .from('bookings')
        .select(DUE_COLUMNS)
        .eq('customer_phone', normalizedPhone)
        .in('status', ['In-Progress', 'Completed'])
        .order('id');
      if (excludeBookingId) query = query.neq('id', excludeBookingId);
      return withBranch(query, branchId);
    });
    const mine = rows.filter((b) => samePhone(b.customer_phone, normalizedPhone));
    return { data: dueSummary(summarizeMoney(mine, { today, excludeBookingId })), error: null };
  } catch (error) {
    console.error('[API] getCustomerOutstandingBalance error:', error.message);
    return { data: null, error };
  }
}

const DUE_COLUMNS = 'id, booking_number, customer_id, customer_name, customer_phone, date, status, final_amount, payment_status, is_locked, treatment_name_snapshot, payments(amount), payment_refunds(amount)';

// Shape returned to Collect / Prev. due callers. `bookings` are only the COLLECTABLE ones: bookings on closed (locked) days can't be
// paid from here until the closed-day policy is decided, so they are reported separately (lockedDue / lockedBookings) and never bundled.
const dueSummary = (m) => {
  const row = (b) => ({
    bookingId: b.id, bookingNumber: b.booking_number, customerName: b.customer_name, date: b.date,
    treatmentName: b.treatment_name_snapshot || '—', finalAmount: b.money.price, amountPaid: b.money.paid, amountDue: b.money.due,
    paymentStatus: b.payment_status, isLocked: !!b.is_locked,
  });
  const collectable = m.dueBookings.filter((b) => !b.is_locked);
  const locked = m.dueBookings.filter((b) => b.is_locked);
  return {
    totalDue: m.due, // everything owed (the warning / chip)
    bookingCount: m.dueCount,
    collectableDue: roundMoney(collectable.reduce((x, b) => x + b.money.due, 0)),
    bookings: collectable.map(row),
    lockedDue: roundMoney(locked.reduce((x, b) => x + b.money.due, 0)),
    lockedBookings: locked.map(row),
  };
};

// What a patient owes, by customer id (the same scope as the chart's balance: every booking RLS lets the caller see, across branches
// for admins). Used by the chart's and panel's Collect so the amount collected matches the balance shown.
export async function getCustomerDueBookings(customerId) {
  try {
    if (!customerId) return { data: { totalDue: 0, bookingCount: 0, collectableDue: 0, bookings: [], lockedDue: 0, lockedBookings: [] }, error: null };
    const rows = await pageAll(() => supabase.from('bookings').select(DUE_COLUMNS).eq('customer_id', customerId).in('status', ['In-Progress', 'Completed']).order('id'));
    return { data: dueSummary(summarizeMoney(rows, { today: localISO(new Date()) })), error: null };
  } catch (error) {
    console.error('[API] getCustomerDueBookings error:', error.message);
    return { data: null, error };
  }
}

// History of bookings that used to carry an outstanding due and have since been
// fully paid off — who owed it, when it was settled, and which payment method(s)
// cleared it. from/to filter by settlement date (the latest payment's created_at).
export async function getSettledDueHistory({ branchId, from, to } = {}) {
  try {
    let query = supabase
      .from('bookings')
      .select('id, booking_number, customer_name, customer_phone, date, final_amount, due_holder_name, treatment_name_snapshot')
      .eq('payment_status', 'paid')
      .not('due_holder_name', 'is', null);
    query = withBranch(query, branchId);
    const { data: bookings, error } = await query;
    if (error) throw error;

    const all = bookings || [];
    if (all.length === 0) return { data: [], error: null };

    const bookingIds = all.map((b) => b.id);
    const { data: payments, error: payError } = await supabase
      .from('payments')
      .select('booking_id, amount, payment_mode, created_at')
      .in('booking_id', bookingIds)
      .order('created_at', { ascending: true });
    if (payError) throw payError;

    const paymentsByBooking = {};
    for (const p of (payments || [])) {
      (paymentsByBooking[p.booking_id] ||= []).push(p);
    }

    let rows = all.map((b) => {
      const tenders = paymentsByBooking[b.id] || [];
      const settledAt = tenders.length > 0 ? tenders[tenders.length - 1].created_at : null;
      const paymentModes = [...new Set(tenders.map((t) => t.payment_mode))];
      return {
        bookingId: b.id,
        bookingNumber: b.booking_number,
        customerName: b.customer_name,
        customerPhone: b.customer_phone,
        date: b.date,
        treatmentName: b.treatment_name_snapshot || '—',
        finalAmount: Number(b.final_amount),
        dueHolderName: b.due_holder_name,
        settledAt,
        paymentModes,
      };
    }).filter((r) => r.settledAt);

    if (from) rows = rows.filter((r) => r.settledAt.slice(0, 10) >= from);
    if (to) rows = rows.filter((r) => r.settledAt.slice(0, 10) <= to);

    rows.sort((a, b) => new Date(b.settledAt) - new Date(a.settledAt));
    return { data: rows, error: null };
  } catch (error) {
    console.error('[API] getSettledDueHistory error:', error.message);
    return { data: null, error };
  }
}

export const REFERRAL_COMMISSION_TYPES = ['percentage', 'amount'];

// Earned commission for a booking from its per-booking commission config.
// percentage -> final_amount * value / 100 ; amount -> flat value.
function computeReferralCommission(finalAmount, type, value) {
  const v = Number(value);
  if (!type || !(v >= 0)) return 0;
  if (type === 'percentage') {
    return Math.round(((Number(finalAmount) * v) / 100) * 100) / 100;
  }
  if (type === 'amount') {
    return Math.round(v * 100) / 100;
  }
  return 0;
}

// Set / change a booking's per-booking referral commission. Pass a null type to
// clear it. Allowed while the booking's day is not locked.
export async function setReferralCommission({ bookingId, commissionType, commissionValue }) {
  try {
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, is_locked')
      .eq('id', bookingId)
      .single();
    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }
    if (booking.is_locked) {
      return { data: null, error: { code: 'DAY_LOCKED', message: 'This day has been closed. No further modifications allowed.' } };
    }

    const clearing = !commissionType;
    if (!clearing) {
      if (!REFERRAL_COMMISSION_TYPES.includes(commissionType)) {
        return { data: null, error: { code: 'INVALID_COMMISSION_TYPE', message: `Invalid commission type: ${commissionType}.` } };
      }
      const v = Number(commissionValue);
      if (!(v >= 0)) {
        return { data: null, error: { code: 'INVALID_COMMISSION_VALUE', message: 'Commission value must be zero or more.' } };
      }
      if (commissionType === 'percentage' && v > 100) {
        return { data: null, error: { code: 'INVALID_COMMISSION_VALUE', message: 'Percentage commission cannot exceed 100%.' } };
      }
    }

    const payload = clearing
      ? { referral_commission_type: null, referral_commission_value: null }
      : { referral_commission_type: commissionType, referral_commission_value: Math.round(Number(commissionValue) * 100) / 100 };

    const { error: updateError } = await supabase
      .from('bookings')
      .update(payload)
      .eq('id', bookingId);
    if (updateError) throw updateError;

    return { data: { success: true, bookingId, ...payload }, error: null };
  } catch (error) {
    console.error('[API] setReferralCommission error:', error.message);
    return { data: null, error };
  }
}

// Referral commissions grouped by the referring person. Counts PAID bookings
// only (commission is earned once the money is collected). from/to are ISO
// dates (inclusive); omit for all-time.
export async function getReferralsReport({ branchId, from, to } = {}) {
  try {
    let query = supabase
      .from('bookings')
      .select('id, booking_number, customer_name, date, final_amount, referred_by, referral_commission_type, referral_commission_value, treatment_name_snapshot')
      .eq('payment_status', 'paid')
      .not('referred_by', 'is', null);
    if (from) query = query.gte('date', from);
    if (to) query = query.lte('date', to);
    query = withBranch(query, branchId);
    const { data: bookings, error } = await query;
    if (error) throw error;

    const groups = {};
    for (const b of (bookings || [])) {
      const name = (b.referred_by || '').trim();
      if (!name) continue;
      const commission = computeReferralCommission(b.final_amount, b.referral_commission_type, b.referral_commission_value);
      if (!groups[name]) {
        groups[name] = { referredBy: name, totalCommission: 0, bookingCount: 0, bookings: [] };
      }
      groups[name].totalCommission = Math.round((groups[name].totalCommission + commission) * 100) / 100;
      groups[name].bookingCount += 1;
      groups[name].bookings.push({
        bookingId: b.id,
        bookingNumber: b.booking_number,
        customerName: b.customer_name,
        date: b.date,
        treatmentName: b.treatment_name_snapshot || '—',
        finalAmount: Number(b.final_amount),
        commissionType: b.referral_commission_type || null,
        commissionValue: b.referral_commission_value != null ? Number(b.referral_commission_value) : null,
        commission,
      });
    }

    const result = Object.values(groups).sort((a, b) => b.totalCommission - a.totalCommission);
    return { data: result, error: null };
  } catch (error) {
    console.error('[API] getReferralsReport error:', error.message);
    return { data: null, error };
  }
}

// Customer-to-customer referral reward report (migration-078). Distinct from
// getReferralsReport above (staff/dentist commission) — reads
// customer_referrals/customer_referral_credits, grouped by referring customer.
export async function getCustomerReferralsReport({ branchId, from, to } = {}) {
  try {
    let query = supabase
      .from('customer_referrals')
      .select(`
        id, reward_status, reward_amount, credited_at, created_at,
        referring_customer_id, referred_customer_id, booking_id,
        referrer:customers!customer_referrals_referring_customer_id_fkey(id, full_name, phone),
        referred:customers!customer_referrals_referred_customer_id_fkey(id, full_name, phone),
        booking:bookings!customer_referrals_booking_id_fkey(id, booking_number, branch_id, date, status, treatment_name_snapshot, final_amount)
      `)
      .order('created_at', { ascending: false });
    if (from) query = query.gte('created_at', from);
    if (to) query = query.lte('created_at', `${to}T23:59:59`);

    const { data: rows, error } = await query;
    if (error) throw error;

    const inBranch = isOverallBranch(branchId)
      ? () => true
      : (r) => r.booking?.branch_id === resolveBranchId(branchId);

    const groups = {};
    for (const r of (rows || [])) {
      if (!inBranch(r)) continue;
      const key = r.referring_customer_id;
      if (!groups[key]) {
        groups[key] = {
          referringCustomerId: key,
          referrerName: r.referrer?.full_name || 'Unknown',
          referrerPhone: r.referrer?.phone || null,
          totalCredited: 0,
          pendingCount: 0,
          creditedCount: 0,
          referrals: [],
        };
      }
      const g = groups[key];
      if (r.reward_status === 'credited') {
        g.totalCredited = Math.round((g.totalCredited + Number(r.reward_amount || 0)) * 100) / 100;
        g.creditedCount += 1;
      } else if (r.reward_status === 'pending') {
        g.pendingCount += 1;
      }
      g.referrals.push({
        referralId: r.id,
        referredCustomerName: r.referred?.full_name || 'Unknown',
        bookingId: r.booking_id,
        bookingNumber: r.booking?.booking_number || null,
        bookingStatus: r.booking?.status || null,
        bookingDate: r.booking?.date || null,
        rewardStatus: r.reward_status,
        rewardAmount: r.reward_amount != null ? Number(r.reward_amount) : null,
        createdAt: r.created_at,
        creditedAt: r.credited_at,
      });
    }

    const result = Object.values(groups).sort((a, b) => b.totalCredited - a.totalCredited);
    return { data: result, error: null };
  } catch (error) {
    console.error('[API] getCustomerReferralsReport error:', error.message);
    return { data: null, error };
  }
}

// Flat, one-row-per-referral Referral Wallet ledger (migration-078/070). Distinct
// from getCustomerReferralsReport above (which groups by referrer with an
// expandable list) — this is the "who referred whom, how much they got, have
// they used it, when, and what's left" view.
//
// customer_referral_credits is 1:1 with a referral (UNIQUE(referral_id) —
// migration-078), so the granted amount is unambiguous per row. But spend
// (customer_referral_debits) is only linked to the referring customer, not to
// a specific referral — the wallet is one fungible balance per customer, not
// a per-referral bucket (see record_referral_wallet_payment). To answer "how
// much of THIS referral's reward is left", debits are allocated FIFO against
// a customer's credits ordered oldest-first, mirroring how the balance was
// actually built up.
export async function getReferralWalletReport({ branchId, from, to } = {}) {
  try {
    let query = supabase
      .from('customer_referrals')
      .select(`
        id, reward_status, reward_amount, requested_reward_amount, credited_at, created_at,
        referring_customer_id, referred_customer_id, booking_id,
        referrer:customers!customer_referrals_referring_customer_id_fkey(id, full_name, phone),
        referred:customers!customer_referrals_referred_customer_id_fkey(id, full_name, phone),
        booking:bookings!customer_referrals_booking_id_fkey(id, booking_number, branch_id, date, status, final_amount)
      `)
      .order('created_at', { ascending: false });
    if (from) query = query.gte('created_at', from);
    if (to) query = query.lte('created_at', `${to}T23:59:59`);

    const { data: referrals, error } = await query;
    if (error) throw error;

    const inBranch = isOverallBranch(branchId)
      ? () => true
      : (r) => r.booking?.branch_id === resolveBranchId(branchId);

    const rows = (referrals || []).filter(inBranch);
    const referrerIds = [...new Set(rows.map((r) => r.referring_customer_id).filter(Boolean))];

    let credits = [];
    let debits = [];
    if (referrerIds.length > 0) {
      const [{ data: creditRows, error: creditError }, { data: debitRows, error: debitError }] = await Promise.all([
        supabase
          .from('customer_referral_credits')
          .select('id, referral_id, customer_id, amount, created_at')
          .in('customer_id', referrerIds),
        supabase
          .from('customer_referral_debits')
          .select('id, customer_id, amount, created_at')
          .in('customer_id', referrerIds),
      ]);
      if (creditError) throw creditError;
      if (debitError) throw debitError;
      credits = creditRows || [];
      debits = debitRows || [];
    }

    // FIFO-allocate each customer's debits against their credits, oldest credit first.
    const creditsByCustomer = {};
    for (const c of credits) {
      (creditsByCustomer[c.customer_id] ||= []).push({
        referralId: c.referral_id,
        remaining: Number(c.amount),
        usedAmount: 0,
        lastUsedAt: null,
        createdAt: c.created_at,
      });
    }
    for (const bucket of Object.values(creditsByCustomer)) {
      bucket.sort((a, b) => new Date(a.createdAt || 0) - new Date(b.createdAt || 0));
    }
    const debitsByCustomer = {};
    for (const d of debits) {
      (debitsByCustomer[d.customer_id] ||= []).push(d);
    }
    for (const [customerId, custDebits] of Object.entries(debitsByCustomer)) {
      const bucket = creditsByCustomer[customerId] || [];
      const sorted = [...custDebits].sort((a, b) => new Date(a.created_at) - new Date(b.created_at));
      for (const d of sorted) {
        let toAllocate = Number(d.amount);
        for (const c of bucket) {
          if (toAllocate <= 0) break;
          if (c.remaining <= 0) continue;
          const take = Math.min(c.remaining, toAllocate);
          c.remaining = Math.round((c.remaining - take) * 100) / 100;
          c.usedAmount = Math.round((c.usedAmount + take) * 100) / 100;
          c.lastUsedAt = d.created_at;
          toAllocate = Math.round((toAllocate - take) * 100) / 100;
        }
      }
    }
    const creditByReferralId = {};
    for (const bucket of Object.values(creditsByCustomer)) {
      for (const c of bucket) creditByReferralId[c.referralId] = c;
    }

    const result = rows.map((r) => {
      const credit = creditByReferralId[r.id];
      const walletAmount = r.reward_status === 'credited'
        ? Number(r.reward_amount || 0)
        : Number(r.requested_reward_amount || 0);
      const usedAmount = credit ? credit.usedAmount : 0;
      const remainingAmount = credit ? credit.remaining : (r.reward_status === 'credited' ? walletAmount : null);
      return {
        referralId: r.id,
        referrerName: r.referrer?.full_name || 'Unknown',
        referrerPhone: r.referrer?.phone || null,
        referredCustomerName: r.referred?.full_name || 'Unknown',
        referredPhone: r.referred?.phone || null,
        bookingId: r.booking_id,
        bookingNumber: r.booking?.booking_number || null,
        bookingDate: r.booking?.date || null,
        rewardStatus: r.reward_status,
        createdAt: r.created_at,
        creditedAt: r.credited_at,
        walletAmount,
        usedAmount,
        remainingAmount,
        used: usedAmount > 0,
        usedAt: credit ? credit.lastUsedAt : null,
      };
    });

    return { data: result, error: null };
  } catch (error) {
    console.error('[API] getReferralWalletReport error:', error.message);
    return { data: null, error };
  }
}

// Referral reward(s) available to redeem for the customer attached to a booking —
// used by PaymentModal to surface an optional wallet-credit/voucher card at
// checkout (migration-070). Returns null in `data` if referrals are disabled, the
// booking has no customer, or the customer has neither a wallet balance nor an
// unredeemed voucher. `walletBalance` nets earned credits minus prior spend
// (get_referral_credit_balance RPC); vouchers are `customer_referrals` rows of
// type 'voucher' that are credited but not yet redeemed.
export async function fetchReferralRewardForBooking(bookingId) {
  try {
    if (!CUSTOMER_REFERRALS_ENABLED || !bookingId) return { data: null, error: null };

    const { data: booking, error: bErr } = await supabase
      .from('bookings')
      .select('customer_id')
      .eq('id', bookingId)
      .single();
    if (bErr) throw bErr;
    if (!booking?.customer_id) return { data: null, error: null };
    const customerId = booking.customer_id;

    const [{ data: balance, error: balanceError }, { data: vouchers, error: voucherError }] = await Promise.all([
      supabase.rpc('get_referral_credit_balance', { p_customer_id: customerId }),
      supabase
        .from('customer_referrals')
        .select('id, reward_label, requested_reward_amount, reward_catalog:reward_catalog_id(value)')
        .eq('referring_customer_id', customerId)
        .eq('reward_type', 'voucher')
        .eq('reward_status', 'credited')
        .is('redeemed_at', null),
    ]);
    if (balanceError) throw balanceError;
    if (voucherError) throw voucherError;

    const walletBalance = Math.round(Number(balance || 0) * 100) / 100;
    const voucherList = (vouchers || []).map((v) => ({
      referralId: v.id,
      label: v.reward_label || 'Gift Voucher',
      value: Number(v.reward_catalog?.value ?? v.requested_reward_amount ?? 0),
    })).filter((v) => v.value > 0);

    if (walletBalance <= 0 && voucherList.length === 0) return { data: null, error: null };
    return { data: { customerId, walletBalance, vouchers: voucherList }, error: null };
  } catch (error) {
    console.error('[API] fetchReferralRewardForBooking error:', error.message);
    return { data: null, error };
  }
}

// Active (redeemable) session packages for a customer/guest, scoped to one
// treatment — used by PaymentModal to surface a `PackageWalletCard` at checkout
// (migration-141). A package only shows up here if it's bound to the same
// treatment being booked (a package for a different treatment is never a valid
// tender for this booking) and hasn't been fully redeemed or expired.
// Matches by `customer_id` (registered customers) OR `guest_info` (phone —
// walk-in/guest-issued packages with no linked customer row), mirroring how
// `fetchReferralRewardForBooking` resolves rewards. `package_balances` is a
// view over `packages` (see migration-141) declared `WITH (security_invoker
// = true)`, which is what makes it run as the querying role rather than the
// view owner — without that, it would bypass RLS on the underlying table
// entirely. Returns the enriched rows the UI needs
// (`sessionsRemaining`, `expiryDate`, etc.) — `[]` when nothing matches.
export async function getActivePackagesForCustomer(customerId, phone, treatmentId) {
  try {
    if (!treatmentId || (!customerId && !phone)) return { data: [], error: null };

    let query = supabase
      .from('package_balances')
      .select(`
        package_id, org_id, branch_id, package_type_id, treatment_id, customer_id,
        guest_name, guest_info, expiry_date, sessions_total, sessions_used,
        sessions_remaining, status, last_redeemed_date
      `)
      .eq('treatment_id', treatmentId)
      .not('status', 'in', '("fully_redeemed","expired")');

    // Sanitize phone before interpolating into a raw PostgREST filter string
    // (same guard as the booking search filter above).
    const sanitizedPhone = phone ? String(phone).replace(/[,.()"\\]/g, '') : null;
    if (customerId && sanitizedPhone) {
      query = query.or(`customer_id.eq.${customerId},guest_info.eq.${sanitizedPhone}`);
    } else if (customerId) {
      query = query.eq('customer_id', customerId);
    } else {
      query = query.eq('guest_info', sanitizedPhone);
    }

    const { data: balances, error: balanceError } = await query;
    if (balanceError) throw balanceError;
    if (!balances || balances.length === 0) return { data: [], error: null };

    const packageIds = balances.map((b) => b.package_id);
    const { data: packageRows, error: packageError } = await supabase
      .from('packages')
      .select('id, package_type_id, package_code, remarks, issued_date, paid_amount, package_type:package_type_id(name)')
      .in('id', packageIds);
    if (packageError) throw packageError;

    const packageById = {};
    for (const p of packageRows || []) packageById[p.id] = p;

    const result = balances.map((b) => {
      const pkg = packageById[b.package_id] || {};
      return {
        packageId: b.package_id,
        packageTypeId: b.package_type_id,
        packageName: pkg.package_type?.name || 'Package',
        packageCode: pkg.package_code || null,
        treatmentId: b.treatment_id,
        customerId: b.customer_id,
        guestName: b.guest_name,
        guestInfo: b.guest_info,
        expiryDate: b.expiry_date,
        sessionsTotal: b.sessions_total,
        sessionsUsed: b.sessions_used,
        sessionsRemaining: b.sessions_remaining,
        status: b.status,
        issuedDate: pkg.issued_date || null,
        paidAmount: pkg.paid_amount != null ? Number(pkg.paid_amount) : null,
        remarks: pkg.remarks || null,
      };
    });

    return { data: result, error: null };
  } catch (error) {
    console.error('[API] getActivePackagesForCustomer error:', error.message);
    return { data: null, error };
  }
}

// The customer_referrals row attached to THIS booking, if this booking is the
// referred customer's first booking (customer_referrals.booking_id is unique
// per booking — set at creation time via record_customer_referral). Used by
// BookingActionModal to show "this customer was referred by X" on the
// referred customer's own booking, distinct from the legacy free-text
// bookings.referred_by staff/dentist commission field. Returns null in
// `data` when referrals are disabled or this booking has no referral attached.
export async function fetchCustomerReferralForBooking(bookingId) {
  try {
    if (!CUSTOMER_REFERRALS_ENABLED || !bookingId) return { data: null, error: null };
    const { data, error } = await supabase
      .from('customer_referrals')
      .select(`
        id, reward_type, reward_status, reward_amount, requested_reward_amount, reward_label,
        requires_manual_reward,
        referrer:customers!customer_referrals_referring_customer_id_fkey(id, full_name, phone)
      `)
      .eq('booking_id', bookingId)
      .maybeSingle();
    if (error) throw error;
    if (!data) return { data: null, error: null };
    return {
      data: {
        referralId: data.id,
        referrerName: data.referrer?.full_name || 'Unknown',
        referrerPhone: data.referrer?.phone || null,
        rewardType: data.reward_type,
        rewardStatus: data.reward_status,
        rewardAmount: data.reward_status === 'credited'
          ? Number(data.reward_amount || 0)
          : Number(data.requested_reward_amount || 0),
        rewardLabel: data.reward_label || null,
        requiresManualReward: !!data.requires_manual_reward,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchCustomerReferralForBooking error:', error.message);
    return { data: null, error };
  }
}

// Revenue per treatment, broken out by branch, for PAID bookings only in the
// given date range. Always returns every branch that has at least one
// matching paid booking (1 column when branchId is a concrete branch —
// withBranch scopes the query — N columns when branchId is Overall).
// from/to are ISO dates (inclusive); omit for all-time.
export async function getTreatmentRevenueByBranch({ branchId, from, to } = {}) {
  try {
    const PAGE_SIZE = 1000; // PostgREST caps unpaginated responses at 1000 rows
    const bookings = [];
    for (let offset = 0; ; offset += PAGE_SIZE) {
      let query = supabase
        .from('bookings')
        .select('treatment_name_snapshot, final_amount, branch_id, branches(name)')
        .eq('payment_status', 'paid');
      if (from) query = query.gte('date', from);
      if (to) query = query.lte('date', to);
      query = withBranch(query, branchId);
      const { data: page, error } = await query.range(offset, offset + PAGE_SIZE - 1);
      if (error) throw error;
      bookings.push(...(page || []));
      if (!page || page.length < PAGE_SIZE) break;
    }

    const branchMap = new Map();     // branch_id -> branch name
    const treatmentMap = new Map();    // treatment name -> { [branchId]: { revenue, count } }
    const branchTotals = {};         // branch_id -> { revenue, count }
    let grandTotalRevenue = 0;
    let grandTotalCount = 0;

    for (const b of (bookings || [])) {
      const svc = b.treatment_name_snapshot || 'Unknown Treatment';
      const bId = b.branch_id;
      const bName = b.branches?.name || 'Unknown Branch';
      const amount = Number(b.final_amount) || 0;

      if (!branchMap.has(bId)) branchMap.set(bId, bName);
      if (!treatmentMap.has(svc)) treatmentMap.set(svc, {});
      const svcRow = treatmentMap.get(svc);
      if (!svcRow[bId]) svcRow[bId] = { revenue: 0, count: 0 };
      svcRow[bId].revenue = Math.round((svcRow[bId].revenue + amount) * 100) / 100;
      svcRow[bId].count += 1;

      if (!branchTotals[bId]) branchTotals[bId] = { revenue: 0, count: 0 };
      branchTotals[bId].revenue = Math.round((branchTotals[bId].revenue + amount) * 100) / 100;
      branchTotals[bId].count += 1;

      grandTotalRevenue = Math.round((grandTotalRevenue + amount) * 100) / 100;
      grandTotalCount += 1;
    }

    const branches = Array.from(branchMap.entries())
      .map(([id, name]) => ({ id, name }))
      .sort((a, b) => a.name.localeCompare(b.name));

    const treatments = Array.from(treatmentMap.entries()).map(([name, byBranch]) => {
      const totalRevenue = branches.reduce((s, br) => s + (byBranch[br.id]?.revenue || 0), 0);
      const totalCount = branches.reduce((s, br) => s + (byBranch[br.id]?.count || 0), 0);
      return {
        treatmentName: name,
        byBranch,
        totalRevenue: Math.round(totalRevenue * 100) / 100,
        totalCount,
      };
    }).sort((a, b) => b.totalRevenue - a.totalRevenue);

    return {
      data: { branches, treatments, branchTotals, grandTotalRevenue, grandTotalCount },
      error: null,
    };
  } catch (error) {
    console.error('[API] getTreatmentRevenueByBranch error:', error.message);
    return { data: null, error };
  }
}

// Self-service (public-flow) referral rewards this booking's customer has EARNED
// as a referrer but that still await a manager/admin's Wallet-vs-Voucher decision
// (customer_referrals.requires_manual_reward = true — see migration-072). Only
// includes rows where the referred customer's original booking is Completed, i.e.
// the reward is actually earned, not just pending on a future visit. Used by
// PaymentModal to prompt staff at the REFERRER's next checkout, since the
// customer flow itself never gets to choose wallet vs voucher.
export async function fetchPendingReferralRewardsForBooking(bookingId) {
  try {
    if (!CUSTOMER_REFERRALS_ENABLED || !bookingId) return { data: [], error: null };

    const { data: booking, error: bErr } = await supabase
      .from('bookings')
      .select('customer_id')
      .eq('id', bookingId)
      .single();
    if (bErr) throw bErr;
    if (!booking?.customer_id) return { data: [], error: null };

    const { data, error } = await supabase
      .from('customer_referrals')
      .select(`
        id,
        referred:customers!customer_referrals_referred_customer_id_fkey(id, full_name),
        booking:bookings!customer_referrals_booking_id_fkey!inner(status)
      `)
      .eq('referring_customer_id', booking.customer_id)
      .eq('reward_status', 'pending')
      .eq('requires_manual_reward', true)
      .eq('booking.status', 'Completed')
      .order('created_at', { ascending: true });
    if (error) throw error;

    return {
      data: (data || []).map((row) => ({
        referralId: row.id,
        referredName: row.referred?.full_name || 'A referred customer',
      })),
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchPendingReferralRewardsForBooking error:', error.message);
    return { data: [], error };
  }
}

/**
 * Change a booking's status. The lifecycle rules, the permission check, the audit row and the side effects (referral credit,
 * review-request outreach) now run on the server as the `booking.set_status` action (migration-012, CMD-78); this keeps the
 * old signature and the old error codes so no screen changes.
 */
export async function updateBookingStatus({ bookingId, newStatus, reason }) {
  try {
    const result = await runAction('booking.set_status', { bookingId, status: newStatus, reason });
    if (!result.ok) return { data: null, error: result.error };

    capture('staff_booking_status_changed', { from_status: result.data?.from_status, to_status: newStatus });
    return { data: { success: true, bookingId, status: result.data?.status ?? newStatus }, error: null };
  } catch (error) {
    console.error('[API] updateBookingStatus error:', error.message);
    return { data: null, error };
  }
}

/** Check a patient in (or undo it): migration 041 actions. `undo: true` clears the arrival. */
export async function checkInBooking({ bookingId, undo = false }) {
  try {
    const result = await runAction(undo ? 'booking.check_in_undo' : 'booking.check_in', { bookingId });
    if (!result.ok) return { data: null, error: result.error };
    return { data: { success: true, bookingId, arrivedAt: result.data?.arrived_at ?? null }, error: null };
  } catch (error) {
    console.error('[API] checkInBooking error:', error.message);
    return { data: null, error };
  }
}

/** The booking's events for the panel's History tab (migration 041 `booking_history`). `missing: true` = the function isn't in this database yet. */
export async function fetchBookingHistory(bookingId) {
  const { data, error } = await supabase.rpc('booking_history', { p_booking: bookingId });
  if (error) return { data: null, missing: error.code === 'PGRST202' || error.code === '42883', error };
  return { data: data || [], missing: false, error: null };
}

/** Undo one History row: check in has its own undo; everything else goes through act_undo with the logged action id. */
export async function undoBookingEvent({ row, bookingId }) {
  const { name, inputs } = undoActionFor({ ...row, bookingId });
  const result = await runAction(name, inputs);
  return result.ok ? { error: null } : { error: result.error };
}

export async function assignDentist({ bookingId, dentistIds = [], chairId }) {
  try {
    // Support legacy single dentistId param
    const ids = Array.isArray(dentistIds) ? dentistIds.filter(Boolean) : (dentistIds ? [dentistIds] : []);

    // 1. Fetch booking (include chair_id + date for attendance check)
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, status, is_locked, branch_id, chair_id, date, start_time')
      .eq('id', bookingId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }

    // 2. Lifecycle checks
    const mutationError = validateBookingMutation(booking);
    if (mutationError) return { data: null, error: mutationError };

    // 3. Auth
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // 4. Validate all dentists are active
    const primaryId = ids[0] || null;
    let dentistNameSnapshot = null;

    if (ids.length > 0) {
      const { data: dentistsData } = await supabase
        .from('dentists')
        .select('id, name, is_active, branch_id')
        .in('id', ids);

      const inactive = (dentistsData || []).find(t => !t.is_active);
      if (inactive) {
        return { data: null, error: { code: 'DENTIST_INACTIVE', message: `Cannot assign inactive dentist: ${inactive.name}` } };
      }

      const wrongBranch = (dentistsData || []).find(t => t.branch_id !== booking.branch_id);
      if (wrongBranch) {
        return { data: null, error: { code: 'INVALID_DENTIST', message: `${wrongBranch.name} is not available in this branch.` } };
      }

      if (booking.date) {
        const { data: attendanceRecords } = await supabase
          .from('dentist_attendance')
          .select('dentist_id, status, check_out_time')
          .in('dentist_id', ids)
          .eq('date', booking.date);

        const absent = (attendanceRecords || []).find(a =>
          a.status === 'Absent' || LEAVE_LIKE_ATTENDANCE_STATUSES.includes(a.status)
        );
        if (absent) {
          const absentDentist = (dentistsData || []).find(t => t.id === absent.dentist_id);
          return { data: null, error: { code: 'DENTIST_ABSENT', message: `Cannot assign ${absentDentist?.name || 'dentist'}: marked as ${absent.status} for this date.` } };
        }

        const checkedOut = (attendanceRecords || []).find(a =>
          isAfterCheckout(a.check_out_time, booking.date, booking.start_time)
        );
        if (checkedOut) {
          const checkedOutDentist = (dentistsData || []).find(t => t.id === checkedOut.dentist_id);
          return { data: null, error: { code: 'DENTIST_CHECKED_OUT', message: `Cannot assign ${checkedOutDentist?.name || 'dentist'}: already checked out for this date.` } };
        }
      }

      const primary = (dentistsData || []).find(t => t.id === primaryId);
      dentistNameSnapshot = primary?.name || null;
    }

    // 5. Build update payload (primary dentist on bookings table)
    const updatePayload = {
      dentist_id: primaryId,
      dentist_name_snapshot: dentistNameSnapshot,
    };

    // 6. Chair assignment (if chairId provided)
    if (chairId !== undefined) {
      if (chairId === null) {
        updatePayload.chair_id = null;
        updatePayload.chair_name_snapshot = null;
      } else {
        const { data: chair } = await supabase
          .from('chairs')
          .select('name')
          .eq('id', chairId)
          .single();
        updatePayload.chair_id = chairId;
        updatePayload.chair_name_snapshot = chair?.name || null;
      }
    } else {
      if (booking.chair_id) {
        const { data: chair } = await supabase
          .from('chairs')
          .select('name')
          .eq('id', booking.chair_id)
          .single();
        updatePayload.chair_name_snapshot = chair?.name || null;
      }
    }

    // 7. Update primary dentist on bookings table
    const { data: updated, error: updateError } = await supabase
      .from('bookings')
      .update(updatePayload)
      .eq('id', bookingId)
      .select('id, dentist_id, chair_id')
      .single();

    if (updateError) {
      if (updateError.code === '23P01') {
        return { data: null, error: { code: 'DENTIST_CONFLICT', message: 'Dentist is already booked during this time slot.' } };
      }
      throw updateError;
    }

    // 8. Sync junction table: preserve per-dentist times where possible
    const { data: existingBt } = await supabase.from('booking_dentists').select('dentist_id, start_time, end_time').eq('booking_id', bookingId);
    const existingTimeMap = {};
    (existingBt || []).forEach(bt => { existingTimeMap[bt.dentist_id] = { start_time: bt.start_time, end_time: bt.end_time }; });

    await supabase.from('booking_dentists').delete().eq('booking_id', bookingId);

    if (ids.length > 0) {
      // Fetch booking times for default
      const { data: bk } = await supabase.from('bookings').select('start_time, end_time').eq('id', bookingId).single();
      const rows = ids.map(tid => ({
        booking_id: bookingId,
        dentist_id: tid,
        start_time: existingTimeMap[tid]?.start_time || bk?.start_time || null,
        end_time: existingTimeMap[tid]?.end_time || bk?.end_time || null,
      }));
      const { error: junctionError } = await supabase.from('booking_dentists').insert(rows);
      if (junctionError) {
        console.warn('[API] booking_dentists insert warning:', junctionError.message);
      }
    }

    return { data: { success: true, bookingId, dentistIds: ids, chairId: updated.chair_id }, error: null };
  } catch (error) {
    console.error('[API] assignDentist error:', error.message);
    return { data: null, error };
  }
}

export async function createTreatmentNote({ bookingId, customerId, dentistId, note }) {
  try {
    if (!note || !note.trim()) {
      return { data: null, error: { code: 'EMPTY_NOTE', message: 'Note text is required.' } };
    }

    const { data, error } = await supabase
      .from('treatment_notes')
      .insert({
        booking_id: bookingId || null,
        customer_id: customerId || null,
        dentist_id: dentistId || null,
        note: note.trim(),
      })
      .select('id, note, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createTreatmentNote error:', error.message);
    return { data: null, error };
  }
}

export async function fetchTreatmentNotesForCustomer(customerId) {
  try {
    const { data, error } = await supabase
      .from('treatment_notes')
      .select('id, booking_id, note, created_at, dentist:dentists(id, name)')
      .eq('customer_id', customerId)
      .order('created_at', { ascending: false });

    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchTreatmentNotesForCustomer error:', error.message);
    return { data: [], error };
  }
}

export async function fetchRelatedUnpaidBookings({ customerName, date, excludeBookingId }) {
  try {
    const { data, error } = await supabase
      .from('bookings')
      .select('id, booking_number, customer_name, date, start_time, end_time, base_amount, discount_amount, final_amount, discount_status, discount_reason, discount_requested_to, updated_at, payment_status, status, treatment:treatments(name, duration_minutes), chair:chairs(name), dentist:dentists(name), payments(amount), payment_refunds(amount)')
      .eq('customer_name', customerName)
      .eq('date', date)
      .not('status', 'in', '("Cancelled","No Show")')
      .neq('id', excludeBookingId)
      .order('start_time');

    if (error) throw error;
    // "Unpaid" = nothing held on it (payments − refunds = 0), decided from the payments like every other money figure — the same rule the
    // calendar's Prev. due uses to drop these siblings, so the two can never disagree.
    return { data: (data || []).filter((b) => paidPaisa(b) === 0), error: null };
  } catch (error) {
    console.error('[API] fetchRelatedUnpaidBookings error:', error.message);
    return { data: [], error };
  }
}

export async function updateDentistTime({ bookingId, dentistId, startTime, endTime }) {
  try {
    const { error } = await supabase
      .from('booking_dentists')
      .update({ start_time: startTime, end_time: endTime })
      .eq('booking_id', bookingId)
      .eq('dentist_id', dentistId);

    if (error) throw error;
    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] updateDentistTime error:', error.message);
    return { data: null, error };
  }
}

// Resizes a shared booking's time for ALL assigned dentists at once, plus the
// parent bookings row — the calendar's default (non-Cmd) resize gesture. Keeps
// every booking_dentists row and the canonical bookings.start_time/end_time in
// agreement, unlike updateDentistTime (which only ever touches one dentist's
// row and is reserved for the explicit Cmd/Ctrl-selected independent-resize case).
// Without this, resizing one dentist's card silently desyncs it from the rest
// of the booking with no warning — see calendar/index.jsx handleBookingResize.
export async function resizeSharedBookingTime({ bookingId, startTime, endTime }) {
  try {
    // bookings is ground truth (same order/failure policy as rescheduleBooking):
    // update it first and fail loudly if it errors. booking_dentists is synced
    // second, best-effort — if that write fails, bookings is still correct and
    // every reader outside the calendar (receipts, reschedule dialogs) is fine;
    // only the calendar's per-column display would lag until the next successful
    // write. Updating booking_dentists FIRST would risk the opposite and worse
    // failure: every dentist's row moved but bookings left stale, recreating
    // the exact class of desync this function exists to prevent.
    const { error: bookingError } = await supabase
      .from('bookings')
      .update({ start_time: startTime, end_time: endTime })
      .eq('id', bookingId);
    if (bookingError) throw bookingError;

    const { error: dentistsError } = await supabase
      .from('booking_dentists')
      .update({ start_time: startTime, end_time: endTime })
      .eq('booking_id', bookingId);
    if (dentistsError) {
      console.error('[API] resizeSharedBookingTime booking_dentists sync error:', dentistsError.message);
    }

    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] resizeSharedBookingTime error:', error.message);
    return { data: null, error };
  }
}

export async function updateBookingDetails({ bookingId, customerName, customerPhone, treatmentId, date, startTime, specialRequests, referredBy }) {
  try {
    customerName = toTitleCase(customerName);
    // 1. Fetch current booking
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, status, is_locked, payment_status, treatment_id, date, start_time, branch_id, base_amount, discount_amount, final_amount, customer_name, customer_phone, treatment:treatments(duration_minutes)')
      .eq('id', bookingId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }

    // 2. Lifecycle checks
    const mutationError = validateBookingMutation(booking);
    if (mutationError) return { data: null, error: mutationError };

    // 3. Auth
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // 4. Build update payload with only changed fields
    const updatePayload = {};

    if (customerName !== undefined && customerName !== null) {
      updatePayload.customer_name = customerName;
    }
    if (customerPhone !== undefined) {
      updatePayload.customer_phone = toE164(customerPhone);

      // Only re-resolve when there's an actual number to resolve against — if
      // the phone is being cleared (null/blank, e.g. "wrong number, don't have
      // the real one"), there's nothing to look up or match. Re-linking on an
      // empty phone would create a fresh phone-less orphan customer on every
      // such edit (toE164(null) => null, which matches nothing and always
      // falls through to "create new"); leave customer_id untouched instead,
      // same as before this fix — only the display snapshot clears.
      //
      // Editing the phone here previously only touched this cosmetic snapshot,
      // never bookings.customer_id — so the booking could display a corrected
      // name/phone while staying silently linked to the WRONG customer record
      // underneath (caught twice in prod: two different real customers both
      // named "Thinley Yanchen", one holding a Premium Club Membership, the
      // other not — a phone edit here left customer_id pointed at the wrong
      // one both times). Re-resolve customer_id the same way booking creation
      // does, so the link can never drift from what's actually displayed.
      const normalizedPhone = toE164(customerPhone);
      if (normalizedPhone) {
        const { data: branch, error: branchError } = await supabase
          .from('branches')
          .select('org_id')
          .eq('id', booking.branch_id)
          .single();
        if (branchError) throw branchError;

        if (updatePayload.customer_name) {
          // Name was explicitly (re)typed alongside the phone — findOrCreateCustomer's
          // "refresh stale fields on match" behavior is exactly what's wanted here,
          // same as booking creation.
          const { data: resolved, error: resolveError } = await findOrCreateCustomer({
            orgId: branch.org_id,
            branchId: booking.branch_id,
            fullName: updatePayload.customer_name,
            phone: customerPhone,
          });
          if (resolveError) return { data: null, error: resolveError };
          updatePayload.customer_id = resolved.customerId;
        } else {
          // Phone changed but name didn't come with it — a plain lookup, NOT
          // findOrCreateCustomer, because that would overwrite whatever real
          // customer this phone belongs to with this booking's OLD (possibly
          // stale/wrong) name snapshot. Link to the matched customer as-is;
          // only fall back to creating a new one (safe to name from the
          // booking's snapshot, since nothing existing gets overwritten).
          const { data: existing, error: lookupError } = await supabase
            .from('customers')
            .select('id')
            .eq('org_id', branch.org_id)
            .eq('phone', normalizedPhone)
            .limit(1)
            .maybeSingle();
          if (lookupError) throw lookupError;

          if (existing) {
            updatePayload.customer_id = existing.id;
          } else {
            const { data: resolved, error: resolveError } = await findOrCreateCustomer({
              orgId: branch.org_id,
              branchId: booking.branch_id,
              fullName: booking.customer_name,
              phone: customerPhone,
            });
            if (resolveError) return { data: null, error: resolveError };
            updatePayload.customer_id = resolved.customerId;
          }
        }
      }
    }
    if (specialRequests !== undefined) {
      updatePayload.special_requests = specialRequests || null;
    }
    if (referredBy !== undefined) {
      updatePayload.referred_by = referredBy || null;
    }

    // 5. If treatment changed, recalculate financials and duration
    const effectiveTreatmentId = treatmentId !== undefined ? treatmentId : booking.treatment_id;
    let newTreatmentDurationMinutes = null;
    if (treatmentId && treatmentId !== booking.treatment_id) {
      const { data: newTreatment, error: svcError } = await supabase
        .from('treatments')
        .select('id, name, duration_minutes, price_npr')
        .eq('id', treatmentId)
        .single();

      if (svcError || !newTreatment) {
        return { data: null, error: { code: 'TREATMENT_NOT_FOUND', message: 'Selected treatment not found.' } };
      }

      newTreatmentDurationMinutes = newTreatment.duration_minutes;
      updatePayload.treatment_id = treatmentId;
      updatePayload.treatment_name_snapshot = newTreatment.name;
      updatePayload.base_amount = newTreatment.price_npr;
      // Preserve existing discount amount
      const discountAmt = Number(booking.discount_amount || 0);
      updatePayload.final_amount = Math.max(0, newTreatment.price_npr - discountAmt);

      // Recalculate end_time based on new duration
      const effectiveStartTime = startTime || booking.start_time;
      updatePayload.end_time = addMinutesToTime(effectiveStartTime.slice(0, 5), newTreatment.duration_minutes);

      // Recompute payment_status — price change can leave a stale 'paid' status
      const { data: paymentsRows } = await supabase
        .from('payments')
        .select('amount')
        .eq('booking_id', bookingId);
      const amountPaid = (paymentsRows || []).reduce((sum, p) => sum + Number(p.amount), 0);
      const newFinalAmount = updatePayload.final_amount;
      updatePayload.payment_status =
        amountPaid <= 0 ? 'unpaid' : amountPaid >= newFinalAmount ? 'paid' : 'partial';
    }

    // 6. If date or time changed, recalculate end_time and check conflicts
    const dateChanged = date && date !== booking.date;
    const timeChanged = startTime && startTime !== booking.start_time;

    if (dateChanged) {
      updatePayload.date = date;
    }
    if (timeChanged) {
      updatePayload.start_time = startTime;
    }

    // Recalculate end_time if time changed but treatment didn't (treatment change already handled above)
    if (timeChanged && !updatePayload.end_time) {
      const durationMinutes = booking.treatment?.duration_minutes;
      if (durationMinutes) {
        updatePayload.end_time = addMinutesToTime(startTime.slice(0, 5), durationMinutes);
      }
    }

    // Note: Scheduling conflicts are enforced by DB constraints (error 23P01 handled below)

    // 8. Only update if there are changes
    if (Object.keys(updatePayload).length === 0) {
      return { data: { success: true, bookingId, noChanges: true }, error: null };
    }

    // 9. Update
    const { data: updated, error: updateError } = await supabase
      .from('bookings')
      .update(updatePayload)
      .eq('id', bookingId)
      .select('id')
      .single();

    if (updateError) {
      if (updateError.code === '23P01' || updateError.code === 'P0003') {
        return { data: null, error: { code: 'SCHEDULING_CONFLICT', message: 'The new date/time conflicts with an existing booking.' } };
      }
      throw updateError;
    }

    // 10. Extending the treatment changes duration — keep any co-assigned
    // dentist's booking_dentists row in sync, since getCalendarBookings
    // reads end_time from this junction row, not just bookings.end_time.
    if (newTreatmentDurationMinutes) {
      const { data: btRows } = await supabase
        .from('booking_dentists')
        .select('dentist_id, start_time')
        .eq('booking_id', bookingId);
      for (const row of (btRows || [])) {
        if (!row.start_time) continue;
        const newEndTime = addMinutesToTime(row.start_time.slice(0, 5), newTreatmentDurationMinutes);
        const { error: btUpdateError } = await supabase
          .from('booking_dentists')
          .update({ end_time: newEndTime })
          .eq('booking_id', bookingId)
          .eq('dentist_id', row.dentist_id);
        if (btUpdateError) console.warn('[API] booking_dentists end_time sync warning:', btUpdateError.message);
      }
    }

    return { data: { success: true, bookingId }, error: null };
  } catch (error) {
    console.error('[API] updateBookingDetails error:', error.message);
    return { data: null, error };
  }
}

export async function applyDiscount({ bookingId, discountType, discountValue, discountReason, requestedTo }) {
  try {
    // 1. Fetch booking
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, status, is_locked, base_amount, payment_status')
      .eq('id', bookingId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }

    const { data: paymentsRows } = await supabase
      .from('payments')
      .select('amount')
      .eq('booking_id', bookingId);
    const amountPaid = (paymentsRows || []).reduce((sum, p) => sum + Number(p.amount), 0);

    // 2. Lifecycle checks — allow discounts on completed-but-unpaid (standard cash-spa flow)
    if (booking.is_locked) {
      return { data: null, error: { code: 'DAY_LOCKED', message: 'This day has been closed. No further modifications allowed.' } };
    }
    if (['Cancelled', 'No Show'].includes(booking.status)) {
      return { data: null, error: { code: 'BOOKING_IMMUTABLE', message: `${booking.status} bookings cannot be modified.` } };
    }
    if (booking.payment_status === 'paid') {
      return { data: null, error: { code: 'BOOKING_IMMUTABLE', message: 'Cannot modify discount on a paid booking.' } };
    }

    // 4. Auth + role
    const { user, profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // 5. Compute discount amount
    const baseAmount = Number(booking.base_amount);
    let discountAmount;
    let effectivePercent;

    if (discountType === 'percentage') {
      effectivePercent = Number(discountValue) / 100;
      discountAmount = Math.round(baseAmount * effectivePercent * 100) / 100;
    } else if (discountType === 'fixed') {
      discountAmount = Number(discountValue);
      effectivePercent = discountAmount / baseAmount;
    } else {
      return { data: null, error: { code: 'INVALID_DISCOUNT_TYPE', message: 'Discount type must be "percentage" or "fixed".' } };
    }

    if (discountAmount < 0 || discountAmount > baseAmount) {
      return { data: null, error: { code: 'INVALID_DISCOUNT_VALUE', message: 'Discount cannot be negative or exceed base amount.' } };
    }

    // A discount can't push final_amount below what's already been collected —
    // that would silently hide an overpayment (amountDue clamps to 0 in the UI).
    if (amountPaid > 0 && (baseAmount - discountAmount) < amountPaid) {
      const maxDiscountAmount = baseAmount - amountPaid;
      const maxPercentCap = Math.round((maxDiscountAmount / baseAmount) * 100);
      return {
        data: null,
        error: {
          code: 'DISCOUNT_BELOW_PAID',
          message: `Discount cannot reduce the total below the amount already paid (NPR ${amountPaid}). Maximum discount: ${maxPercentCap}%.`,
        },
      };
    }

    // Hard ceiling: staff request can't exceed 50%; manager/admin can go to 100%.
    const hardCeiling = profile.role === 'staff' ? STAFF_REQUEST_CEILING : DISCOUNT_LIMITS[profile.role];
    if (effectivePercent > hardCeiling + 1e-9) {
      return { data: null, error: { code: 'DISCOUNT_LIMIT_EXCEEDED', message: `Discount cannot exceed ${Math.round(hardCeiling * 100)}%.` } };
    }

    // 6. Role-based limit check (exceeding direct-apply sends to pending approval)
    const maxPercent = DISCOUNT_LIMITS[profile.role];

    // 7. Discount reason required
    if (!discountReason || !discountReason.trim()) {
      return { data: null, error: { code: 'DISCOUNT_REASON_REQUIRED', message: 'A reason is required when applying a discount.' } };
    }

    // 8. If staff exceeds limit, set to pending instead of blocking
    const isWithinLimit = effectivePercent <= maxPercent;

    // Over-limit discounts must be routed to a specific approver.
    if (!isWithinLimit && !requestedTo) {
      return { data: null, error: { code: 'APPROVER_REQUIRED', message: 'Select a manager or admin to send this discount request to.' } };
    }

    const updatePayload = {
      discount_amount: discountAmount,
      discount_reason: discountReason.trim(),
      discount_status: isWithinLimit ? 'approved' : 'pending',
      discount_approved_by: isWithinLimit ? user.id : null,
      discount_requested_by: isWithinLimit ? null : user.id,
      discount_requested_to: isWithinLimit ? null : requestedTo,
    };

    // A discount applied while already-collected — reflect the new balance
    // immediately (e.g. discounting a 'partial' booking down to exactly
    // amountPaid should flip it to 'paid') rather than waiting on a payments
    // INSERT trigger that won't fire here.
    if (isWithinLimit) {
      const newFinalAmount = baseAmount - discountAmount;
      updatePayload.payment_status =
        amountPaid <= 0 ? 'unpaid' : amountPaid >= newFinalAmount ? 'paid' : 'partial';
    }

    // 9. Update booking — trigger recomputes final_amount
    const { data: updated, error: updateError } = await supabase
      .from('bookings')
      .update(updatePayload)
      .eq('id', bookingId)
      .select('id, discount_amount, final_amount, discount_status')
      .single();

    if (updateError) throw updateError;

    // A 100%-approved discount leaves nothing to collect — settle it immediately
    // rather than leaving payment_status stuck on "unpaid" waiting for a Record
    // Payment click that would otherwise be rejected as "already fully paid".
    // Insert a zero-amount payment row so the existing SUM-based trigger
    // (update_booking_payment_status) recomputes payment_status to 'paid'.
    if (updated.discount_status === 'approved' && Number(updated.final_amount) <= 0 && booking.payment_status !== 'paid') {
      const { error: settleError } = await supabase
        .from('payments')
        .insert({
          booking_id: bookingId,
          amount: 0,
          payment_mode: 'No Charge',
          recorded_by: user.id,
          notes: 'Auto-settled — 100% discount leaves no balance due',
        });
      if (settleError) throw settleError;
    }

    capture(updated.discount_status === 'pending' ? 'staff_discount_requested' : 'staff_discount_applied', {
      discount_type: discountType,
      discount_value: discountValue,
      discount_amount_npr: Number(updated.discount_amount),
    });
    return {
      data: {
        success: true,
        bookingId,
        discountAmount: Number(updated.discount_amount),
        finalAmount: Number(updated.final_amount),
        discountStatus: updated.discount_status,
        isPending: updated.discount_status === 'pending',
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] applyDiscount error:', error.message);
    return { data: null, error };
  }
}

/**
 * Fetch bookings with pending discount requests (manager view).
 */
export async function fetchPendingDiscounts(branchId) {
  try {
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    let query = supabase
      .from('bookings')
      .select(`
        id, booking_number, customer_name, date, start_time,
        base_amount, discount_amount, final_amount, discount_reason,
        status, treatment_id, treatments:treatment_id(name),
        requester:users!discount_requested_by(full_name)
      `)
      .eq('discount_status', 'pending')
      .eq('discount_requested_to', user.id)
      .eq('is_locked', false)
      .order('created_at', { ascending: false });
    query = withBranch(query, branchId);

    const { data, error } = await query;

    if (error) throw error;

    return {
      data: (data || []).map(b => ({
        bookingId: b.id,
        bookingNumber: b.booking_number,
        customerName: b.customer_name,
        date: b.date,
        startTime: b.start_time,
        baseAmount: Number(b.base_amount),
        discountAmount: Number(b.discount_amount),
        finalAmount: Number(b.final_amount),
        discountReason: b.discount_reason,
        discountPercent: Number(b.base_amount) > 0
          ? Math.round((Number(b.discount_amount) / Number(b.base_amount)) * 100)
          : 0,
        status: b.status,
        treatmentName: b.treatments?.name || '—',
        requestedByName: b.requester?.full_name || null,
      })),
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchPendingDiscounts error:', error.message);
    return { data: null, error };
  }
}

/**
 * Count of pending discount requests routed to the current user (the approver),
 * scoped to a branch. Powers the sidebar "Dashboard" approval badge.
 */
export async function fetchPendingApprovalCount(branchId) {
  try {
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { count: 0, error: authError };

    let query = supabase
      .from('bookings')
      .select('id', { count: 'exact', head: true })
      .eq('discount_status', 'pending')
      .eq('discount_requested_to', user.id)
      .eq('is_locked', false);
    query = withBranch(query, branchId);

    const { count, error } = await query;

    if (error) throw error;
    return { count: count || 0, error: null };
  } catch (error) {
    console.error('[API] fetchPendingApprovalCount error:', error.message);
    return { count: 0, error };
  }
}

/**
 * List the managers/admins the current user may send a discount request to.
 * Backed by the list_discount_approvers() SECURITY DEFINER function.
 */
export async function fetchDiscountApprovers() {
  try {
    const { data, error } = await supabase.rpc('list_discount_approvers');
    if (error) throw error;
    return {
      data: (data || []).map(u => ({ id: u.id, fullName: u.full_name, role: u.role })),
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchDiscountApprovers error:', error.message);
    return { data: null, error };
  }
}

/**
 * All discounts for a branch (pending + approved) with requester/approver
 * names — powers the manager/admin Discounts page.
 */
export async function fetchAllDiscounts(branchId) {
  try {
    let query = supabase
      .from('bookings')
      .select(`
        id, booking_number, customer_name, date, start_time,
        base_amount, discount_amount, final_amount, discount_reason,
        discount_status, status, treatment_id,
        treatments:treatment_id(name),
        requester:users!discount_requested_by(full_name),
        approver:users!discount_approved_by(full_name),
        requestedTo:users!discount_requested_to(full_name)
      `)
      .neq('discount_status', 'none')
      .order('created_at', { ascending: false });
    query = withBranch(query, branchId);

    const { data, error } = await query;

    if (error) throw error;

    return {
      data: (data || []).map(b => ({
        bookingId: b.id,
        bookingNumber: b.booking_number,
        customerName: b.customer_name,
        date: b.date,
        startTime: b.start_time,
        treatmentName: b.treatments?.name || '—',
        baseAmount: Number(b.base_amount),
        discountAmount: Number(b.discount_amount),
        finalAmount: Number(b.final_amount),
        discountPercent: Number(b.base_amount) > 0
          ? Math.round((Number(b.discount_amount) / Number(b.base_amount)) * 100)
          : 0,
        discountReason: b.discount_reason,
        discountStatus: b.discount_status,
        status: b.status,
        requestedByName: b.requester?.full_name || null,
        approvedByName: b.approver?.full_name || null,
        requestedToName: b.requestedTo?.full_name || null,
      })),
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchAllDiscounts error:', error.message);
    return { data: null, error };
  }
}

/**
 * Approve a pending discount (manager/admin only).
 */
export async function approveDiscount(bookingId) {
  try {
    const { user, profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (profile.role === 'staff') {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers can approve discounts.' } };
    }

    // Fetch booking to validate state before approval
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, payment_status, is_locked, discount_status, discount_requested_by, base_amount, discount_amount, booking_number, customer_name')
      .eq('id', bookingId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }

    // Cannot modify discount on paid or locked bookings
    if (booking.payment_status === 'paid') {
      return { data: null, error: { code: 'BOOKING_IMMUTABLE', message: 'Cannot modify discount on a paid booking.' } };
    }
    if (booking.is_locked) {
      return { data: null, error: { code: 'BOOKING_LOCKED', message: 'Cannot modify discount on a locked booking.' } };
    }
    if (booking.discount_status !== 'pending') {
      return { data: null, error: { code: 'INVALID_STATE', message: 'Discount is not pending approval.' } };
    }

    const { data: updated, error: updateError } = await supabase
      .from('bookings')
      .update({
        discount_status: 'approved',
        discount_approved_by: user.id,
      })
      .eq('id', bookingId)
      .eq('discount_status', 'pending')
      .select('id, discount_amount, final_amount, discount_status')
      .single();

    if (updateError) {
      if (updateError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Booking not found or discount is not pending.' } };
      }
      throw updateError;
    }

    await notifyDiscountDecision(booking, 'approved');

    capture('staff_discount_approved', { booking_id: bookingId });
    return { data: { success: true, bookingId, discountStatus: 'approved' }, error: null };
  } catch (error) {
    console.error('[API] approveDiscount error:', error.message);
    return { data: null, error };
  }
}

/**
 * Reject a pending discount — resets discount to zero (manager/admin only).
 */
export async function rejectDiscount(bookingId) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (profile.role === 'staff') {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers can reject discounts.' } };
    }

    // Fetch booking to validate state before rejection
    const { data: booking, error: fetchError } = await supabase
      .from('bookings')
      .select('id, payment_status, is_locked, discount_status, discount_requested_by, base_amount, discount_amount, booking_number, customer_name')
      .eq('id', bookingId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Booking not found.' } };
      }
      throw fetchError;
    }

    // Cannot modify discount on paid or locked bookings
    if (booking.payment_status === 'paid') {
      return { data: null, error: { code: 'BOOKING_IMMUTABLE', message: 'Cannot modify discount on a paid booking.' } };
    }
    if (booking.is_locked) {
      return { data: null, error: { code: 'BOOKING_LOCKED', message: 'Cannot modify discount on a locked booking.' } };
    }
    if (booking.discount_status !== 'pending') {
      return { data: null, error: { code: 'INVALID_STATE', message: 'Discount is not pending.' } };
    }

    const { data: updated, error: updateError } = await supabase
      .from('bookings')
      .update({
        discount_amount: 0,
        discount_status: 'none',
        discount_approved_by: null,
        discount_reason: null,
        discount_requested_by: null,
        discount_requested_to: null,
      })
      .eq('id', bookingId)
      .eq('discount_status', 'pending')
      .select('id, discount_amount, final_amount, discount_status')
      .single();

    if (updateError) {
      if (updateError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Booking not found or discount is not pending.' } };
      }
      throw updateError;
    }

    await notifyDiscountDecision(booking, 'declined');

    capture('staff_discount_rejected', { booking_id: bookingId });
    return { data: { success: true, bookingId, discountStatus: 'none' }, error: null };
  } catch (error) {
    console.error('[API] rejectDiscount error:', error.message);
    return { data: null, error };
  }
}

/**
 * Notify the staff member who requested a discount that it was approved/declined.
 * Best-effort: never blocks or fails the parent decision if the insert errors.
 */
async function notifyDiscountDecision(booking, decision) {
  try {
    if (!booking?.discount_requested_by) return;

    const base = Number(booking.base_amount) || 0;
    const amount = Number(booking.discount_amount) || 0;
    const percent = base > 0 ? Math.round((amount / base) * 100) : 0;
    const who = booking.customer_name ? ` — ${booking.customer_name}` : '';
    const ref = booking.booking_number ? ` (${booking.booking_number})` : '';

    const title = decision === 'approved'
      ? `Discount approved${who}`
      : `Discount declined${who}`;
    const body = decision === 'approved'
      ? `Your ${percent}% discount request${ref} was approved.`
      : `Your ${percent}% discount request${ref} was declined.`;

    await supabase.rpc('enqueue_notification', {
      p_user_id: booking.discount_requested_by,
      p_type: decision === 'approved' ? 'discount_approved' : 'discount_declined',
      p_title: title,
      p_body: body,
      p_booking_id: booking.id,
    });
  } catch (error) {
    console.error('[API] notifyDiscountDecision error:', error.message);
  }
}

/**
 * Fetch the current user's in-app notifications (most recent first).
 */
export async function fetchNotifications(limit = 30) {
  try {
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('notifications')
      .select('id, type, title, body, booking_id, read, created_at')
      .eq('user_id', user.id)
      .order('created_at', { ascending: false })
      .limit(limit);

    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchNotifications error:', error.message);
    return { data: null, error };
  }
}

/**
 * Mark a single notification as read.
 */
export async function markNotificationRead(notificationId) {
  try {
    const { error } = await supabase
      .from('notifications')
      .update({ read: true })
      .eq('id', notificationId);
    if (error) throw error;
    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] markNotificationRead error:', error.message);
    return { data: null, error };
  }
}

/**
 * Mark all of the current user's notifications as read.
 */
export async function markAllNotificationsRead() {
  try {
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { error } = await supabase
      .from('notifications')
      .update({ read: true })
      .eq('user_id', user.id)
      .eq('read', false);
    if (error) throw error;
    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] markAllNotificationsRead error:', error.message);
    return { data: null, error };
  }
}

/**
 * Reschedule a booking to a new date/time, optionally with a different dentist or chair (cross-column drag).
 * The checks (lifecycle, paid, dentist availability, chair capacity) and the update run on the server as the
 * `booking.reschedule` action (migration-012, CMD-78); this keeps the old signature and error codes.
 * `newDentistId` / `newChairId`: undefined = leave as is, null or 'unassigned' = clear, an id = assign.
 */
export async function rescheduleBooking({ bookingId, newDate, newStartTime, newDentistId, newChairId }) {
  try {
    const changes = {};
    if (newDentistId !== undefined) changes.dentist_id = newDentistId === 'unassigned' ? null : newDentistId;
    if (newChairId !== undefined) changes.chair_id = newChairId === 'unassigned' ? null : newChairId;

    const result = await runAction('booking.reschedule', { bookingId, date: newDate, startTime: newStartTime, changes });
    if (!result.ok) return { data: null, error: result.error };

    const d = result.data || {};
    return {
      data: {
        success: true,
        bookingId,
        bookingDate: d.date,
        startTime: d.start_time,
        endTime: d.end_time,
        dentistId: d.dentist_id,
        chairId: d.chair_id,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] rescheduleBooking error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Daily Closing & Reconciliation (Phase 5)
// ============================================================

export async function getDailySummary(branchId, date) {
  try {
    const overall = isOverallBranch(branchId);

    // 1. Fetch all bookings for the branch + date
    let bookingsQuery = supabase
      .from('bookings')
      .select('id, status, payment_status, base_amount, discount_amount, final_amount')
      .eq('date', date);
    bookingsQuery = withBranch(bookingsQuery, branchId);
    const { data: bookings, error: bookingsError } = await bookingsQuery;

    if (bookingsError) throw bookingsError;

    const all = bookings || [];
    const totalBookings = all.length;
    const completedBookings = all.filter(b => b.status === 'Completed').length;
    const cancelledBookings = all.filter(b => b.status === 'Cancelled').length;

    // 2. Gross/discount from fully-paid (settled) bookings
    const paid = all.filter(b => b.payment_status === 'paid');
    const grossRevenue = paid.reduce((sum, b) => sum + Number(b.base_amount), 0);
    const totalDiscounts = paid.reduce((sum, b) => sum + Number(b.discount_amount), 0);

    // 3. Outstanding count (Confirmed/Completed not fully paid — unpaid or partial)
    const unpaidCount = all.filter(
      b => ['unpaid', 'partial'].includes(b.payment_status) && ['Confirmed', 'Completed'].includes(b.status)
    ).length;

    // 4. Net revenue = cash actually collected today (full + partial payments),
    //    plus the payment-mode breakdown — both from the payments rows.
    const settledBookingIds = all
      .filter(b => ['paid', 'partial'].includes(b.payment_status))
      .map(b => b.id);
    let netRevenue = 0;
    let paymentBreakdown = { cash: 0, card: 0, fonepay: 0 };

    if (settledBookingIds.length > 0) {
      const { data: payments, error: paymentsError } = await supabase
        .from('payments')
        .select('amount, payment_mode')
        .in('booking_id', settledBookingIds);

      if (paymentsError) throw paymentsError;

      for (const p of (payments || [])) {
        // SessionPackage rows (migration-141) carry a real payments.amount so
        // update_booking_payment_status() can settle the booking (see
        // recordPayment), but that value was already recognized as revenue
        // when the package itself was purchased — it isn't cash collected
        // today, so it's excluded here. Wallet modes (Membership/Referral/Voucher
        // balances, WALLET_MODES) have this identical "already-recognized-elsewhere"
        // property and are excluded the same way.
        if (p.payment_mode === 'SessionPackage' || WALLET_MODES.has(p.payment_mode)) continue;
        const amount = Number(p.amount);
        netRevenue += amount;
        paymentBreakdown[classifyPaymentMode(p.payment_mode)] += amount;
      }
    }

    // 4b. Voucher sales collected today — same cash-in-drawer money as booking
    // payments, so it folds into the same paymentBreakdown buckets (that's the
    // whole point: voucher cash was previously invisible to reconciliation).
    let voucherSalesTotal = 0;
    let vouchersQuery = supabase
      .from('vouchers')
      .select('id')
      .eq('issued_date', date);
    vouchersQuery = withBranch(vouchersQuery, branchId);
    const { data: vouchersToday, error: vouchersError } = await vouchersQuery;
    if (vouchersError) throw vouchersError;

    const voucherIds = (vouchersToday || []).map((v) => v.id);
    if (voucherIds.length > 0) {
      const { data: voucherPayments, error: voucherPaymentsError } = await supabase
        .from('voucher_payments')
        .select('amount, payment_mode')
        .in('voucher_id', voucherIds);
      if (voucherPaymentsError) throw voucherPaymentsError;

      for (const p of (voucherPayments || [])) {
        // Membership-tendered voucher sales are a wallet deduction, not new
        // cash collected today — same "already-recognized-elsewhere" policy
        // as the booking-payments loop above (WALLET_MODES).
        if (WALLET_MODES.has(p.payment_mode)) continue;
        const amount = Number(p.amount);
        voucherSalesTotal += amount;
        netRevenue += amount;
        paymentBreakdown[classifyPaymentMode(p.payment_mode)] += amount;
      }
    }

    // 4c. Membership top-ups + package sales collected today — same
    // recognized-once-at-sale-time policy as vouchers above.
    const { membershipSoldTotal, packageSoldTotal } = await getWalletProductSalesForDate(branchId, date);
    netRevenue += membershipSoldTotal + packageSoldTotal;

    // 5. Check if day is already closed — Overall always live-computes (no per-branch close)
    let existingReport = null;
    if (!overall) {
      const { data } = await supabase
        .from('daily_reports')
        .select('id, closed_at, closed_by')
        .eq('branch_id', resolveBranchId(branchId))
        .eq('report_date', date)
        .maybeSingle();
      existingReport = data;
    }

    return {
      data: {
        totalBookings,
        completedBookings,
        cancelledBookings,
        grossRevenue,
        totalDiscounts,
        netRevenue,
        paymentBreakdown,
        voucherSalesTotal,
        unpaidCount,
        isClosed: !!existingReport,
        closedAt: existingReport?.closed_at || null,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getDailySummary error:', error.message);
    return { data: null, error };
  }
}

// Payment-mode bucketing for the Today's Insights panel. Bank-card processors keep the
// legacy 'Card' string check plus the named custom bank methods (migration-052 relaxed
// payment_mode to a free string, so orgs can add more bank names later — this list covers
// what's configured today). Digital is external non-card electronic payment. SessionPackage
// (migration-141) and wallet modes (WALLET_MODES, defined near classifyPaymentMode above) are
// both skipped entirely before bucketing — their value was already recognized as revenue
// when the package/membership/voucher was originally purchased, so per the
// cash-based-reconciliation policy neither is counted as money collected today in any
// bucket, including totalSales. See getDailySummary/getDailyOperationalReport for the same
// 'today' semantics (bookings.date, not payment created_at) and the same exclusion policy.
export async function getTodayInsights(branchId, from, to) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const rangeStart = from || new Date().toISOString().split('T')[0];
    const rangeEnd = to || rangeStart;

    // 1. Bookings for the branch in range, settled or partially settled
    let bookingsQuery = supabase
      .from('bookings')
      .select('id, payment_status')
      .gte('date', rangeStart)
      .lte('date', rangeEnd);
    bookingsQuery = withBranch(bookingsQuery, branchId);
    const { data: bookings, error: bookingsError } = await bookingsQuery;
    if (bookingsError) throw bookingsError;

    const settledBookingIds = (bookings || [])
      .filter(b => ['paid', 'partial'].includes(b.payment_status))
      .map(b => b.id);

    // 2. Total today's payments per actual payment_mode — kept flat (not bucketed
    // into any fixed Cash/Card/Digital classification) so the Dashboard can group
    // rows by the org's own configured payment-method tree (Setup > Payment
    // Methods) instead of a hardcoded guess at what counts as "digital".
    let totalSales = 0;
    let membershipRedeemed = { count: 0, value: 0 };
    const modeTotals = {}; // { 'Cash': 17600, 'Nabil Card': 16200, 'MobileBanking': 31860, ... }

    if (settledBookingIds.length > 0) {
      const { data: payments, error: paymentsError } = await supabase
        .from('payments')
        .select('amount, payment_mode')
        .in('booking_id', settledBookingIds);
      if (paymentsError) throw paymentsError;

      for (const p of (payments || [])) {
        // SessionPackage rows (migration-141) and wallet-mode rows (Membership/Referral/
        // Voucher balances) are never counted as money collected today — that value was
        // already recognized as revenue when the package/membership/voucher was originally
        // purchased or earned (same policy as getDailySummary/getDailyOperationalReport).
        // Skip entirely, don't fold into totalSales or any bucket — the "Redeemed" figures
        // shown elsewhere on the dashboard (membershipRedeemed etc.) are where this belongs.
        if (p.payment_mode === 'SessionPackage' || WALLET_MODES.has(p.payment_mode)) continue;
        const amount = Number(p.amount);
        totalSales += amount;
        modeTotals[p.payment_mode] = (modeTotals[p.payment_mode] || 0) + amount;
      }
    }

    // 2b. Voucher sales collected in range — same cash-in-drawer money as
    // booking payments, so it folds into totalSales/cash/card/digital here
    // too. Previously only tracked via voucherDistributed's count/value below,
    // which never fed into the payment mix — a voucher sale was invisible in
    // Total Sales and the Cash/Card/Digital bars on this Dashboard panel, even
    // though getDailySummary/getDailyOperationalReport already fold the exact
    // same voucher_payments rows into their own totals. Mirrors that fold-in.
    let vouchersInRangeQuery = supabase
      .from('vouchers')
      .select('id')
      .gte('issued_date', rangeStart)
      .lte('issued_date', rangeEnd);
    vouchersInRangeQuery = withBranch(vouchersInRangeQuery, branchId, 'branch_id');
    const { data: vouchersInRange, error: vouchersInRangeError } = await vouchersInRangeQuery;
    if (vouchersInRangeError) throw vouchersInRangeError;

    const voucherIdsInRange = (vouchersInRange || []).map(v => v.id);
    if (voucherIdsInRange.length > 0) {
      const { data: voucherPayments, error: voucherPaymentsError } = await supabase
        .from('voucher_payments')
        .select('amount, payment_mode')
        .in('voucher_id', voucherIdsInRange);
      if (voucherPaymentsError) throw voucherPaymentsError;

      for (const p of (voucherPayments || [])) {
        if (WALLET_MODES.has(p.payment_mode)) continue;
        const amount = Number(p.amount);
        totalSales += amount;
        modeTotals[p.payment_mode] = (modeTotals[p.payment_mode] || 0) + amount;
      }
    }

    // 3. Gift vouchers claimed in range (redemption ledger)
    let claimsQuery = supabase
      .from('voucher_claims')
      .select('amount_claimed')
      .gte('redeemed_date', rangeStart)
      .lte('redeemed_date', rangeEnd);
    claimsQuery = withBranch(claimsQuery, branchId, 'branch_claimed_id');
    const { data: claims, error: claimsError } = await claimsQuery;
    if (claimsError) throw claimsError;
    const voucherClaimed = {
      count: (claims || []).length,
      value: (claims || []).reduce((sum, c) => sum + Number(c.amount_claimed), 0),
    };

    // 4. Gift vouchers distributed (issued) in range
    let issuedQuery = supabase
      .from('vouchers')
      .select('total_amount_issued')
      .gte('issued_date', rangeStart)
      .lte('issued_date', rangeEnd);
    issuedQuery = withBranch(issuedQuery, branchId, 'branch_id');
    const { data: issued, error: issuedError } = await issuedQuery;
    if (issuedError) throw issuedError;
    const voucherDistributed = {
      count: (issued || []).length,
      value: (issued || []).reduce((sum, v) => sum + Number(v.total_amount_issued), 0),
    };

    // 5. Memberships sold (deposits) in range, branch-scoped (migration-156).
    // rangeEnd is a Nepal calendar date; the exclusive upper bound is the next
    // day's Nepal midnight (+05:45).
    const nextDayBoundary = new Date(`${rangeEnd}T00:00:00+05:45`);
    nextDayBoundary.setUTCDate(nextDayBoundary.getUTCDate() + 1);
    let depositsQuery = supabase
      .from('membership_transactions')
      .select('amount, created_at')
      .eq('kind', 'deposit')
      .gte('created_at', `${rangeStart}T00:00:00+05:45`)
      .lt('created_at', nextDayBoundary.toISOString());
    depositsQuery = withBranch(depositsQuery, branchId);
    const { data: deposits, error: depositsError } = await depositsQuery;
    if (depositsError) throw depositsError;
    const membershipSold = {
      count: (deposits || []).length,
      value: (deposits || []).reduce((sum, d) => sum + Number(d.amount), 0),
    };

    // 5b. Memberships redeemed (deductions) in range, branch-scoped — direct
    // ledger filter, consistent with Sold (migration-156).
    let deductionsQuery = supabase
      .from('membership_transactions')
      .select('amount, created_at')
      .eq('kind', 'deduction')
      .gte('created_at', `${rangeStart}T00:00:00+05:45`)
      .lt('created_at', nextDayBoundary.toISOString());
    deductionsQuery = withBranch(deductionsQuery, branchId);
    const { data: deductions, error: deductionsError } = await deductionsQuery;
    if (deductionsError) throw deductionsError;
    membershipRedeemed = {
      count: (deductions || []).length,
      value: (deductions || []).reduce((sum, d) => sum + Math.abs(Number(d.amount)), 0),
    };

    // 6. Packages sold (issued) in range, branch-scoped.
    let packagesIssuedQuery = supabase
      .from('packages')
      .select('paid_amount')
      .gte('issued_date', rangeStart)
      .lte('issued_date', rangeEnd);
    packagesIssuedQuery = withBranch(packagesIssuedQuery, branchId);
    const { data: packagesIssued, error: packagesIssuedError } = await packagesIssuedQuery;
    if (packagesIssuedError) throw packagesIssuedError;
    const packageSold = {
      count: (packagesIssued || []).length,
      value: (packagesIssued || []).reduce((sum, p) => sum + Number(p.paid_amount), 0),
    };

    // 7. Packages redeemed (sessions used) in range, branch-scoped. No per-redemption
    // currency amount — sessions are counted, not priced individually.
    let packageRedemptionsQuery = supabase
      .from('package_redemptions')
      .select('id')
      .gte('redeemed_date', rangeStart)
      .lte('redeemed_date', rangeEnd);
    packageRedemptionsQuery = withBranch(packageRedemptionsQuery, branchId);
    const { data: packagesRedeemed, error: packagesRedeemedError } = await packageRedemptionsQuery;
    if (packagesRedeemedError) throw packagesRedeemedError;
    const packageRedeemed = { count: (packagesRedeemed || []).length };

    // 8. Staff utilization (reuse existing intelligence function)
    const { data: utilization, error: utilizationError } = await getUtilizationIntelligence({ branchId, from: rangeStart, to: rangeEnd });
    if (utilizationError) throw utilizationError;

    return {
      data: {
        totalSales,
        paymentModeTotals: modeTotals,
        membershipRedeemed,
        membershipSold,
        voucherClaimed,
        voucherDistributed,
        packageSold,
        packageRedeemed,
        staffUtilization: {
          avgPercent: utilization?.summary?.avgDentistUtilization ?? 0,
          dentists: utilization?.dentistUtilization ?? [],
        },
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getTodayInsights error:', error.message);
    return { data: null, error };
  }
}

export async function closeDay(branchId, date) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);

    // 1. Validate user role — only manager or admin
    const { data: { user } } = await supabase.auth.getUser();
    if (!user) {
      return { data: null, error: { code: 'UNAUTHENTICATED', message: 'You must be logged in.' } };
    }

    const { data: userProfile, error: profileError } = await supabase
      .from('users')
      .select('role')
      .eq('id', user.id)
      .single();

    if (profileError) throw profileError;

    if (!['manager', 'admin'].includes(userProfile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers or admins can close the day.' } };
    }

    // 2. Check if already closed
    const { data: existingReport } = await supabase
      .from('daily_reports')
      .select('id')
      .eq('branch_id', resolvedBranchId)
      .eq('report_date', date)
      .maybeSingle();

    if (existingReport) {
      return { data: null, error: { code: 'ALREADY_CLOSED', message: 'Day has already been closed.' } };
    }

    // 3. Get the summary
    const { data: summary, error: summaryError } = await getDailySummary(resolvedBranchId, date);
    if (summaryError) throw summaryError;

    // 4. Insert daily report
    const { data: report, error: insertError } = await supabase
      .from('daily_reports')
      .insert({
        branch_id: resolvedBranchId,
        report_date: date,
        total_bookings: summary.totalBookings,
        completed_bookings: summary.completedBookings,
        cancelled_bookings: summary.cancelledBookings,
        gross_revenue: summary.grossRevenue,
        total_discounts: summary.totalDiscounts,
        net_revenue: summary.netRevenue,
        cash_total: summary.paymentBreakdown.cash,
        card_total: summary.paymentBreakdown.card,
        fonepay_total: summary.paymentBreakdown.fonepay,
        unpaid_count: summary.unpaidCount,
        closed_by: user.id,
      })
      .select('id')
      .single();

    if (insertError) {
      // Unique constraint: race condition double-close
      if (insertError.code === '23505') {
        return { data: null, error: { code: 'ALREADY_CLOSED', message: 'Day has already been closed.' } };
      }
      throw insertError;
    }

    // 5. Lock all non-locked bookings for that branch + date
    const { error: lockError } = await supabase
      .from('bookings')
      .update({ is_locked: true })
      .eq('branch_id', resolvedBranchId)
      .eq('date', date)
      .eq('is_locked', false);

    if (lockError) {
      console.error('[API] closeDay lock error:', lockError.message);
      // Report was inserted — lock failure is non-fatal but logged
    }

    return {
      data: { success: true, reportId: report.id, warning: lockError ? 'Bookings could not be locked. They may still be editable.' : null },
      error: null,
    };
  } catch (error) {
    console.error('[API] closeDay error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 7: Operational Reporting & Excel-Parity Export
// ============================================================

export async function getDailyOperationalReport(branchId, date) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    if (!date) {
      return { data: null, error: { code: 'INVALID_DATE', message: 'Date is required.' } };
    }

    const overall = isOverallBranch(branchId);

    // Step 1 — Check if day is closed (stored snapshot) — Overall always live-computes
    let closedReport = null;
    if (!overall) {
      const { data, error: closedError } = await supabase
        .from('daily_reports')
        .select('*')
        .eq('branch_id', resolveBranchId(branchId))
        .eq('report_date', date)
        .maybeSingle();

      if (closedError) throw closedError;
      closedReport = data;
    }

    const isClosed = !!closedReport;

    // Step 2 — Fetch all bookings for branch + date
    // Phase 9A: Use snapshot fields for display instead of JOINed live data
    let bookingsQuery = supabase
      .from('bookings')
      .select(`
        id, booking_number, customer_name, status, payment_status,
        base_amount, discount_amount, final_amount, discount_status,
        discount_approved_by, dentist_id,
        treatment_name_snapshot, treatment_duration_snapshot, treatment_price_snapshot,
        dentist_name_snapshot, chair_name_snapshot
      `)
      .eq('date', date)
      .order('start_time');
    bookingsQuery = withBranch(bookingsQuery, branchId);
    const { data: bookings, error: bookingsError } = await bookingsQuery;

    if (bookingsError) throw bookingsError;

    const all = bookings || [];

    // Fetch payments for all bookings in one query. A booking may have multiple
    // tenders (split payment), so aggregate per booking AND keep the raw rows.
    const bookingIds = all.map(b => b.id);
    let paymentRows = [];
    let paymentsMap = {}; // booking_id -> { amount: total collected, modes: [] }

    if (bookingIds.length > 0) {
      const { data: payments, error: paymentsError } = await supabase
        .from('payments')
        .select('booking_id, amount, payment_mode')
        .in('booking_id', bookingIds);

      if (paymentsError) throw paymentsError;

      paymentRows = payments || [];
      for (const p of paymentRows) {
        const e = paymentsMap[p.booking_id] || { amount: 0, modes: [] };
        e.amount += Number(p.amount);
        if (p.payment_mode) e.modes.push(p.payment_mode);
        paymentsMap[p.booking_id] = e;
      }
    }

    // Voucher sales for this branch + date — same query shape as getDailySummary's
    // voucher block. Computed unconditionally (closed or not) so the live branch's
    // totals/paymentBreakdown can fold it in the same way the closed snapshot already
    // does (closeDay persists getDailySummary()'s voucher-inclusive totals) — without
    // this, the live branch would show lower cash/card/fonepay totals than the same
    // report shows once the day is closed, purely from a voucher sale.
    let voucherSalesTotal = 0;
    const voucherPaymentBreakdown = { cash: 0, card: 0, fonepay: 0 };
    let vouchersQuery = supabase
      .from('vouchers')
      .select('id')
      .eq('issued_date', date);
    vouchersQuery = withBranch(vouchersQuery, branchId);
    const { data: vouchersToday, error: vouchersError } = await vouchersQuery;
    if (vouchersError) throw vouchersError;

    const voucherIds = (vouchersToday || []).map(v => v.id);
    if (voucherIds.length > 0) {
      const { data: voucherPayments, error: voucherPaymentsError } = await supabase
        .from('voucher_payments')
        .select('amount, payment_mode')
        .in('voucher_id', voucherIds);
      if (voucherPaymentsError) throw voucherPaymentsError;

      for (const p of (voucherPayments || [])) {
        // Membership-tendered voucher sales are a wallet deduction, not new
        // cash collected today — same policy as the booking paymentRows loop below.
        if (WALLET_MODES.has(p.payment_mode)) continue;
        const amount = Number(p.amount);
        voucherSalesTotal += amount;
        voucherPaymentBreakdown[classifyPaymentMode(p.payment_mode)] += amount;
      }
    }

    // Build bookings list — Phase 9A: use snapshot fields for display
    const bookingsList = all.map(b => {
      const payment = paymentsMap[b.id];
      const collected = payment ? payment.amount : 0;
      const uniqueModes = payment ? [...new Set(payment.modes)] : [];
      return {
        bookingId: b.id,
        bookingNumber: b.booking_number,
        customerName: b.customer_name,
        treatmentName: b.treatment_name_snapshot || '—',
        dentistName: b.dentist_name_snapshot || 'Unassigned',
        chairName: b.chair_name_snapshot || '—',
        baseAmount: Number(b.base_amount),
        discountAmount: Number(b.discount_amount),
        finalAmount: Number(b.final_amount),
        amountPaid: collected,
        amountDue: Math.max(Number(b.final_amount) - collected, 0),
        paymentMode: uniqueModes.length > 1 ? 'Split' : (uniqueModes[0] || null),
        paymentStatus: b.payment_status,
        status: b.status,
      };
    });

    // Step 3 — Compute totals
    // If closed, use stored snapshot for financial totals
    // If open, compute live from payments
    let totals;

    if (isClosed) {
      totals = {
        totalBookings: closedReport.total_bookings,
        completedBookings: closedReport.completed_bookings,
        cancelledBookings: closedReport.cancelled_bookings,
        noShowBookings: all.filter(b => b.status === 'No Show').length,
        grossRevenue: Number(closedReport.gross_revenue),
        totalDiscount: Number(closedReport.total_discounts),
        netRevenue: Number(closedReport.net_revenue),
      };
    } else {
      // Live compute — revenue from payments only
      const paidBookings = all.filter(b => b.payment_status === 'paid');
      const { membershipSoldTotal, packageSoldTotal } = await getWalletProductSalesForDate(branchId, date);

      totals = {
        totalBookings: all.length,
        completedBookings: all.filter(b => b.status === 'Completed').length,
        cancelledBookings: all.filter(b => b.status === 'Cancelled').length,
        noShowBookings: all.filter(b => b.status === 'No Show').length,
        grossRevenue: paidBookings.reduce((sum, b) => sum + Number(b.base_amount), 0),
        totalDiscount: paidBookings.reduce((sum, b) => sum + Number(b.discount_amount), 0),
        // REVENUE LAW: netRevenue = SUM(payments.amount) — includes partial collections.
        // Excludes SessionPackage rows (migration-141) and wallet-mode rows (WALLET_MODES:
        // Membership/Referral/Voucher balances) — same policy as getDailySummary: that value
        // was already recognized as revenue when the package/membership/voucher was
        // originally purchased or earned, so it isn't cash collected today. Without this
        // exclusion, getDailyOperationalReport would disagree with getDailySummary (whose
        // netRevenue is what closeDay persists) on any day with such a redemption.
        // Folds in voucherSalesTotal + membershipSoldTotal + packageSoldTotal so the live
        // branch matches what the closed snapshot already includes (closeDay persists
        // getDailySummary()'s sold-inclusive netRevenue).
        netRevenue: paymentRows
          .filter(p => p.payment_mode !== 'SessionPackage' && !WALLET_MODES.has(p.payment_mode))
          .reduce((sum, p) => sum + Number(p.amount), 0) + voucherSalesTotal + membershipSoldTotal + packageSoldTotal,
      };
    }

    // Step 4 — Payment breakdown
    let paymentBreakdown;

    if (isClosed) {
      paymentBreakdown = {
        cash: Number(closedReport.cash_total),
        card: Number(closedReport.card_total),
        fonepay: Number(closedReport.fonepay_total),
      };
    } else {
      paymentBreakdown = { cash: 0, card: 0, fonepay: 0 };
      for (const p of paymentRows) {
        // SessionPackage and wallet-mode rows are never money collected today — see
        // netRevenue above.
        if (p.payment_mode === 'SessionPackage' || WALLET_MODES.has(p.payment_mode)) continue;
        const amount = Number(p.amount);
        paymentBreakdown[classifyPaymentMode(p.payment_mode)] += amount;
      }
      paymentBreakdown.cash += voucherPaymentBreakdown.cash;
      paymentBreakdown.card += voucherPaymentBreakdown.card;
      paymentBreakdown.fonepay += voucherPaymentBreakdown.fonepay;
    }

    // Step 5 — Staff discount summary
    // Group by discount_approved_by for paid bookings with discount > 0
    const discountBookings = all.filter(
      b => b.payment_status === 'paid' && Number(b.discount_amount) > 0 && b.discount_approved_by
    );

    const discountByStaff = {};
    for (const b of discountBookings) {
      const key = b.discount_approved_by;
      if (!discountByStaff[key]) {
        discountByStaff[key] = { staffId: key, discountCount: 0, totalDiscountAmount: 0 };
      }
      discountByStaff[key].discountCount += 1;
      discountByStaff[key].totalDiscountAmount += Number(b.discount_amount);
    }

    // Fetch staff names for discount approvers
    const approverIds = Object.keys(discountByStaff);
    let staffNameMap = {};
    if (approverIds.length > 0) {
      const { data: staffUsers } = await supabase
        .from('users')
        .select('id, full_name')
        .in('id', approverIds);

      for (const u of (staffUsers || [])) {
        staffNameMap[u.id] = u.full_name;
      }
    }

    const staffDiscountSummary = Object.values(discountByStaff).map(d => ({
      staffName: staffNameMap[d.staffId] || 'Unknown',
      discountCount: d.discountCount,
      totalDiscountAmount: d.totalDiscountAmount,
    }));

    // Step 6 — Dentist revenue summary
    // Group by dentist_id for paid + completed bookings
    const dentistBookings = all.filter(
      b => b.payment_status === 'paid' && b.status === 'Completed' && b.dentist_id
    );

    const revenueByDentist = {};
    for (const b of dentistBookings) {
      const key = b.dentist_id;
      const payment = paymentsMap[b.id];
      if (!revenueByDentist[key]) {
        revenueByDentist[key] = {
          dentistName: b.dentist_name_snapshot || 'Unknown',
          completedBookings: 0,
          totalRevenue: 0,
        };
      }
      revenueByDentist[key].completedBookings += 1;
      revenueByDentist[key].totalRevenue += payment ? Number(payment.amount) : 0;
    }

    const dentistRevenueSummary = Object.values(revenueByDentist);

    // Step 7 — Unpaid / partially-paid bookings (outstanding balance)
    const unpaidBookings = all
      .filter(b => ['unpaid', 'partial'].includes(b.payment_status) && ['Confirmed', 'Completed'].includes(b.status))
      .map(b => {
        const collected = paymentsMap[b.id]?.amount || 0;
        return {
          bookingNumber: b.booking_number,
          customerName: b.customer_name,
          treatmentName: b.treatment_name_snapshot || '—',
          finalAmount: Number(b.final_amount),
          amountDue: Math.max(Number(b.final_amount) - collected, 0),
          status: b.status,
        };
      });

    return {
      data: {
        bookings: bookingsList,
        totals,
        paymentBreakdown,
        voucherSalesTotal,
        staffDiscountSummary,
        dentistRevenueSummary,
        unpaidBookings,
        isClosed,
        closedAt: closedReport?.closed_at || null,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getDailyOperationalReport error:', error.message);
    return { data: null, error: { code: 'REPORT_GENERATION_FAILED', message: error.message } };
  }
}

export function exportDailyReportCSV(reportData) {
  if (!reportData) return '';

  const rows = [];
  const { bookings, totals, paymentBreakdown, staffDiscountSummary, dentistRevenueSummary, unpaidBookings } = reportData;

  // Section 1: Booking Details
  rows.push('DAILY OPERATIONAL REPORT');
  rows.push('');
  rows.push([
    'Booking #', 'Customer Name', 'Treatment', 'Dentist', 'Chair',
    'Base Amount', 'Discount', 'Final Amount', 'Payment Mode', 'Payment Status', 'Status'
  ].join(','));

  for (const b of bookings) {
    rows.push([
      b.bookingNumber,
      `"${(b.customerName || '').replace(/"/g, '""')}"`,
      `"${(b.treatmentName || '').replace(/"/g, '""')}"`,
      `"${(b.dentistName || '').replace(/"/g, '""')}"`,
      `"${(b.chairName || '').replace(/"/g, '""')}"`,
      b.baseAmount.toFixed(2),
      b.discountAmount.toFixed(2),
      b.finalAmount.toFixed(2),
      b.paymentMode || '',
      b.paymentStatus,
      b.status,
    ].join(','));
  }

  // Section 2: Totals
  rows.push('');
  rows.push('SUMMARY');
  rows.push(`Total Bookings,${totals.totalBookings}`);
  rows.push(`Completed,${totals.completedBookings}`);
  rows.push(`Cancelled,${totals.cancelledBookings}`);
  rows.push(`No Show,${totals.noShowBookings}`);
  rows.push(`Gross Revenue,${totals.grossRevenue.toFixed(2)}`);
  rows.push(`Total Discount,${totals.totalDiscount.toFixed(2)}`);
  rows.push(`Net Revenue,${totals.netRevenue.toFixed(2)}`);

  // Section 3: Payment Breakdown
  rows.push('');
  rows.push('PAYMENT BREAKDOWN');
  rows.push(`Cash,${paymentBreakdown.cash.toFixed(2)}`);
  rows.push(`Card,${paymentBreakdown.card.toFixed(2)}`);
  rows.push(`Mobile/Other,${paymentBreakdown.fonepay.toFixed(2)}`);

  // Section 4: Staff Discount Summary
  if (staffDiscountSummary.length > 0) {
    rows.push('');
    rows.push('STAFF DISCOUNT SUMMARY');
    rows.push('Staff Name,Discount Count,Total Discount Amount');
    for (const s of staffDiscountSummary) {
      rows.push(`"${s.staffName}",${s.discountCount},${s.totalDiscountAmount.toFixed(2)}`);
    }
  }

  // Section 5: Dentist Revenue Summary
  if (dentistRevenueSummary.length > 0) {
    rows.push('');
    rows.push('DENTIST REVENUE SUMMARY');
    rows.push('Dentist Name,Completed Bookings,Total Revenue');
    for (const t of dentistRevenueSummary) {
      rows.push(`"${t.dentistName}",${t.completedBookings},${t.totalRevenue.toFixed(2)}`);
    }
  }

  // Section 6: Unpaid Bookings
  if (unpaidBookings.length > 0) {
    rows.push('');
    rows.push('UNPAID BOOKINGS');
    rows.push('Booking #,Customer Name,Treatment,Final Amount,Status');
    for (const u of unpaidBookings) {
      rows.push(`${u.bookingNumber},"${(u.customerName || '').replace(/"/g, '""')}","${(u.treatmentName || '').replace(/"/g, '""')}",${u.finalAmount.toFixed(2)},${u.status}`);
    }
  }

  return rows.join('\n');
}

// ============================================================
// Phase 10D-1: Revenue Intelligence
// ============================================================

function getISOWeekMonday(date) {
  const d = new Date(date);
  const day = d.getDay(); // 0=Sun ... 6=Sat
  const diff = d.getDate() - day + (day === 0 ? -6 : 1); // Monday
  return new Date(d.setDate(diff)).toISOString().split('T')[0];
}

function getMonthStart(date) {
  const d = new Date(date);
  return new Date(d.getFullYear(), d.getMonth(), 1).toISOString().split('T')[0];
}

async function computeRevenueForRange(branchId, startDate, endDate) {
  const overall = isOverallBranch(branchId);

  // 1. Fetch closed-day snapshots in range — Overall computes purely live (no snapshots)
  let reports = [];
  if (!overall) {
    const { data, error: reportsError } = await supabase
      .from('daily_reports')
      .select('report_date, gross_revenue, total_discounts, net_revenue')
      .eq('branch_id', resolveBranchId(branchId))
      .gte('report_date', startDate)
      .lte('report_date', endDate);

    if (reportsError) throw reportsError;
    reports = data || [];
  }

  const closedDates = new Set((reports || []).map(r => r.report_date));

  let closedGross = 0, closedDiscount = 0, closedNet = 0;
  for (const r of (reports || [])) {
    closedGross += Number(r.gross_revenue);
    closedDiscount += Number(r.total_discounts);
    closedNet += Number(r.net_revenue);
  }

  // 2. Count of paid bookings in range (display only — revenue math for open
  // dates is payment-mode-aware and computed per date below, not from this).
  let bookingsQuery = supabase
    .from('bookings')
    .select('date')
    .eq('payment_status', 'paid')
    .gte('date', startDate)
    .lte('date', endDate);
  bookingsQuery = withBranch(bookingsQuery, branchId);
  const { data: bookings, error: bookingsError } = await bookingsQuery;

  if (bookingsError) throw bookingsError;

  const paidBookings = (bookings || []).length;

  // 3. Live revenue for open (not-yet-closed) dates in range — delegates to
  // getDailySummary per date, the exact function closeDay() persists into
  // daily_reports, so live and closed totals can never disagree. This also
  // means the redemption-exclusion / sold-on-purchase-day policy (WALLET_MODES,
  // membership/voucher/package sales — see getDailySummary) lives in one place
  // instead of being reimplemented here against raw booking amounts.
  const openDates = [];
  // Bare date-only strings parse as UTC midnight (unlike a 'T00:00:00' suffix,
  // which parses as browser-local time) — staff run this from Nepal (+05:45),
  // so a local-time parse here would silently shift every date back by one day.
  for (let d = new Date(startDate); d <= new Date(endDate); d.setUTCDate(d.getUTCDate() + 1)) {
    const iso = d.toISOString().split('T')[0];
    if (!closedDates.has(iso)) openDates.push(iso);
  }

  let liveGross = 0, liveDiscount = 0, liveNet = 0;
  if (openDates.length > 0) {
    const summaries = await Promise.all(openDates.map(d => getDailySummary(branchId, d)));
    for (const { data: summary, error: summaryError } of summaries) {
      if (summaryError) throw summaryError;
      if (!summary) continue;
      liveGross += summary.grossRevenue;
      liveDiscount += summary.totalDiscounts;
      liveNet += summary.netRevenue;
    }
  }

  return {
    grossRevenue: closedGross + liveGross,
    totalDiscount: closedDiscount + liveDiscount,
    netRevenue: closedNet + liveNet,
    paidBookings,
  };
}

// Exposes computeRevenueForRange for callers that need an arbitrary single
// period's totals (e.g. the dashboard's period filter) rather than the fixed
// Today/Yesterday/WTD/MTD comparison getRevenueIntelligence returns.
export async function getRevenueForPeriod({ branchId, from, to }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    const data = await computeRevenueForRange(branchId, from, to);
    return { data, error: null };
  } catch (error) {
    console.error('[API] getRevenueForPeriod error:', error.message);
    return { data: null, error };
  }
}

export async function getRevenueIntelligence({ branchId, date }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const targetDate = date || new Date().toISOString().split('T')[0];
    const yesterday = new Date(new Date(targetDate).getTime() - 86400000).toISOString().split('T')[0];
    const weekStart = getISOWeekMonday(targetDate);
    const monthStart = getMonthStart(targetDate);

    // Run all four period queries in parallel
    const [todayResult, yesterdayResult, weekResult, monthResult] = await Promise.all([
      computeRevenueForRange(branchId, targetDate, targetDate),
      computeRevenueForRange(branchId, yesterday, yesterday),
      computeRevenueForRange(branchId, weekStart, targetDate),
      computeRevenueForRange(branchId, monthStart, targetDate),
    ]);

    return {
      data: {
        today: todayResult,
        yesterday: yesterdayResult,
        weekToDate: weekResult,
        monthToDate: monthResult,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getRevenueIntelligence error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 10D-2: Utilization & Capacity Intelligence (Read-Only)
// ============================================================

function timeToMinutes(timeStr) {
  if (!timeStr) return 0;
  const parts = timeStr.split(':').map(Number);
  return parts[0] * 60 + parts[1];
}

export async function getUtilizationIntelligence({ branchId, date, from, to }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const overall = isOverallBranch(branchId);
    const targetDate = date || new Date().toISOString().split('T')[0];
    // Range mode (multi-day period filter): aggregate across [from, to] instead
    // of a single day. Attendance is tracked per-day, so a multi-day window
    // skips the absent/leave exclusion below rather than trying to prorate it —
    // available dentists = all active dentists for range mode.
    const isRange = !!(from && to && from !== to);
    const rangeStart = from || targetDate;
    const rangeEnd = to || targetDate;
    const dayCount = isRange
      ? Math.max(1, Math.round((new Date(rangeEnd) - new Date(rangeStart)) / 86400000) + 1)
      : 1;

    // 1. Fetch branch operating hours. Overall: build a per-branch window map across the org.
    let branch = null;
    let operatingMinutes = 0;
    const branchWindow = {};
    if (overall) {
      const { data: branches, error: branchesError } = await supabase
        .from('branches')
        .select('id, open_time, close_time');
      if (branchesError) throw branchesError;
      for (const br of (branches || [])) {
        branchWindow[br.id] = (timeToMinutes(br.close_time) - timeToMinutes(br.open_time)) * dayCount;
      }
    } else {
      const { data: branchRow, error: branchError } = await supabase
        .from('branches')
        .select('open_time, close_time')
        .eq('id', resolveBranchId(branchId))
        .single();

      if (branchError) throw branchError;
      branch = branchRow;
      const openMin = timeToMinutes(branch.open_time);
      const closeMin = timeToMinutes(branch.close_time);
      operatingMinutes = (closeMin - openMin) * dayCount; // e.g. 720 for 9:00–21:00, ×days in range
    }

    // Operating window (minutes) attributable to a given resource's branch.
    const windowFor = (bid) => overall ? (branchWindow[bid] || 0) : operatingMinutes;

    // 2. Fetch active chairs + dentists + attendance (parallel)
    let chairsQuery = supabase
      .from('chairs')
      .select('id, name, branch_id')
      .eq('is_active', true);
    chairsQuery = withBranch(chairsQuery, branchId);
    let dentistsQuery = supabase
      .from('dentists')
      .select('id, name, branch_id')
      .eq('is_active', true);
    dentistsQuery = withBranch(dentistsQuery, branchId);
    // Not branch-scoped: dentist_attendance is keyed by (dentist_id, date)
    // globally, and absentIds below is only matched against the branch-scoped
    // `dentists` list, so filtering here would just risk missing a status
    // marked at a different branch earlier the same day.
    const attendanceQuery = supabase
      .from('dentist_attendance')
      .select('dentist_id, status')
      .eq('date', targetDate)
      .in('status', ['Absent', ...LEAVE_LIKE_ATTENDANCE_STATUSES]);
    const [chairsResult, dentistsResult, attendanceResult] = await Promise.all([
      chairsQuery,
      dentistsQuery,
      isRange ? Promise.resolve({ data: [], error: null }) : attendanceQuery,
    ]);

    if (chairsResult.error) throw chairsResult.error;
    if (dentistsResult.error) throw dentistsResult.error;
    // Attendance errors are non-fatal — just ignore
    const absentIds = new Set();
    if (!isRange && !attendanceResult.error && attendanceResult.data) {
      for (const a of attendanceResult.data) {
        absentIds.add(a.dentist_id);
      }
    }

    const chairs = chairsResult.data || [];
    const dentists = dentistsResult.data || [];
    // Available dentists = active minus absent/leave (single-day only; see isRange above)
    const availableDentists = dentists.filter(t => !absentIds.has(t.id));

    // 3. Fetch qualifying bookings: Confirmed, In-Progress, Completed only
    let bookingsQuery = supabase
      .from('bookings')
      .select('id, chair_id, dentist_id, start_time, end_time, treatment_duration_snapshot, status')
      .in('status', ['Confirmed', 'In-Progress', 'Completed']);
    bookingsQuery = isRange
      ? bookingsQuery.gte('date', rangeStart).lte('date', rangeEnd)
      : bookingsQuery.eq('date', targetDate);
    bookingsQuery = withBranch(bookingsQuery, branchId);
    const { data: bookings, error: bookingsError } = await bookingsQuery;

    if (bookingsError) throw bookingsError;

    const allBookings = bookings || [];

    // 4. Compute per-chair utilization
    const chairMinutesMap = {};
    for (const r of chairs) {
      chairMinutesMap[r.id] = { name: r.name, bookedMinutes: 0 };
    }

    for (const b of allBookings) {
      if (b.chair_id && chairMinutesMap[b.chair_id]) {
        chairMinutesMap[b.chair_id].bookedMinutes += b.treatment_duration_snapshot || 0;
      }
    }

    const chairUtilization = chairs.map(r => {
      const booked = chairMinutesMap[r.id]?.bookedMinutes || 0;
      const total = windowFor(r.branch_id);
      return {
        id: r.id,
        name: r.name,
        bookedMinutes: booked,
        totalMinutes: total,
        percent: total > 0 ? Math.round((booked / total) * 100) : 0,
      };
    });

    // 5. Compute per-dentist utilization (only available dentists)
    const dentistMinutesMap = {};
    for (const t of availableDentists) {
      dentistMinutesMap[t.id] = { name: t.name, bookedMinutes: 0 };
    }

    for (const b of allBookings) {
      if (b.dentist_id && dentistMinutesMap[b.dentist_id]) {
        dentistMinutesMap[b.dentist_id].bookedMinutes += b.treatment_duration_snapshot || 0;
      }
    }

    const dentistUtilization = availableDentists.map(t => {
      const booked = dentistMinutesMap[t.id]?.bookedMinutes || 0;
      const total = windowFor(t.branch_id);
      return {
        id: t.id,
        name: t.name,
        bookedMinutes: booked,
        totalMinutes: total,
        percent: total > 0 ? Math.round((booked / total) * 100) : 0,
      };
    });

    // 6. Hourly booking distribution (by start hour, 0–23)
    const hourlyDistribution = new Array(24).fill(0);
    for (const b of allBookings) {
      const hour = timeToMinutes(b.start_time);
      const hourIndex = Math.floor(hour / 60);
      if (hourIndex >= 0 && hourIndex < 24) {
        hourlyDistribution[hourIndex]++;
      }
    }

    // 7. Summary stats
    const totalBookedMinutes = allBookings.reduce((sum, b) => sum + (b.treatment_duration_snapshot || 0), 0);
    const totalChairCapacity = chairs.reduce((sum, r) => sum + windowFor(r.branch_id), 0);
    const totalDentistCapacity = availableDentists.reduce((sum, t) => sum + windowFor(t.branch_id), 0);

    const avgChairUtilization = totalChairCapacity > 0
      ? Math.round((chairUtilization.reduce((sum, r) => sum + r.bookedMinutes, 0) / totalChairCapacity) * 100)
      : 0;
    const avgDentistUtilization = totalDentistCapacity > 0
      ? Math.round((dentistUtilization.reduce((sum, t) => sum + t.bookedMinutes, 0) / totalDentistCapacity) * 100)
      : 0;

    // Idle = total chair capacity minus booked chair minutes
    const idleMinutes = totalChairCapacity - chairUtilization.reduce((sum, r) => sum + r.bookedMinutes, 0);

    // Peak hour
    const peakHour = hourlyDistribution.indexOf(Math.max(...hourlyDistribution));

    return {
      data: {
        operatingMinutes: overall ? null : operatingMinutes,
        operatingHours: overall
          ? 'Multiple branches'
          : (branch.open_time && branch.close_time
            ? `${branch.open_time.slice(0, 5)}–${branch.close_time.slice(0, 5)}`
            : 'Not set'),
        chairUtilization,
        dentistUtilization,
        hourlyDistribution,
        summary: {
          avgChairUtilization,
          avgDentistUtilization,
          totalBookedMinutes,
          idleMinutes: Math.max(0, idleMinutes),
          peakHour,
          totalBookings: allBookings.length,
          chairCount: chairs.length,
          dentistCount: availableDentists.length,
        },
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getUtilizationIntelligence error:', error.message);
    return { data: null, error };
  }
}

// Anon-safe variant for the public /manage self-service portal — no session exists,
// so this goes through public_search_booking (SECURITY DEFINER, phone/booking-number
// match only) instead of a raw table SELECT gated by anon RLS.
export async function searchBookingPublic(branchId, query) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);
    const searchTerm = (query || '').trim();
    if (!searchTerm) {
      return { data: [], error: null };
    }

    const { data, error } = await supabase.rpc('public_search_booking', {
      p_branch_id: resolvedBranchId,
      p_query: searchTerm,
    });
    if (error) throw error;

    if (!data || data.length === 0) {
      return { data: [], error: null };
    }

    const treatmentIds = [...new Set(data.map(b => b.treatment_id).filter(Boolean))];
    const dentistIds = [...new Set(data.map(b => b.dentist_id).filter(Boolean))];
    const chairIds = [...new Set(data.map(b => b.chair_id).filter(Boolean))];

    const [{ data: treatments }, { data: dentists }, { data: chairs }] = await Promise.all([
      treatmentIds.length
        ? supabase.from('treatments').select('id, name, duration_minutes').in('id', treatmentIds)
        : Promise.resolve({ data: [] }),
      dentistIds.length
        ? supabase.from('dentists').select('id, name, gender').in('id', dentistIds)
        : Promise.resolve({ data: [] }),
      chairIds.length
        ? supabase.from('chairs').select('id, name').in('id', chairIds)
        : Promise.resolve({ data: [] }),
    ]);

    const treatmentMap = new Map((treatments || []).map(s => [s.id, s]));
    const dentistMap = new Map((dentists || []).map(t => [t.id, t]));
    const chairMap = new Map((chairs || []).map(r => [r.id, r]));

    const enriched = data.map(b => ({
      ...b,
      treatment: treatmentMap.get(b.treatment_id) || null,
      dentist: dentistMap.get(b.dentist_id) || null,
      chair: chairMap.get(b.chair_id) || null,
    }));

    return { data: enriched, error: null };
  } catch (error) {
    console.error('[API] searchBookingPublic error:', error.message);
    return { data: null, error };
  }
}

export async function searchBookings(branchId, query) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);
    const searchTerm = (query || '').trim();
    if (!searchTerm) {
      return { data: [], error: null };
    }

    let dbQuery = supabase
      .from('bookings')
      .select(`
        *,
        treatment:treatments(id, name, duration_minutes),
        dentist:dentists(id, name, gender),
        chair:chairs(id, name)
      `)
      .eq('branch_id', resolvedBranchId)
      .order('date', { ascending: false })
      .limit(20);

    // Search across booking_number, customer_name, customer_phone
    // Sanitize to prevent PostgREST filter injection
    const sanitized = searchTerm.replace(/[,.()"\\]/g, '');
    dbQuery = dbQuery.or(
      `booking_number.ilike.%${sanitized}%,customer_name.ilike.%${sanitized}%,customer_phone.ilike.%${sanitized}%`
    );

    const { data, error } = await dbQuery;
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] searchBookings error:', error.message);
    return { data: null, error };
  }
}

// Bounded, server-side customer lookup (org-wide, like the booking form's autocomplete): never downloads the whole customer list, so it
// can't run into PostgREST's 1,000-row cap. Read-only, same table and RLS as the Customers panel.
//   searchBy: 'name' | 'phone' | 'email' | 'name_or_phone' (default; used by the ⌘K palette)
//   withMembership: attach `primaryMembership` (status RPC, MEMBERSHIP_ENABLED only) to the returned rows only — the badge and the
//                   "card depleted / lapsed" hint in the booking form and Enroll Member modal.
export async function searchCustomers(branchId, query, limit = 5, { searchBy = 'name_or_phone', withMembership = false } = {}) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);
    const term = (query || '').trim();
    if (!term) return { data: [], error: null };

    const { data: branch, error: branchErr } = await supabase
      .from('branches')
      .select('org_id')
      .eq('id', resolvedBranchId)
      .single();
    if (branchErr) throw branchErr;

    // Sanitize to prevent PostgREST filter injection (same as searchBookings)
    const sanitized = term.replace(/[,.()"\\]/g, '');
    if (!sanitized) return { data: [], error: null };
    const filters = {
      name: `full_name.ilike.%${sanitized}%`,
      phone: `phone.ilike.%${sanitized}%`,
      email: `email.ilike.%${sanitized}%`,
      name_or_phone: `full_name.ilike.%${sanitized}%,phone.ilike.%${sanitized}%`,
    };
    const { data, error } = await supabase
      .from('customers')
      .select('id, full_name, phone, email, gender')
      .eq('org_id', branch.org_id)
      .eq('is_active', true)
      .or(filters[searchBy] || filters.name_or_phone)
      .order('full_name')
      .limit(limit);
    if (error) throw error;

    let rows = data || [];
    if (withMembership && MEMBERSHIP_ENABLED && rows.length > 0) {
      // Status RPC (migration-087): status/tier only, readable for every role. One call per returned row (≤ limit), not per customer in the org.
      const statuses = await Promise.all(rows.map((c) => fetchMembershipStatus({ customerId: c.id })));
      rows = rows.map((c, i) => {
        const st = (statuses[i].data || []).find((r) => r.customerId === c.id) || (statuses[i].data || [])[0];
        return { ...c, primaryMembership: st ? { id: st.membershipId, status: st.status, tierName: st.tierName, membershipNumber: st.membershipNumber } : null };
      });
    } else if (withMembership) {
      rows = rows.map((c) => ({ ...c, primaryMembership: null }));
    }
    return { data: rows, error: null };
  } catch (error) {
    console.error('[API] searchCustomers error:', error.message);
    return { data: null, error };
  }
}

// One customer by phone, or null. Stored formats vary (that is why samePhone exists), so the server query is deliberately loose — the last
// 10 digits with a wildcard between each digit, so "+977 984-123-4567", "9841234567" and "+9779841234567" rows all come back — and the
// match is then confirmed client-side with the same samePhone() the old whole-list scan used.
export async function findCustomerByPhone(branchId, phone) {
  try {
    const e164 = toE164(phone);
    const digits = e164 ? e164.replace(/\D/g, '').slice(-10) : '';
    if (digits.length < 7) return { data: null, error: null };

    const resolvedBranchId = resolveBranchId(branchId);
    const { data: branch, error: branchErr } = await supabase
      .from('branches')
      .select('org_id')
      .eq('id', resolvedBranchId)
      .single();
    if (branchErr) throw branchErr;

    const { data, error } = await supabase
      .from('customers')
      .select('id, full_name, phone, email, gender')
      .eq('org_id', branch.org_id)
      .eq('is_active', true)
      .ilike('phone', `%${digits.split('').join('%')}%`)
      .order('full_name')
      .limit(25);
    if (error) throw error;
    return { data: (data || []).find((c) => samePhone(c.phone, e164)) || null, error: null };
  } catch (error) {
    console.error('[API] findCustomerByPhone error:', error.message);
    return { data: null, error };
  }
}

export async function getCustomerBookingHistory(customerAccountId) {
  try {
    if (!customerAccountId) {
      return { data: [], error: null };
    }

    const { data, error } = await supabaseCustomer
      .from('bookings')
      .select(`
        *,
        treatment:treatments(id, name, duration_minutes),
        dentist:dentists(id, name, gender),
        chair:chairs(id, name),
        branch:branches(id, name)
      `)
      .eq('customer_account_id', customerAccountId)
      .order('date', { ascending: false });

    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] getCustomerBookingHistory error:', error.message);
    return { data: null, error };
  }
}

export async function fetchBookingById(bookingId) {
  try {
    const { data, error } = await supabase
      .from('bookings')
      .select(`
        *,
        treatment:treatments(id, name, duration_minutes, price_npr),
        dentist:dentists(id, name, gender),
        chair:chairs(id, name),
        payments(amount, payment_mode, created_at),
        booking_dentists(dentist_id, start_time, end_time, dentist:dentists(id, name, gender))
      `)
      .eq('id', bookingId)
      .single();

    if (error) {
      if (error.code === 'PGRST116') {
        return { data: null, error: { code: 'BOOKING_NOT_FOUND', message: 'Booking not found.' } };
      }
      throw error;
    }
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchBookingById error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 8.1: Calendar Read-Only Query
// ============================================================

// ============================================================
// Staff (dentist) transfers (supabase/migration-003/004/005) — see supabase/TRANSFERS_DESIGN.md
// ============================================================

// True when an error means "the transfer tables / RPCs don't exist on this database" (e.g. the
// cloud DB before promotion). Callers fail open: no transfer data, nothing breaks.
export function isTransferFeatureMissing(error) {
  return ['PGRST205', 'PGRST202', '42P01', '42883'].includes(error?.code);
}

// One cheap probe per page load (cached): does this database have the staff-transfer tables?
// Resolves true/false; any non-"missing" error (network, permissions) counts as available so the
// feature is never hidden by a transient failure.
let transferFeatureProbe = null;
export function probeTransferFeature() {
  if (!transferFeatureProbe) {
    transferFeatureProbe = supabase
      .from('staff_transfers')
      .select('id', { head: true, count: 'exact' })
      .limit(0)
      .then(({ error }) => !isTransferFeatureMissing(error))
      .catch(() => true);
  }
  return transferFeatureProbe;
}

const kathmanduInstant = (date, time) => (date && time ? `${date}T${String(time).slice(0, 8)}+05:45` : null);

// Per-day "unavailable" occurrences for transfer windows touching this branch in [startDate, endDate],
// shaped like block occurrences so findBlockOverlap treats them the same (see utils/transferOccurrences.js).
// Fail open: any error (including missing tables) -> { data: [], error }.
export async function fetchTransferOccurrences(branchId, startDate, endDate) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);
    const { data, error } = await supabase
      .from('staff_transfers')
      .select('dentist_id, from_branch_id, to_branch_id, effective_date, start_time, revert_at, reverted, reverted_at, fromBranch:branches!staff_transfers_from_branch_id_fkey(name), toBranch:branches!staff_transfers_to_branch_id_fkey(name)')
      .or(`from_branch_id.eq.${resolvedBranchId},to_branch_id.eq.${resolvedBranchId}`)
      .eq('applied', true).eq('is_permanent', false).eq('is_return_leg', false)
      .not('revert_at', 'is', null)
      .lte('effective_date', endDate);
    if (error) throw error;

    const rows = (data || []).map(t => {
      const out = t.from_branch_id === resolvedBranchId;
      return {
        dentistId: t.dentist_id,
        kind: out ? 'out' : 'in',
        startDate: t.effective_date,
        startTime: t.start_time,
        endAt: t.reverted && t.reverted_at ? t.reverted_at : t.revert_at,
        otherBranch: out ? t.toBranch?.name : t.fromBranch?.name,
      };
    });

    const occurrences = [];
    for (let d = startDate; d <= endDate; d = shiftDateStr(d, 1)) {
      rows.forEach(r => occurrences.push(...transferWindowOccurrencesForDate(r, d)));
    }
    return { data: occurrences, error: null };
  } catch (error) {
    if (!isTransferFeatureMissing(error)) console.warn('[API] fetchTransferOccurrences:', error.message);
    return { data: [], error };
  }
}

// Applies transfer data to a branch's calendar dentists for [startDate, endDate]:
//  - tags dentists currently visiting this branch (transferredIn + window),
//  - tags dentists with a scheduled (not yet applied) transfer out (scheduledTransfer),
//  - adds grey "transferred out" columns for dentists who are away (or were, within the range),
//  - adds a "visiting" column for a visitor who already returned home in the range.
// Fails open: on any error (including missing tables) returns the dentists unchanged.
async function applyCalendarTransfers(branchId, startDate, endDate, dentists) {
  try {
    const cols = 'id, dentist_id, revert_at, effective_date, start_time, from_display_order, reverted, reverted_at';
    const dentistCols = 'dentist:dentists!staff_transfers_dentist_id_fkey(id, name, gender, specialties, position, is_treatment_staff, display_order)';
    // Temporary, applied, non-return-leg windows; still-active ones plus ones that ended within the range.
    const windowFilter = `reverted.eq.false,and(effective_date.gte.${startDate},effective_date.lte.${endDate})`;
    const [outRes, inRes, schedRes] = await Promise.all([
      supabase.from('staff_transfers')
        .select(`${cols}, ${dentistCols}`)
        .eq('from_branch_id', branchId).eq('applied', true).eq('is_permanent', false).eq('is_return_leg', false)
        .not('revert_at', 'is', null).or(windowFilter)
        .order('effective_date').order('start_time'),
      supabase.from('staff_transfers')
        .select(`${cols}, fromBranch:branches!staff_transfers_from_branch_id_fkey(name), ${dentistCols}`)
        .eq('to_branch_id', branchId).eq('applied', true).eq('is_permanent', false).eq('is_return_leg', false)
        .not('revert_at', 'is', null).or(windowFilter)
        .order('effective_date').order('start_time'),
      supabase.from('staff_transfers')
        .select('id, dentist_id, effective_date, start_time, toBranch:branches!staff_transfers_to_branch_id_fkey(name)')
        .eq('from_branch_id', branchId).eq('applied', false)
        .gte('effective_date', startDate).lte('effective_date', endDate)
        .order('effective_date').order('start_time'),
    ]);
    const err = outRes.error || inRes.error || schedRes.error;
    if (err) {
      if (!isTransferFeatureMissing(err)) console.warn('[API] applyCalendarTransfers:', err.message);
      return dentists;
    }

    const activeIds = new Set(dentists.map(d => d.id));
    // A transfer ended early ends at reverted_at, not the originally scheduled revert_at.
    const windowOf = (t) => ({ returnsAt: t.reverted && t.reverted_at ? t.reverted_at : t.revert_at, transferStartAt: kathmanduInstant(t.effective_date, t.start_time) });

    const scheduledByDentist = {};
    (schedRes.data || []).forEach(r => {
      scheduledByDentist[r.dentist_id] ??= { id: r.id, effectiveDate: r.effective_date, startTime: r.start_time, toBranch: r.toBranch?.name || null };
    });

    const outRows = dedupeTransfersByKey(sortTransfersByTime(outRes.data || []), t => t.dentist?.id);
    const inRows = dedupeTransfersByKey(sortTransfersByTime(inRes.data || []), t => t.dentist_id);
    const inById = {};
    inRows.forEach(t => { inById[t.dentist_id] = { fromBranch: t.fromBranch?.name || null, ...windowOf(t) }; });

    const tagged = dentists.map(d => {
      const withIn = inById[d.id] ? { ...d, transferredIn: true, ...inById[d.id] } : d;
      return scheduledByDentist[d.id] ? { ...withIn, scheduledTransfer: scheduledByDentist[d.id] } : withIn;
    });

    // Away dentists: their dentists.branch_id is elsewhere, so they're not in `dentists`.
    const awayColumns = outRows
      .filter(t => t.dentist && !activeIds.has(t.dentist.id))
      .map(t => ({
        ...t.dentist,
        display_order: t.from_display_order ?? t.dentist.display_order,
        transferredOut: true,
        transferId: t.id,
        ...windowOf(t),
      }));
    // A visitor who already returned home within the range: keep a column recording the visit.
    const awayIds = new Set(awayColumns.map(c => c.id));
    const visitedColumns = inRows
      .filter(t => t.dentist && !activeIds.has(t.dentist.id) && !awayIds.has(t.dentist.id))
      .map(t => ({ ...t.dentist, transferredIn: true, fromBranch: t.fromBranch?.name || null, ...windowOf(t) }));

    return [...tagged, ...awayColumns, ...visitedColumns]
      .sort((a, b) => (a.display_order ?? 0) - (b.display_order ?? 0) || a.name.localeCompare(b.name));
  } catch (error) {
    console.warn('[API] applyCalendarTransfers failed open:', error.message);
    return dentists;
  }
}



// ── Date-picker booking counts ───────────────────────────────────────────────────────────────────────────────────────
// One number per day for the calendar's date picker. Read-only, `bookings.date` is the clinic-local date (no UTC maths).
// Counts = Pending/Confirmed/In-Progress/Completed; Cancelled + No Show are reported separately; a shared (multi-dentist)
// booking is one row. Paged with .range() so PostgREST's 1,000-row cap can't undercount a busy branch.
const DAY_COUNT_PAGE = 1000;
const DAY_COUNT_TTL_MS = 60000;
const dayCountCache = new Map(); // `${branch}|${start}|${end}` -> { at, promise }

export function invalidateBookingDayCounts() {
  dayCountCache.clear();
}

export function getBookingDayCounts(branchId, startDate, endDate) {
  const resolvedBranchId = resolveBranchId(branchId);
  const key = `${resolvedBranchId}|${startDate}|${endDate}`;
  const hit = dayCountCache.get(key);
  if (hit && Date.now() - hit.at < DAY_COUNT_TTL_MS) return hit.promise;

  const promise = (async () => {
    try {
      const counts = {};
      for (let from = 0; ; from += DAY_COUNT_PAGE) {
        const { data, error } = await supabase
          .from('bookings')
          .select('date, status')
          .eq('branch_id', resolvedBranchId)
          .gte('date', startDate)
          .lte('date', endDate)
          .order('date', { ascending: true })
          .order('id', { ascending: true })
          .range(from, from + DAY_COUNT_PAGE - 1);
        if (error) throw error;
        for (const row of data || []) {
          const c = (counts[row.date] ||= { total: 0, pending: 0, cancelled: 0 });
          if (row.status === 'Cancelled' || row.status === 'No Show') c.cancelled += 1;
          else {
            c.total += 1;
            if (row.status === 'Pending') c.pending += 1;
          }
        }
        if (!data || data.length < DAY_COUNT_PAGE) break;
      }
      return counts;
    } catch (e) {
      console.warn('[API] getBookingDayCounts failed:', e.message);
      dayCountCache.delete(key); // don't cache a failure
      return null;
    }
  })();
  dayCountCache.set(key, { at: Date.now(), promise });
  return promise;
}

// patient_alerts rows -> { [customer_id]: [{ text, severity, type }] }, blank text dropped.
export function groupPatientAlerts(rows) {
  const out = {};
  for (const r of rows || []) {
    const text = (r.text || '').trim();
    if (text && r.customer_id) (out[r.customer_id] ||= []).push({ text, severity: r.severity || 'note', type: r.type });
  }
  return out;
}

export async function getCalendarBookings(branchId, startDate, endDate) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);

    // 1. Fetch branch hours + timezone
    const { data: branch, error: branchError } = await supabase
      .from('branches')
      .select('open_time, close_time, timezone')
      .eq('id', resolvedBranchId)
      .single();

    if (branchError) throw branchError;

    // 2. Fetch dentists and chairs for this branch.
    const [
      dentistsResult, chairsResult, checkedOutResult,
    ] = await Promise.all([
      supabase
        .from('dentists')
        .select('id, name, gender, specialties, position, is_treatment_staff, display_order')
        .eq('branch_id', resolvedBranchId)
        .eq('is_active', true)
        .order('display_order')
        .order('name'),
      supabase
        .from('chairs')
        .select('id, name, is_active, display_order, amenities, floor')
        .eq('branch_id', resolvedBranchId)
        .eq('is_active', true)
        .order('display_order')
        .order('name'),
      // Dentists who've already checked out (for real, not just marked absent/leave) on
      // some date in this range — the calendar blocks the rest of that day's column for
      // who's already gone home. Only Present/Half-day rows can have a check_out_time.
      supabase
        .from('dentist_attendance')
        .select('dentist_id, date, check_out_time')
        .eq('branch_id', resolvedBranchId)
        .gte('date', startDate)
        .lte('date', endDate)
        .not('check_out_time', 'is', null),
    ]);

    if (dentistsResult.error) throw dentistsResult.error;
    if (chairsResult.error) throw chairsResult.error;
    if (checkedOutResult.error) throw checkedOutResult.error;

    // Keyed "<dentistId>_<date>" -> raw check_out_time (timestamptz), so the calendar
    // can block each affected day's column independently.
    const checkedOutByDentistAndDate = {};
    (checkedOutResult.data || []).forEach(row => {
      checkedOutByDentistAndDate[`${row.dentist_id}_${row.date}`] = row.check_out_time;
    });

    const mergedDentists = await applyCalendarTransfers(
      resolvedBranchId, startDate, endDate,
      (dentistsResult.data || [])
        .sort((a, b) => (a.display_order ?? 0) - (b.display_order ?? 0) || a.name.localeCompare(b.name))
    );

    // 3. Fetch bookings in date range, excluding Cancelled and No Show
    const { data: bookings, error: bookingsError } = await supabase
      .from('bookings')
      .select(`
        id, booking_number, customer_id, customer_name, customer_phone, status, payment_status,
        date, start_time, end_time, start_datetime, end_datetime, created_at,
        dentist_id, chair_id,
        base_amount, discount_amount, final_amount, special_requests, referred_by,
        treatment:treatments(name, duration_minutes),
        dentist:dentists(id, name),
        chair:chairs(id, name),
        creator:users!created_by(full_name),
        booking_dentists(dentist_id, start_time, end_time, dentist:dentists(id, name)),
        payments(amount)
      `)
      .eq('branch_id', resolvedBranchId)
      .gte('date', startDate)
      .lte('date', endDate)
      .not('status', 'in', '("Cancelled","No Show")')
      .order('start_time');

    if (bookingsError) throw bookingsError;

    // "New" tag: customer has no earlier non-Cancelled booking. Batched for every customer
    // in this range (one read-only query). No customer_id (walk-in/guest) → never New.
    const bookingCustomerIds = [...new Set((bookings || []).map(b => b.customer_id).filter(Boolean))];
    const firstBookingIdByCustomer = {};

    // Hover-card extras — read-only, batched (no N+1) and FAIL-OPEN: any error leaves the field undefined and the
    // calendar still loads. Started now so they run concurrently with the New-patient query below.
    //  * patient notes: customers.notes for every customer in range (one query)
    //  * previous due: the Record Payment modal's "Previous due" figure, for every visible booking (two queries total)
    const patientNotesPromise = failOpenAfter((async () => {
      if (bookingCustomerIds.length === 0) return {};
      try {
        const rows = await inChunks(bookingCustomerIds, (ids) => supabase.from('customers').select('id, notes').in('id', ids));
        const out = {};
        for (const c of rows) { const t = (c.notes || '').trim(); if (t) out[c.id] = t; }
        return out;
      } catch (e) {
        console.warn('[API] getCalendarBookings: patient notes lookup failed:', e.message);
        return undefined;
      }
    })().catch(() => undefined), 4000, undefined);
    // Card alert chip: the patient's live chart alerts (patient_alerts, migration 019). One batched read, fail-open like notes:
    // a missing table, an RLS refusal or a timeout leaves it undefined and the calendar falls back to the notes icon.
    const patientAlertsPromise = failOpenAfter((async () => {
      if (bookingCustomerIds.length === 0) return {};
      try {
        const rows = await inChunks(bookingCustomerIds, (ids) => supabase.from('patient_alerts').select('customer_id, text, severity, type').in('customer_id', ids).is('removed_at', null));
        return groupPatientAlerts(rows);
      } catch (e) {
        console.warn('[API] getCalendarBookings: patient alerts lookup failed:', e.message);
        return undefined;
      }
    })().catch(() => undefined), 4000, undefined);
    // Check in (migration 041): arrived_at is read on its own so a database without 041 still loads the calendar (the column in the main
    // select would fail the whole query). undefined = not available -> cards show no Arrived line.
    const arrivedPromise = failOpenAfter((async () => {
      const ids = (bookings || []).map(b => b.id);
      if (ids.length === 0) return {};
      try {
        const rows = await inChunks(ids, (chunk) => supabase.from('bookings').select('id, arrived_at').in('id', chunk));
        const out = {};
        for (const r of rows) if (r.arrived_at) out[r.id] = r.arrived_at;
        return out;
      } catch (e) {
        console.warn('[API] getCalendarBookings: arrived_at lookup failed:', e.message);
        return undefined;
      }
    })().catch(() => undefined), 4000, undefined);
    // Same definition as getCustomerOutstandingBalance (what the payment modal bundles as "Previous due"): the same phone's
    // other DUE bookings (rendered visits owing money, via bookingMoney; future appointments are never due) in this branch,
    // excluding the booking itself and — as BookingActionModal does — its same-name/same-date unpaid "related treatments".
    const previousDuePromise = failOpenAfter((async () => {
      const phoneOf = (b) => { const p = toE164(b.customer_phone); return p && p.length >= 11 ? p : null; };
      const visiblePhones = new Set((bookings || []).map(phoneOf).filter(Boolean));
      if (visiblePhones.size === 0) return {};
      try {
        // Only DUE counts (rendered visits owing money); future appointments never do. Candidates by status only; payment_status
        // can be stale so it is never a filter. Paid comes from the embedded payments.
        // Server-side filter on the normalised phones that are on screen (chunked: PostgREST puts .in() lists in the URL), so the
        // calendar no longer downloads the branch's whole history; the phoneOf() check below stays as a safety net.
        const phoneList = [...visiblePhones];
        const openAll = [];
        for (let i = 0; i < phoneList.length; i += 40) {
          openAll.push(...await pageAll(() => supabase
            .from('bookings')
            .select('id, customer_name, customer_phone, date, status, final_amount, payment_status, payments(amount), payment_refunds(amount)')
            .eq('branch_id', resolvedBranchId)
            .in('customer_phone', phoneList.slice(i, i + 40))
            .in('status', ['In-Progress', 'Completed'])
            .order('id')));
        }
        // Only rows for a phone that is actually on screen can matter.
        const open = (openAll || []).filter(o => visiblePhones.has(phoneOf(o)));
        const todayISO = localISO(new Date());
        const byPhone = {};
        for (const o of summarizeMoney(open, { today: todayISO }).dueBookings) {
          const ph = phoneOf(o);
          if (!ph) continue;
          // "Related treatments" bundled in the payment panel are same-name / same-date bookings with NOTHING paid on them. That is decided
          // from the payments (bookingMoney), never from payment_status, so it can't disagree with the due amount.
          (byPhone[ph] ||= []).push({ id: o.id, name: o.customer_name, date: o.date, unpaid: o.money.paid === 0, due: o.money.due });
        }
        const out = {};
        for (const b of (bookings || [])) {
          const ph = phoneOf(b);
          if (!ph || !byPhone[ph]) continue;
          const list = byPhone[ph].filter(o => o.id !== b.id && !(o.unpaid && o.name === b.customer_name && o.date === b.date));
          if (list.length === 0) continue;
          out[b.id] = { count: list.length, amount: roundMoney(list.reduce((sum, o) => sum + o.due, 0)) };
        }
        return out;
      } catch (e) {
        console.warn('[API] getCalendarBookings: previous-due lookup failed:', e.message);
        return undefined;
      }
    })().catch(() => undefined), 4000, undefined);
    let historyFailed = false;
    if (bookingCustomerIds.length > 0) {
      let historyRows = [];
      try {
        historyRows = await inChunks(bookingCustomerIds, (ids) => supabase
          .from('bookings')
          .select('id, customer_id, date, start_time')
          .in('customer_id', ids)
          .neq('status', 'Cancelled')
          .order('date', { ascending: true })
          .order('start_time', { ascending: true }));
      } catch (histErr) {
        // Cosmetic tag only — never block the calendar from loading.
        console.warn('[API] getCalendarBookings: New-patient lookup failed:', histErr.message);
        historyFailed = true;
      }
      for (const h of (historyRows || [])) {
        if (!(h.customer_id in firstBookingIdByCustomer)) {
          firstBookingIdByCustomer[h.customer_id] = h.id;
        }
      }
    }
    const [patientNotesByCustomer, previousDueByBooking, alertsByCustomer, arrivedByBooking] = await Promise.all([patientNotesPromise, previousDuePromise, patientAlertsPromise, arrivedPromise]);
    const bookingsWithNewFlag = (bookings || []).map(b => ({
      ...b,
      isNewCustomer: !historyFailed && !!b.customer_id && firstBookingIdByCustomer[b.customer_id] === b.id,
      // undefined (not null/0) when the lookup failed, so the UI shows nothing rather than a false "no alerts / no due".
      patientNotes: patientNotesByCustomer ? (patientNotesByCustomer[b.customer_id] || null) : undefined,
      previousDue: previousDueByBooking ? (previousDueByBooking[b.id] || null) : undefined,
      patientAlerts: alertsByCustomer ? (alertsByCustomer[b.customer_id] || []) : undefined,
      arrived_at: arrivedByBooking ? (arrivedByBooking[b.id] || null) : undefined,
    }));

    // A dentist who's since been deactivated or moved to a different branch can still be
    // referenced by a booking made here earlier. Without a column, CalendarGrid's
    // isDentistVisible() can't place it and it silently falls into "Unassigned" (or, for a
    // shared/multi-dentist booking, silently drops that co-dentist's copy entirely — see
    // CalendarGrid.jsx's isDentistVisible skip in the booking_dentists loop). Scan both
    // storage representations (flat dentist_id AND the booking_dentists junction, same
    // "two representations of the same fact" duality resolveSingleDentist documents) so
    // both single- and multi-dentist bookings, and legacy rows that only ever populated the
    // junction table, all get a column. Add one ONLY for dentists an actual booking here
    // demands, not preemptively.
    const knownDentistIds = new Set(mergedDentists.map(t => t.id));
    const orphanDentistIds = [...new Set(
      (bookings || [])
        .flatMap(b => [
          b.dentist_id,
          ...(b.booking_dentists || []).map(bt => bt.dentist_id),
        ])
        .filter(id => id && !knownDentistIds.has(id))
    )];

    let finalDentists = mergedDentists;
    if (orphanDentistIds.length > 0) {
      const orphanDentistsResult = await supabase
        .from('dentists')
        .select('id, name, gender, specialties, position, is_treatment_staff, display_order')
        .in('id', orphanDentistIds);
      if (orphanDentistsResult.error) throw orphanDentistsResult.error;

      finalDentists = [
        ...mergedDentists,
        ...(orphanDentistsResult.data || []),
      ].sort((a, b) => (a.display_order ?? 0) - (b.display_order ?? 0) || a.name.localeCompare(b.name));
    }

    return {
      data: {
        branchHours: {
          openTime: branch.open_time || '09:00:00',
          closeTime: branch.close_time || '21:00:00',
          timezone: branch.timezone || 'Asia/Kathmandu',
        },
        dentists: finalDentists,
        chairs: chairsResult.data || [],
        bookings: bookingsWithNewFlag,
        checkedOutByDentistAndDate,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getCalendarBookings error:', error.message);
    return { data: null, error };
  }
}

export async function createBooking({
  branchId,
  treatmentId,
  date,
  startTime,
  customerName,
  customerEmail,
  customerPhone,
  customerGender,
  specialRequests,
  dentistId,
  dentistIds,
  chairId,
  bookingGroupId,
  referringCustomerId,
  referringRewardType,
  referringRewardAmount,
  referringRewardCatalogId,
  orgSlug,
  referralSource,
  referralSourceDetail,
  customerAccountId,
}) {
  try {
    customerName = toTitleCase(customerName);
    const resolvedBranchId = resolveBranchId(branchId);

    // 1. Fetch treatment for duration + price
    const { data: treatment, error: treatmentError } = await supabase
      .from('treatments')
      .select('id, name, duration_minutes, price_npr')
      .eq('id', treatmentId)
      .single();

    if (treatmentError) throw treatmentError;

    // 2. Compute end time for overlap check
    const endTime = addMinutesToTime(startTime, treatment.duration_minutes);

    const { data: branchData, error: branchError } = await supabase
      .from('branches')
      .select('org_id')
      .eq('id', resolvedBranchId)
      .single();

    if (branchError) throw branchError;

    const enableChairs = true;

    // Chair handling
    let availableChair = null;

    if (enableChairs) {
      if (chairId === 'none') {
        // Explicitly no chair selected — skip auto-assignment
        availableChair = null;
      } else if (chairId) {
        // Chair explicitly selected — verify it belongs to this branch and is active
        const { data: selectedChair, error: chairLookupError } = await supabase
          .from('chairs')
          .select('id, name, is_active, capacity')
          .eq('id', chairId)
          .eq('branch_id', resolvedBranchId)
          .maybeSingle();
        if (chairLookupError) throw chairLookupError;
        if (!selectedChair) {
          return { data: null, error: { code: 'INVALID_CHAIR', message: 'Selected chair is not available in this branch.' } };
        }
        if (!selectedChair.is_active) {
          return { data: null, error: { code: 'CHAIR_INACTIVE', message: 'Selected chair is not active.' } };
        }

        // Check chair capacity — count overlapping bookings
        const capacity = getChairCapacity(selectedChair);
        const { data: chairOverlaps } = await supabase
          .from('bookings')
          .select('id')
          .eq('chair_id', chairId)
          .eq('branch_id', resolvedBranchId)
          .eq('date', date)
          .not('status', 'in', '("Cancelled","No Show")')
          .lt('start_time', endTime)
          .gt('end_time', startTime);

        if ((chairOverlaps || []).length >= capacity) {
          return { data: null, error: { code: 'CHAIR_FULL', message: `${selectedChair.name} is fully booked at this time (capacity: ${capacity}).` } };
        }

        availableChair = selectedChair;
      } else {
        // 3. Fetch active chairs for branch (with capacity)
        const { data: chairs, error: chairsError } = await supabase
          .from('chairs')
          .select('id, name, capacity')
          .eq('branch_id', resolvedBranchId)
          .eq('is_active', true)
          .order('name');

        if (chairsError) throw chairsError;
        if (!chairs || chairs.length === 0) {
          return { data: null, error: { code: 'CHAIRS_FULL', message: 'No chairs available at this branch.' } };
        }

        // 4. Count overlapping bookings per chair
        const { data: overlapping, error: overlapError } = await supabase
          .from('bookings')
          .select('chair_id')
          .eq('branch_id', resolvedBranchId)
          .eq('date', date)
          .not('status', 'in', '("Cancelled","No Show")')
          .lt('start_time', endTime)
          .gt('end_time', startTime);

        if (overlapError) throw overlapError;

        // 5. Count bookings per chair and pick first with remaining capacity
        const chairBookingCounts = {};
        (overlapping || []).forEach(b => {
          chairBookingCounts[b.chair_id] = (chairBookingCounts[b.chair_id] || 0) + 1;
        });
        availableChair = chairs.find(r => {
          const capacity = getChairCapacity(r);
          const used = chairBookingCounts[r.id] || 0;
          return used < capacity;
        });

        if (!availableChair) {
          return { data: null, error: { code: 'CHAIRS_FULL', message: 'Selected time slot is fully booked.' } };
        }
      }
    }
    // End of chair handling - industries without chairs skip the above block

    // 6. Look up or create customer record for CRM linking.
    // Identity is org-wide (org_id + normalized phone), so a returning customer first
    // seen at another branch links to their single profile instead of duplicating.
    let customerId = null;
    let isNewCustomer = false;
    const orgId = branchData?.org_id || null;
    try {
      // Canonical E.164 ("+<countrycode><national>") so the same number always
      // resolves to the same customer regardless of how it was typed, and two
      // different countries' numbers never collide. See src/utils/phone.js.
      const phone = toE164(customerPhone);
      const email = customerEmail?.trim().toLowerCase() || null;

      // Anon has no raw SELECT/INSERT/UPDATE visibility on customers (no SELECT
      // policy, by design — customer PII must not be publicly readable). Both
      // RPCs are SECURITY DEFINER and return only the fields needed here.
      let existingCustomer = null;
      if (orgId && (phone || email)) {
        const { data } = await supabase
          .rpc('find_customer_for_booking', { p_org_id: orgId, p_phone: phone, p_email: email, p_full_name: customerName })
          .maybeSingle();
        existingCustomer = data;
      }
      isNewCustomer = !existingCustomer;

      if (orgId) {
        const { data: upsertedId, error: upsertErr } = await supabase
          .rpc('upsert_customer_for_booking', {
            p_org_id: orgId,
            p_branch_id: resolvedBranchId,
            p_full_name: customerName,
            p_phone: phone || null,
            p_email: email || null,
            p_gender: customerGender || null,
          });
        if (upsertErr) throw upsertErr;
        customerId = upsertedId;
      }
    } catch (custErr) {
      // Non-blocking: booking still proceeds without customer link
      console.warn('[API] Customer lookup/create failed:', custErr.message);
    }

    // 7a. Resolve dentist IDs (support both single and multi)
    const allDentistIds = dentistIds
      ? (Array.isArray(dentistIds) ? dentistIds.filter(Boolean) : [dentistIds])
      : (dentistId ? [dentistId] : []);
    const primaryDentistId = allDentistIds[0] || null;

    let dentistNameSnapshot = null;
    if (allDentistIds.length > 0) {
      const { data: dentistsData, error: dentistLookupError } = await supabase
        .from('dentists')
        .select('id, name, is_active')
        .in('id', allDentistIds)
        .eq('branch_id', resolvedBranchId);
      if (dentistLookupError) throw dentistLookupError;

      if (!dentistsData || dentistsData.length !== allDentistIds.length) {
        return { data: null, error: { code: 'INVALID_DENTIST', message: 'One or more selected dentists are not available in this branch.' } };
      }
      const inactive = dentistsData.find(t => !t.is_active);
      if (inactive) {
        return { data: null, error: { code: 'DENTIST_INACTIVE', message: `Dentist ${inactive.name} is not active.` } };
      }

      if (date) {
        const { data: attendanceRecords } = await supabase
          .from('dentist_attendance')
          .select('dentist_id, status, check_out_time')
          .in('dentist_id', allDentistIds)
          .eq('date', date);

        const absent = (attendanceRecords || []).find(a =>
          a.status === 'Absent' || LEAVE_LIKE_ATTENDANCE_STATUSES.includes(a.status)
        );
        if (absent) {
          const absentDentist = dentistsData.find(t => t.id === absent.dentist_id);
          return { data: null, error: { code: 'DENTIST_ABSENT', message: `${absentDentist?.name || 'Dentist'} is marked as ${absent.status} on this date.` } };
        }

        const checkedOut = (attendanceRecords || []).find(a =>
          isAfterCheckout(a.check_out_time, date, startTime)
        );
        if (checkedOut) {
          const checkedOutDentist = dentistsData.find(t => t.id === checkedOut.dentist_id);
          return { data: null, error: { code: 'DENTIST_CHECKED_OUT', message: `${checkedOutDentist?.name || 'Dentist'} already checked out for this date.` } };
        }
      }

      const primary = dentistsData.find(t => t.id === primaryDentistId);
      dentistNameSnapshot = primary?.name || null;
    }

    // 7. Insert booking — triggers compute end_time, datetimes, final_amount, booking_number.
    // Capture who created it (null for anonymous customer self-booking).
    //
    // Anon has no SELECT policy on bookings (by design — booking data must not be
    // publicly readable), so `.insert(...).select()` would fail the same way the
    // customers insert did: RETURNING is subject to SELECT-policy visibility even
    // though the INSERT itself is allowed. Generate the id client-side so the
    // insert doesn't need to return anything, then fetch the DB-computed fields
    // (final_amount, booking_number, end_time, ...) back via a narrow SECURITY
    // DEFINER RPC scoped to this exact id.
    const bookingId = crypto.randomUUID();
    const { data: { user: authUser } } = await supabase.auth.getUser();
    const { error: insertError } = await supabase
      .from('bookings')
      .insert({
        id: bookingId,
        branch_id: resolvedBranchId,
        chair_id: availableChair?.id || null,
        treatment_id: treatmentId,
        dentist_id: primaryDentistId,
        customer_id: customerId,
        customer_name: customerName,
        customer_email: customerEmail || null,
        customer_phone: toE164(customerPhone),
        customer_gender: customerGender || null,
        customer_account_id: customerAccountId || null,
        date: date,
        start_time: startTime,
        base_amount: Number(treatment.price_npr),
        discount_amount: 0,
        special_requests: specialRequests || null,
        created_by: authUser?.id || null,
        booking_group_id: bookingGroupId || null,
        referral_source: referralSource || null,
        referral_source_detail: referralSourceDetail || null,
        // Phase 9A: Snapshot fields — preserve original values at booking time
        treatment_name_snapshot: treatment.name,
        treatment_duration_snapshot: treatment.duration_minutes,
        treatment_price_snapshot: Number(treatment.price_npr),
        chair_name_snapshot: availableChair?.name || null,
        dentist_name_snapshot: dentistNameSnapshot,
      });

    if (insertError) {
      if (insertError.code === '23P01') {
        return { data: null, error: { code: 'DENTIST_CONFLICT', message: 'One or more selected dentists are already booked during this time slot.' } };
      }
      if (insertError.code === 'P0003') {
        return { data: null, error: { code: 'CHAIRS_FULL', message: 'Scheduling conflict. Please try a different time or chair.' } };
      }
      if (insertError.code === 'P0005') {
        return { data: null, error: { code: 'BRANCH_ONLINE_CAPACITY', message: 'This time is fully booked — no dentists available. Please choose another time.' } };
      }
      throw insertError;
    }

    const { data: booking, error: fetchBookingErr } = await supabase
      .rpc('public_get_booking_by_id', { p_booking_id: bookingId })
      .single();
    if (fetchBookingErr) throw fetchBookingErr;

    // 7a2. Log customer-to-customer referral, if staff supplied one for a genuinely
    // new customer. Non-blocking — a referral logging failure must not fail the booking.
    // Reward is NOT credited here; it's credited later when this booking is marked
    // Completed (see updateBookingStatus).
    if (isNewCustomer && referringCustomerId && customerId) {
      try {
        if (orgSlug) {
          // Public/customer-facing booking — unauthenticated, so this goes through the
          // anon-safe RPC (wallet reward only, no gift-card/voucher/catalog choice).
          const { error: referralError } = await supabase.rpc('public_record_customer_referral', {
            p_org_slug: orgSlug,
            p_referring_customer_id: referringCustomerId,
            p_referred_customer_id: customerId,
            p_booking_id: booking.id,
          });
          if (referralError) console.warn('[API] public_record_customer_referral failed:', referralError.message);
        } else {
          const { error: referralError } = await supabase.rpc('record_customer_referral', {
            p_referring_customer_id: referringCustomerId,
            p_referred_customer_id: customerId,
            p_booking_id: booking.id,
            p_reward_type: referringRewardType || 'wallet',
            p_reward_amount: referringRewardAmount ?? null,
            p_reward_catalog_id: referringRewardCatalogId || null,
          });
          if (referralError) console.warn('[API] record_customer_referral failed:', referralError.message);
        }
      } catch (referralErr) {
        console.warn('[API] record_customer_referral failed:', referralErr.message);
      }
    }

    // 7b. Insert into junction table for all dentists
    if (allDentistIds.length > 0) {
      const rows = allDentistIds.map(tid => ({
        booking_id: booking.id,
        dentist_id: tid,
        start_time: booking.start_time,
        end_time: booking.end_time,
      }));
      const { error: btError } = await supabase.from('booking_dentists').insert(rows);
      if (btError) console.warn('[API] booking_dentists insert error:', btError.message);
    }

    capture('staff_booking_created', {
      treatment_id: treatmentId,
      branch_id: booking.branch_id,
      final_amount: Number(booking.final_amount),
    });
    return { data: booking, error: null };
  } catch (error) {
    console.error('[API] createBooking error:', error.message);
    return { data: null, error };
  }
}

// Public/customer-facing referral lookup — exact phone match, scoped to the org by
// slug, returns a masked display name (e.g. "Sita K."). Used by the public booking
// flow's "Referred by a friend?" field before calling createBooking().
export async function lookupReferrerByPhone(orgSlug, phone, countryCode = '+977') {
  try {
    const normalizedPhone = toE164(phone, countryCode);
    if (!orgSlug || !normalizedPhone) return { data: null, error: null };

    const { data, error } = await supabase
      .rpc('public_lookup_referrer_by_phone', { p_org_slug: orgSlug, p_phone: normalizedPhone })
      .maybeSingle();

    if (error) throw error;
    return { data: data || null, error: null };
  } catch (error) {
    console.error('[API] lookupReferrerByPhone error:', error.message);
    return { data: null, error };
  }
}

// Public/customer-facing "is this phone already a customer?" check (migration-073) —
// purely informational, boolean only, no id/name returned. Used so the public booking
// form can show a live "looks like you're already a customer" notice while the person
// types their phone, since a referral for an existing customer gets silently skipped
// by createBooking()'s isNewCustomer check further down the flow. Does NOT change that
// eligibility logic — this is a separate, read-only signal.
export async function checkExistingCustomerByPhone(orgSlug, phone, countryCode = '+977') {
  try {
    const normalizedPhone = toE164(phone, countryCode);
    if (!orgSlug || !normalizedPhone || normalizedPhone.length < 11) return { data: false, error: null };

    const { data, error } = await supabase
      .rpc('public_check_customer_exists', { p_org_slug: orgSlug, p_phone: normalizedPhone });

    if (error) throw error;
    return { data: !!data, error: null };
  } catch (error) {
    console.error('[API] checkExistingCustomerByPhone error:', error.message);
    return { data: false, error };
  }
}

// Surfaces the actual matching customer (not just a boolean) so the public flow can offer
// "use your saved details?" — gated server-side to only match when the visitor-provided name
// also matches, to avoid a PII-enumeration surface on this anon-accessible RPC.
export async function findCustomerMatch(orgSlug, name, phone, email, countryCode = '+977') {
  try {
    const normalizedPhone = phone ? toE164(phone, countryCode) : null;
    const trimmedName = (name || '').trim();
    const trimmedEmail = (email || '').trim();
    if (!orgSlug || !trimmedName || (!normalizedPhone && !trimmedEmail)) {
      return { data: null, error: null };
    }

    const { data, error } = await supabase.rpc('public_find_customer_match', {
      p_org_slug: orgSlug,
      p_name: trimmedName,
      p_phone: normalizedPhone,
      p_email: trimmedEmail || null,
    });

    if (error) throw error;
    return { data: data?.[0] || null, error: null };
  } catch (error) {
    console.error('[API] findCustomerMatch error:', error.message);
    return { data: null, error };
  }
}

// Manager/admin explicitly picks Wallet or Voucher for a pending Client referral
// (customer-facing "how were you referred" flow) and credits it immediately.
// Used by BookingActionModal.jsx's referral reward picker.
export async function resolveCustomerReferralReward({ referralId, rewardType, rewardAmount, rewardCatalogId }) {
  try {
    const { data, error } = await supabase.rpc('resolve_customer_referral_reward', {
      p_referral_id: referralId,
      p_reward_type: rewardType,
      p_reward_amount: rewardAmount ?? null,
      p_reward_catalog_id: rewardCatalogId || null,
    });
    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] resolveCustomerReferralReward error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 9B: Master Data Management — Chair CRUD
// ============================================================

export async function fetchChairsForManagement(branchId) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    const effectiveBranchId = profile.role === 'manager' ? profile.branch_id : branchId;
    if (!effectiveBranchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const { data, error } = await supabase
      .from('chairs')
      .select('id, name, branch_id, is_active, amenities, floor, capacity, created_at')
      .eq('branch_id', effectiveBranchId)
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchChairsForManagement error:', error.message);
    return { data: null, error };
  }
}

export async function createChair({ name, branchId, amenities = [], floor = null, capacity = 1 }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    const effectiveBranchId = profile.role === 'manager' ? profile.branch_id : branchId;
    if (!effectiveBranchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    // Check for duplicate name within branch
    const { data: existing } = await supabase
      .from('chairs')
      .select('id')
      .eq('branch_id', effectiveBranchId)
      .ilike('name', name.trim())
      .maybeSingle();

    if (existing) {
      return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A chair with this name already exists in this branch.' } };
    }

    const { data, error } = await supabase
      .from('chairs')
      .insert({ name: name.trim(), branch_id: effectiveBranchId, is_active: true, amenities: amenities || [], floor: floor || null, capacity: capacity || 1 })
      .select('id, name, branch_id, is_active, amenities, floor, capacity, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createChair error:', error.message);
    return { data: null, error };
  }
}

export async function updateChair({ chairId, name, amenities, floor, capacity }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Fetch chair to get branch_id for duplicate check
    const { data: chair, error: fetchError } = await supabase
      .from('chairs')
      .select('id, branch_id')
      .eq('id', chairId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Chair not found.' } };
      }
      throw fetchError;
    }

    // Manager can only update own branch
    if (profile.role === 'manager' && chair.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Cannot manage chairs outside your branch.' } };
    }

    // Check for duplicate name within branch (excluding this chair)
    const { data: existing } = await supabase
      .from('chairs')
      .select('id')
      .eq('branch_id', chair.branch_id)
      .ilike('name', name.trim())
      .neq('id', chairId)
      .maybeSingle();

    if (existing) {
      return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A chair with this name already exists in this branch.' } };
    }

    const updatePayload = { name: name.trim() };
    if (amenities !== undefined) updatePayload.amenities = amenities;
    if (floor !== undefined) updatePayload.floor = floor;
    if (capacity !== undefined) updatePayload.capacity = capacity;

    const { data, error } = await supabase
      .from('chairs')
      .update(updatePayload)
      .eq('id', chairId)
      .select('id, name, branch_id, is_active, amenities, floor, capacity, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateChair error:', error.message);
    return { data: null, error };
  }
}

export async function toggleChairActive({ chairId, isActive }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Fetch chair to verify branch ownership
    const { data: chair, error: fetchError } = await supabase
      .from('chairs')
      .select('id, branch_id')
      .eq('id', chairId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Chair not found.' } };
      }
      throw fetchError;
    }

    if (profile.role === 'manager' && chair.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Cannot manage chairs outside your branch.' } };
    }

    const { data, error } = await supabase
      .from('chairs')
      .update({ is_active: isActive })
      .eq('id', chairId)
      .select('id, name, branch_id, is_active')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] toggleChairActive error:', error.message);
    return { data: null, error };
  }
}

export async function deleteChair({ chairId }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // Only manager and admin can delete chairs
    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Fetch chair to verify it exists and check branch ownership
    const { data: chair, error: fetchError } = await supabase
      .from('chairs')
      .select('id, branch_id, name')
      .eq('id', chairId)
      .single();

    if (fetchError || !chair) {
      return { data: null, error: { code: 'NOT_FOUND', message: 'Chair not found.' } };
    }

    // Manager can only delete chairs in their own branch
    if (profile.role === 'manager' && chair.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Cannot delete chairs outside your branch.' } };
    }

    // Check if chair has any bookings (past or future)
    const { data: bookings, error: bookingError } = await supabase
      .from('bookings')
      .select('id')
      .eq('chair_id', chairId)
      .limit(1);

    if (bookingError) throw bookingError;

    if (bookings && bookings.length > 0) {
      return {
        data: null,
        error: {
          code: 'HAS_BOOKINGS',
          message: 'This chair has booking history and cannot be deleted. Deactivate it instead to hide from new bookings.'
        }
      };
    }

    // Safe to delete - no bookings exist
    const { error: deleteError } = await supabase
      .from('chairs')
      .delete()
      .eq('id', chairId);

    if (deleteError) throw deleteError;

    return { data: { deleted: true, chairId, chairName: chair.name }, error: null };
  } catch (error) {
    console.error('[API] deleteChair error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 9B: Master Data Management — Dentist CRUD
// ============================================================

export async function fetchDentistsForManagement(branchId) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    const effectiveBranchId = profile.role === 'manager' ? profile.branch_id : branchId;
    if (!effectiveBranchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    let query = supabase
      .from('dentists')
      .select('id, name, gender, specialties, position, is_treatment_staff, branch_id, is_active, created_at, display_order')
      .order('display_order')
      .order('name');
    query = withBranch(query, effectiveBranchId);

    const { data, error } = await query;

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchDentistsForManagement error:', error.message);
    return { data: null, error };
  }
}

export async function createDentist({ name, gender, specialties, position, isTreatmentStaff = true, branchId }) {
  try {
    name = toTitleCase(name);
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    const effectiveBranchId = profile.role === 'manager' ? profile.branch_id : branchId;
    if (!effectiveBranchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    // Check for duplicate name within branch
    const { data: existing } = await supabase
      .from('dentists')
      .select('id')
      .eq('branch_id', effectiveBranchId)
      .ilike('name', name.trim())
      .maybeSingle();

    if (existing) {
      return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A dentist with this name already exists in this branch.' } };
    }

    // Get max display_order for this branch to place new dentist at end
    const { data: maxRow } = await supabase
      .from('dentists')
      .select('display_order')
      .eq('branch_id', effectiveBranchId)
      .order('display_order', { ascending: false })
      .limit(1)
      .maybeSingle();

    const nextOrder = (maxRow?.display_order ?? 0) + 1;

    const { data, error } = await supabase
      .from('dentists')
      .insert({
        name: name.trim(),
        gender: gender || 'Male',
        specialties: specialties || [],
        position: position || null,
        is_treatment_staff: isTreatmentStaff,
        branch_id: effectiveBranchId,
        org_id: profile.org_id,
        is_active: true,
        display_order: nextOrder,
      })
      .select('id, name, gender, specialties, position, is_treatment_staff, branch_id, is_active, created_at, display_order')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createDentist error:', error.message);
    return { data: null, error };
  }
}

export async function updateDentist({ dentistId, name, gender, specialties, position, isTreatmentStaff }) {
  try {
    name = toTitleCase(name);
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Fetch dentist to get branch_id
    const { data: dentist, error: fetchError } = await supabase
      .from('dentists')
      .select('id, branch_id')
      .eq('id', dentistId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Dentist not found.' } };
      }
      throw fetchError;
    }

    if (profile.role === 'manager' && dentist.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Cannot manage dentists outside your branch.' } };
    }

    // Check for duplicate name within branch (excluding this dentist)
    if (name) {
      const { data: existing } = await supabase
        .from('dentists')
        .select('id')
        .eq('branch_id', dentist.branch_id)
        .ilike('name', name.trim())
        .neq('id', dentistId)
        .maybeSingle();

      if (existing) {
        return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A dentist with this name already exists in this branch.' } };
      }
    }

    const updatePayload = {};
    if (name !== undefined) updatePayload.name = name.trim();
    if (gender !== undefined) updatePayload.gender = gender;
    if (specialties !== undefined) updatePayload.specialties = specialties;
    if (position !== undefined) updatePayload.position = position;
    if (isTreatmentStaff !== undefined) updatePayload.is_treatment_staff = isTreatmentStaff;

    const { data, error } = await supabase
      .from('dentists')
      .update(updatePayload)
      .eq('id', dentistId)
      .select('id, name, gender, specialties, position, is_treatment_staff, branch_id, is_active, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateDentist error:', error.message);
    return { data: null, error };
  }
}

export async function toggleDentistActive({ dentistId, isActive }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Fetch dentist to verify branch ownership
    const { data: dentist, error: fetchError } = await supabase
      .from('dentists')
      .select('id, branch_id')
      .eq('id', dentistId)
      .single();

    if (fetchError) {
      if (fetchError.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Dentist not found.' } };
      }
      throw fetchError;
    }

    if (profile.role === 'manager' && dentist.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Cannot manage dentists outside your branch.' } };
    }

    // If deactivating, check for future bookings
    if (!isActive) {
      const today = new Date().toISOString().split('T')[0];
      const { data: futureBookings, error: bookingsError } = await supabase
        .from('bookings')
        .select('id')
        .eq('dentist_id', dentistId)
        .gte('date', today)
        .in('status', ['Pending', 'Confirmed', 'In-Progress'])
        .limit(1);

      if (bookingsError) throw bookingsError;

      if (futureBookings && futureBookings.length > 0) {
        return { data: null, error: { code: 'ACTIVE_BOOKINGS_EXIST', message: 'Cannot deactivate dentist with active future bookings. Cancel or reassign them first.' } };
      }
    }

    const { data, error } = await supabase
      .from('dentists')
      .update({ is_active: isActive })
      .eq('id', dentistId)
      .select('id, name, branch_id, is_active')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] toggleDentistActive error:', error.message);
    return { data: null, error };
  }
}

export async function deleteDentist({ dentistId }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // Only manager and admin can delete dentists
    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Fetch dentist to verify it exists and check branch ownership
    const { data: dentist, error: fetchError } = await supabase
      .from('dentists')
      .select('id, branch_id, name')
      .eq('id', dentistId)
      .single();

    if (fetchError || !dentist) {
      return { data: null, error: { code: 'NOT_FOUND', message: 'Dentist not found.' } };
    }

    // Manager can only delete dentists in their own branch
    if (profile.role === 'manager' && dentist.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Cannot delete dentists outside your branch.' } };
    }

    // Check if dentist has any bookings (past or future)
    const { data: bookings, error: bookingError } = await supabase
      .from('bookings')
      .select('id')
      .eq('dentist_id', dentistId)
      .limit(1);

    if (bookingError) throw bookingError;

    if (bookings && bookings.length > 0) {
      return {
        data: null,
        error: {
          code: 'HAS_BOOKINGS',
          message: 'This dentist has booking history and cannot be deleted. Deactivate instead to hide from new bookings.'
        }
      };
    }

    // Safe to delete - no bookings exist
    const { error: deleteError } = await supabase
      .from('dentists')
      .delete()
      .eq('id', dentistId);

    if (deleteError) throw deleteError;

    return { data: { deleted: true, dentistId, dentistName: dentist.name }, error: null };
  } catch (error) {
    console.error('[API] deleteDentist error:', error.message);
    return { data: null, error };
  }
}

export async function updateDentistOrder({ branchId, orderedIds }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['staff', 'manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Staff + manager are pinned to their own branch; only admin can reorder any branch.
    const effectiveBranchId = profile.role === 'admin' ? branchId : profile.branch_id;
    if (!effectiveBranchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const updates = orderedIds.map((id, index) =>
      supabase
        .from('dentists')
        .update({ display_order: index + 1 })
        .eq('id', id)
        .eq('branch_id', effectiveBranchId)
    );

    const results = await Promise.all(updates);
    const failed = results.find(r => r.error);
    if (failed) throw failed.error;

    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] updateDentistOrder error:', error.message);
    return { data: null, error };
  }
}

export async function updateChairOrder({ branchId, orderedIds }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['staff', 'manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Insufficient permissions.' } };
    }

    // Staff + manager are pinned to their own branch; only admin can reorder any branch.
    const effectiveBranchId = profile.role === 'admin' ? branchId : profile.branch_id;
    if (!effectiveBranchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const updates = orderedIds.map((id, index) =>
      supabase
        .from('chairs')
        .update({ display_order: index + 1 })
        .eq('id', id)
        .eq('branch_id', effectiveBranchId)
    );

    const results = await Promise.all(updates);
    const failed = results.find(r => r.error);
    if (failed) throw failed.error;

    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] updateChairOrder error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 9B: Master Data Management — Treatment CRUD (Admin Only)
// ============================================================

export async function fetchTreatmentsForManagement() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can manage treatments.' } };
    }

    // Filter by user's organization for tenant isolation
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    const { data, error } = await supabase
      .from('treatments')
      .select('id, name, duration_minutes, price_npr, description, image_url, category, is_active, created_at')
      .eq('org_id', profile.org_id)
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchTreatmentsForManagement error:', error.message);
    return { data: null, error };
  }
}

/**
 * Upload a treatment image to Supabase Storage.
 * Returns the public URL of the uploaded image.
 */
export async function uploadTreatmentImage(file) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { url: null, error: authError };

    if (!['admin', 'manager'].includes(profile.role)) {
      return { url: null, error: { code: 'UNAUTHORIZED', message: 'Only admins and managers can upload treatment images.' } };
    }

    // Validate file type
    const allowedTypes = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'];
    if (!allowedTypes.includes(file.type)) {
      return { url: null, error: { code: 'INVALID_FILE_TYPE', message: 'Only JPEG, PNG, WebP, and GIF images are allowed.' } };
    }

    // Validate file size (5MB max)
    if (file.size > 5 * 1024 * 1024) {
      return { url: null, error: { code: 'FILE_TOO_LARGE', message: 'Image must be less than 5MB.' } };
    }

    // Generate unique filename
    const fileExt = file.name.split('.').pop();
    const fileName = `${Date.now()}-${Math.random().toString(36).substring(2, 9)}.${fileExt}`;
    const filePath = `treatments/${fileName}`;

    // Upload to Supabase Storage
    const { error: uploadError } = await supabase.storage
      .from('treatment-images')
      .upload(filePath, file, {
        cacheControl: '3600',
        upsert: false,
      });

    if (uploadError) throw uploadError;

    // Get public URL
    const { data: { publicUrl } } = supabase.storage
      .from('treatment-images')
      .getPublicUrl(filePath);

    return { url: publicUrl, error: null };
  } catch (error) {
    console.error('[API] uploadTreatmentImage error:', error.message);
    return { url: null, error };
  }
}

export async function createTreatment({ name, priceNpr, durationMinutes, description, imageUrl, category }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can create treatments.' } };
    }

    if (!name || !name.trim()) {
      return { data: null, error: { code: 'VALIDATION', message: 'Treatment name is required.' } };
    }

    // Check for duplicate name within the same organization
    const { data: existing } = await supabase
      .from('treatments')
      .select('id')
      .eq('org_id', profile.org_id)
      .ilike('name', name.trim())
      .maybeSingle();

    if (existing) {
      return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A treatment with this name already exists in your organization.' } };
    }

    const { data, error } = await supabase
      .from('treatments')
      .insert({
        name: name.trim(),
        price_npr: priceNpr,
        duration_minutes: durationMinutes,
        description: description || null,
        image_url: imageUrl || null,
        category: category || 'Spa',
        is_active: true,
        org_id: profile.org_id,
      })
      .select('id, name, duration_minutes, price_npr, description, image_url, category, is_active, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createTreatment error:', error.message);
    return { data: null, error };
  }
}

export async function updateTreatmentPricing({ treatmentId, priceNpr, durationMinutes, description, imageUrl, category }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can update treatment pricing.' } };
    }

    // Tenant isolation: ensure treatment belongs to user's org
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    const updatePayload = {};
    if (priceNpr !== undefined) updatePayload.price_npr = priceNpr;
    if (durationMinutes !== undefined) updatePayload.duration_minutes = durationMinutes;
    if (description !== undefined) updatePayload.description = description;
    if (imageUrl !== undefined) updatePayload.image_url = imageUrl;
    if (category !== undefined) updatePayload.category = category;

    if (Object.keys(updatePayload).length === 0) {
      return { data: null, error: { code: 'NO_CHANGES', message: 'No fields to update.' } };
    }

    const { data, error } = await supabase
      .from('treatments')
      .update(updatePayload)
      .eq('id', treatmentId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .select('id, name, duration_minutes, price_npr, description, image_url, category, is_active')
      .single();

    if (error) {
      if (error.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Treatment not found.' } };
      }
      throw error;
    }
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateTreatmentPricing error:', error.message);
    return { data: null, error };
  }
}

export async function toggleTreatmentActive({ treatmentId, isActive }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can manage treatment status.' } };
    }

    // Tenant isolation: ensure user has org
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    // Verify treatment belongs to user's org before proceeding
    const { data: treatment, error: treatmentError } = await supabase
      .from('treatments')
      .select('id')
      .eq('id', treatmentId)
      .eq('org_id', profile.org_id)
      .single();

    if (treatmentError || !treatment) {
      return { data: null, error: { code: 'NOT_FOUND', message: 'Treatment not found.' } };
    }

    // If deactivating, check for future bookings (within this org's branches)
    if (!isActive) {
      const today = new Date().toISOString().split('T')[0];
      const { data: futureBookings, error: bookingsError } = await supabase
        .from('bookings')
        .select('id, branches!inner(org_id)')
        .eq('treatment_id', treatmentId)
        .eq('branches.org_id', profile.org_id)
        .gte('date', today)
        .in('status', ['Pending', 'Confirmed', 'In-Progress'])
        .limit(1);

      if (bookingsError) throw bookingsError;

      if (futureBookings && futureBookings.length > 0) {
        return { data: null, error: { code: 'ACTIVE_BOOKINGS_EXIST', message: 'Cannot deactivate treatment with active future bookings. Cancel or complete them first.' } };
      }
    }

    const { data, error } = await supabase
      .from('treatments')
      .update({ is_active: isActive })
      .eq('id', treatmentId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .select('id, name, is_active')
      .single();

    if (error) {
      if (error.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Treatment not found.' } };
      }
      throw error;
    }
    return { data, error: null };
  } catch (error) {
    console.error('[API] toggleTreatmentActive error:', error.message);
    return { data: null, error };
  }
}

export async function deleteTreatment({ treatmentId }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // Manager + admin can delete treatments. Treatments are org-global, not branch-scoped,
    // so any manager's delete affects every branch in the org. Bookings check below still applies.
    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can delete treatments.' } };
    }

    // Tenant isolation: ensure user has org
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    // Fetch treatment to verify it exists AND belongs to user's org
    const { data: treatment, error: fetchError } = await supabase
      .from('treatments')
      .select('id, name')
      .eq('id', treatmentId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .single();

    if (fetchError || !treatment) {
      return { data: null, error: { code: 'NOT_FOUND', message: 'Treatment not found.' } };
    }

    // Check if treatment has any bookings within this org's branches
    const { data: bookings, error: bookingError } = await supabase
      .from('bookings')
      .select('id, branches!inner(org_id)')
      .eq('treatment_id', treatmentId)
      .eq('branches.org_id', profile.org_id)
      .limit(1);

    if (bookingError) throw bookingError;

    if (bookings && bookings.length > 0) {
      return {
        data: null,
        error: {
          code: 'HAS_BOOKINGS',
          message: 'This treatment has booking history and cannot be deleted. Deactivate instead to hide from new bookings.'
        }
      };
    }

    // Safe to delete - no bookings exist in this org
    const { error: deleteError } = await supabase
      .from('treatments')
      .delete()
      .eq('id', treatmentId)
      .eq('org_id', profile.org_id);  // Tenant isolation filter

    if (deleteError) throw deleteError;

    return { data: { deleted: true, treatmentId, treatmentName: treatment.name }, error: null };
  } catch (error) {
    console.error('[API] deleteTreatment error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Reward Catalog CRUD (migration-068) — gift card / voucher options
// for customer referral rewards. Org-scoped; read by any staff role
// (to populate the dropdown when logging a referral), write by
// manager + admin only (same posture as treatments, migration-049).
// ============================================================

// Active catalog items for a given reward type, for the booking-form dropdown.
// Any authenticated staff role can read — no role gate.
export async function fetchRewardCatalog({ rewardType }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    const { data, error } = await supabase
      .from('reward_catalog')
      .select('id, name, value')
      .eq('org_id', profile.org_id)
      .eq('reward_type', rewardType)
      .eq('is_active', true)
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchRewardCatalog error:', error.message);
    return { data: null, error };
  }
}

export async function fetchRewardCatalogForManagement() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can manage the reward catalog.' } };
    }
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    const { data, error } = await supabase
      .from('reward_catalog')
      .select('id, reward_type, name, value, is_active, created_at')
      .eq('org_id', profile.org_id)
      .order('reward_type')
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchRewardCatalogForManagement error:', error.message);
    return { data: null, error };
  }
}

export async function createRewardCatalogItem({ rewardType, name, value }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can add reward catalog items.' } };
    }
    if (!name || !name.trim()) {
      return { data: null, error: { code: 'VALIDATION', message: 'Name is required.' } };
    }
    if (!['voucher'].includes(rewardType)) {
      return { data: null, error: { code: 'VALIDATION', message: 'Invalid reward type.' } };
    }

    const { data: existing } = await supabase
      .from('reward_catalog')
      .select('id')
      .eq('org_id', profile.org_id)
      .eq('reward_type', rewardType)
      .ilike('name', name.trim())
      .maybeSingle();

    if (existing) {
      return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A reward with this name already exists.' } };
    }

    const { data, error } = await supabase
      .from('reward_catalog')
      .insert({
        org_id: profile.org_id,
        reward_type: rewardType,
        name: name.trim(),
        value: value === '' || value == null ? null : Number(value),
        created_by: profile.id,
      })
      .select('id, reward_type, name, value, is_active, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createRewardCatalogItem error:', error.message);
    return { data: null, error };
  }
}

export async function updateRewardCatalogItem({ id, name, value }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can edit reward catalog items.' } };
    }
    if (!name || !name.trim()) {
      return { data: null, error: { code: 'VALIDATION', message: 'Name is required.' } };
    }

    const { data, error } = await supabase
      .from('reward_catalog')
      .update({ name: name.trim(), value: value === '' || value == null ? null : Number(value) })
      .eq('id', id)
      .eq('org_id', profile.org_id)
      .select('id, reward_type, name, value, is_active, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateRewardCatalogItem error:', error.message);
    return { data: null, error };
  }
}

export async function toggleRewardCatalogActive({ id, isActive }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can update reward catalog items.' } };
    }

    const { data, error } = await supabase
      .from('reward_catalog')
      .update({ is_active: isActive })
      .eq('id', id)
      .eq('org_id', profile.org_id)
      .select('id, reward_type, name, value, is_active, created_at')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] toggleRewardCatalogActive error:', error.message);
    return { data: null, error };
  }
}

export async function deleteRewardCatalogItem({ id }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can delete reward catalog items.' } };
    }

    const { error } = await supabase
      .from('reward_catalog')
      .delete()
      .eq('id', id)
      .eq('org_id', profile.org_id);

    if (error) throw error;
    return { data: { deleted: true, id }, error: null };
  } catch (error) {
    console.error('[API] deleteRewardCatalogItem error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 9D: Branch Context — Admin Branch Switching
// ============================================================

// ============================================================
// Phase 10A: Audit Log Viewer (Read-Only Governance)
// ============================================================

export async function fetchAuditLogs({
  branchId,
  tableName,
  recordId,
  fromDate,
  toDate,
  limit = 50,
  offset = 0,
} = {}) {
  try {
    // 1. Auth + role check
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, count: 0, error: authError };

    if (profile.role === 'staff') {
      return { data: null, count: 0, error: { code: 'UNAUTHORIZED', message: 'Staff cannot access audit logs.' } };
    }

    // 2. Branch enforcement — manager locked to own branch
    const effectiveBranchId = profile.role === 'manager'
      ? profile.branch_id
      : branchId;

    // 3. Build query
    let query = supabase
      .from('audit_logs')
      .select('id, branch_id, table_name, record_id, action_type, old_data, new_data, changed_by, changed_at', { count: 'exact' });

    // Branch filter (manager always scoped; admin optional; skipped in Overall view)
    if (effectiveBranchId && !isOverallBranch(effectiveBranchId)) {
      query = query.eq('branch_id', effectiveBranchId);
    }

    // Optional filters
    if (tableName) {
      query = query.eq('table_name', tableName);
    }
    if (recordId) {
      query = query.eq('record_id', recordId);
    }
    if (fromDate) {
      query = query.gte('changed_at', `${fromDate}T00:00:00`);
    }
    if (toDate) {
      query = query.lte('changed_at', `${toDate}T23:59:59`);
    }

    // Ordering + pagination
    query = query.order('changed_at', { ascending: false })
      .range(offset, offset + limit - 1);

    const { data, count, error } = await query;
    if (error) throw error;

    // 4. Resolve changed_by UUIDs to full_name
    const uniqueUserIds = [...new Set((data || []).map(r => r.changed_by).filter(Boolean))];
    let userNameMap = {};

    if (uniqueUserIds.length > 0) {
      const { data: users } = await supabase
        .from('users')
        .select('id, full_name')
        .in('id', uniqueUserIds);

      for (const u of (users || [])) {
        userNameMap[u.id] = u.full_name;
      }
    }

    // 5. Attach changed_by_name to each log entry
    const enrichedData = (data || []).map(row => ({
      ...row,
      changed_by_name: userNameMap[row.changed_by] || (row.changed_by ? 'Unknown' : 'System'),
    }));

    return { data: enrichedData, count: count || 0, error: null };
  } catch (error) {
    console.error('[API] fetchAuditLogs error:', error.message);
    return { data: null, count: 0, error };
  }
}

// ============================================================
// Phase 10E: Customer Intelligence (Read-Only)
// ============================================================

export async function fetchCustomers(branchId) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const resolvedBranchId = resolveBranchId(branchId);

    // 1. Fetch customers for this branch
    const { data: customers, error: custError } = await supabase
      .from('customers')
      .select('id, full_name, phone, email, is_active, created_at')
      .eq('branch_id', resolvedBranchId)
      .order('full_name');

    if (custError) throw custError;

    if (!customers || customers.length === 0) {
      return { data: [], error: null };
    }

    // 2. Fetch all bookings for this branch that have a customer_id (single query)
    const { data: bookings, error: bookingsError } = await supabase
      .from('bookings')
      .select('customer_id, status, payment_status, final_amount, date')
      .eq('branch_id', resolvedBranchId)
      .not('customer_id', 'is', null);

    if (bookingsError) throw bookingsError;

    // 3. Aggregate in memory by customer_id
    const statsMap = {};
    for (const b of (bookings || [])) {
      if (!statsMap[b.customer_id]) {
        statsMap[b.customer_id] = {
          totalVisits: 0,
          completedVisits: 0,
          totalRevenue: 0,
          lastVisitDate: null,
          unpaidCount: 0,
        };
      }
      const s = statsMap[b.customer_id];
      s.totalVisits++;

      if (b.status === 'Completed') {
        s.completedVisits++;
      }

      if (b.payment_status === 'paid') {
        s.totalRevenue += Number(b.final_amount);
      }

      if (b.payment_status === 'unpaid' && ['Confirmed', 'Completed'].includes(b.status)) {
        s.unpaidCount++;
      }

      if (!s.lastVisitDate || b.date > s.lastVisitDate) {
        s.lastVisitDate = b.date;
      }
    }

    // 4. Merge stats into customer objects
    const enriched = customers.map(c => ({
      ...c,
      totalVisits: statsMap[c.id]?.totalVisits || 0,
      completedVisits: statsMap[c.id]?.completedVisits || 0,
      totalRevenue: statsMap[c.id]?.totalRevenue || 0,
      lastVisitDate: statsMap[c.id]?.lastVisitDate || null,
      unpaidCount: statsMap[c.id]?.unpaidCount || 0,
    }));

    return { data: enriched, error: null };
  } catch (error) {
    console.error('[API] fetchCustomers error:', error.message);
    return { data: null, error };
  }
}

// Patients list reads (migration-040). All SECURITY INVOKER / role-gated in the database; balance is null without money access,
// and the owes view / balance sort come back as a 42501 error for roles without it. Page size is capped at 200 server-side.
export async function fetchPatientList({ branchId = null, view = 'all', q = null, practitionerId = null, treatmentId = null, lastVisit = null,
  sort = 'next_visit', dir = 'asc', limit = 50, offset = 0, archived = false } = {}) {
  try {
    const { data, error } = await supabase.rpc('patient_list', {
      p_branch: branchId, p_view: view, p_q: q, p_practitioner: practitionerId, p_treatment: treatmentId, p_last_visit: lastVisit,
      p_sort: sort, p_dir: dir, p_limit: limit, p_offset: offset, p_archived: archived,
    });
    if (error) throw error;
    const rows = data || [];
    return { data: { rows, total: rows.length ? Number(rows[0].total_count) : 0 }, error: null };
  } catch (error) {
    console.error('[API] fetchPatientList error:', error.message);
    return { data: null, error };
  }
}

// One row of tab counts (owes null without money, duplicates null unless manager / owner).
export async function fetchPatientViewCounts({ branchId = null, q = null } = {}) {
  try {
    const { data, error } = await supabase.rpc('patient_view_counts', { p_branch: branchId, p_q: q });
    if (error) throw error;
    return { data: (data && data[0]) || null, error: null };
  } catch (error) {
    console.error('[API] fetchPatientViewCounts error:', error.message);
    return { data: null, error };
  }
}

// Duplicate pairs with a reason and a kind ('same' | 'family'). Manager / owner only.
export async function fetchPatientDuplicatePairs() {
  try {
    const { data, error } = await supabase.rpc('patient_duplicate_pairs');
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchPatientDuplicatePairs error:', error.message);
    return { data: null, error };
  }
}

// { fields: [{ field, keep, drop, differs }], moves: { bookings, next_booking, message_threads, alerts, forms, consent_date, notes } }
export async function fetchPatientMergePreview(keepId, dropId) {
  try {
    const { data, error } = await supabase.rpc('patient_merge_preview', { p_keep: keepId, p_drop: dropId });
    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchPatientMergePreview error:', error.message);
    return { data: null, error };
  }
}

// "My patients today" for the signed-in practitioner (the last-note excerpt is null for a role that may not read notes).
export async function fetchPractitionerToday() {
  try {
    const { data, error } = await supabase.rpc('practitioner_today');
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchPractitionerToday error:', error.message);
    return { data: null, error };
  }
}

// Needs attention (019, patient_needs_attention): one row per reason (unconfirmed_alert, form_due, form_old, bounced_phone, possible_duplicate).
export async function fetchPatientNeedsAttention(branchId = null) {
  try {
    const { data, error } = await supabase.rpc('patient_needs_attention', { p_branch: branchId });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchPatientNeedsAttention error:', error.message);
    return { data: null, error };
  }
}

// The text of the alerts still to confirm, for the patients shown (the reason rows only say "an alert to confirm"). RLS scopes the read.
export async function fetchOpenAlertsFor(customerIds) {
  try {
    if (!customerIds?.length) return { data: [], error: null };
    const { data, error } = await supabase.from('patient_alerts').select('customer_id, text, source, created_at')
      .in('customer_id', customerIds).is('removed_at', null).is('confirmed_at', null).order('created_at');
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchOpenAlertsFor error:', error.message);
    return { data: null, error };
  }
}

// Extra words for the Needs attention rows (the reason rows only name the reason): each patient's next Pending / Confirmed booking, the required forms with this
// patient's submissions, and the other patients who share the phone. Every read is RLS-scoped and a failed one only loses its extra words, not the row.
export async function fetchAttentionDetails(customerIds, today) {
  const out = { next: {}, templates: [], submissions: [], sharedWith: {} };
  if (!customerIds?.length) return out;
  const [bk, tpl, subs, mine] = await Promise.all([
    supabase.from('bookings').select('customer_id, date, start_time').in('customer_id', customerIds).in('status', ['Pending', 'Confirmed']).gte('date', today).order('date').order('start_time'),
    supabase.from('form_templates').select('id, title, valid_days').eq('is_active', true).eq('required', true),
    supabase.from('form_submissions').select('customer_id, template_id, status, signed_at, expires_at').in('customer_id', customerIds),
    supabase.from('customers').select('id, phone').in('id', customerIds),
  ]);
  (bk.data || []).forEach((b) => { if (!out.next[b.customer_id]) out.next[b.customer_id] = b; });
  out.templates = tpl.data || []; out.submissions = subs.data || [];
  const phones = [...new Set((mine.data || []).map((c) => c.phone).filter(Boolean))];
  if (phones.length) {
    const { data: same } = await supabase.from('customers').select('id, full_name, phone').in('phone', phones).is('erased_at', null);
    (mine.data || []).forEach((c) => { const o = (same || []).find((x) => x.phone === c.phone && x.id !== c.id); if (o) out.sharedWith[c.id] = o.full_name; });
  }
  return out;
}

// One patient for the list's preview panel: alerts, next visit, forms (required templates + this patient's submissions) and the last three completed visits.
// Booking and form reads are RLS-scoped; nothing clinical (no notes) is read here.
export async function fetchPatientPreview(customerId, today) {
  try {
    const day = today || new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kathmandu' });
    const bk = 'id, date, start_time, status, treatment_name_snapshot, chair_name_snapshot, dentists!bookings_dentist_id_fkey(name), branches!bookings_branch_id_fkey(name)';
    const [alerts, next, visits, count, templates, subs] = await Promise.all([
      supabase.from('patient_alerts').select('id, type, text, severity, confirmed_at, source').eq('customer_id', customerId).is('removed_at', null).order('created_at'),
      supabase.from('bookings').select(bk).eq('customer_id', customerId).in('status', ['Pending', 'Confirmed']).gte('date', day).order('date').order('start_time').limit(1),
      supabase.from('bookings').select(bk).eq('customer_id', customerId).eq('status', 'Completed').order('date', { ascending: false }).limit(3),
      supabase.from('bookings').select('id', { count: 'exact', head: true }).eq('customer_id', customerId).eq('status', 'Completed'),
      supabase.from('form_templates').select('id, title, valid_days').eq('is_active', true).eq('required', true),
      supabase.from('form_submissions').select('template_id, status, signed_at, expires_at').eq('customer_id', customerId),
    ]);
    const failed = [alerts, next, visits, count, templates, subs].find((r) => r.error);
    if (failed) throw failed.error;
    return { data: { alerts: alerts.data || [], next: next.data?.[0] || null, visits: visits.data || [], visitCount: count.count || 0, templates: templates.data || [], submissions: subs.data || [] }, error: null };
  } catch (error) {
    console.error('[API] fetchPatientPreview error:', error.message);
    return { data: null, error };
  }
}

// Potential-duplicates review (migration-135). Dynamic — re-queries current
// phone-collision groups every call, excluding pairs already dismissed as "not a duplicate".
export async function fetchDuplicateCandidates(orgId) {
  try {
    if (!orgId) return { data: null, error: { code: 'ORG_REQUIRED', message: 'Org ID is required.' } };
    const { data, error } = await supabase.rpc('customer_duplicate_candidates', { p_org_id: orgId });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchDuplicateCandidates error:', error.message);
    return { data: null, error };
  }
}

// Irreversible: repoints every FK table onto the canonical row and deletes the duplicate.
// Manager/admin only — enforced inside the RPC itself, not just RLS.
export async function mergeCustomers(canonicalId, duplicateId) {
  try {
    const { error } = await supabase.rpc('merge_customers', {
      p_canonical_id: canonicalId,
      p_duplicate_id: duplicateId,
    });
    if (error) throw error;
    return { data: true, error: null };
  } catch (error) {
    console.error('[API] mergeCustomers error:', error.message);
    return { data: null, error };
  }
}

export async function dismissDuplicateCandidate(orgId, customerIdA, customerIdB) {
  try {
    const { data: { user } } = await supabase.auth.getUser();
    const { error } = await supabase
      .from('customer_duplicate_dismissals')
      .insert({ org_id: orgId, customer_id_a: customerIdA, customer_id_b: customerIdB, dismissed_by: user?.id || null });
    if (error) throw error;
    return { data: true, error: null };
  } catch (error) {
    console.error('[API] dismissDuplicateCandidate error:', error.message);
    return { data: null, error };
  }
}

export async function fetchCustomerProfile(customerId) {
  try {
    if (!customerId) {
      return { data: null, error: { code: 'CUSTOMER_REQUIRED', message: 'Customer ID is required.' } };
    }

    // 1. Fetch customer record
    const { data: customer, error: custError } = await supabase
      .from('customers')
      .select('id, branch_id, full_name, phone, email, notes, is_active, created_at')
      .eq('id', customerId)
      .single();

    if (custError) {
      if (custError.code === 'PGRST116') {
        return { data: null, error: { code: 'CUSTOMER_NOT_FOUND', message: 'Customer not found.' } };
      }
      throw custError;
    }

    // 2. Fetch all bookings for this customer org-wide (history follows the person across
    //    branches — the merge repointed cross-branch bookings to this canonical id).
    const { data: bookings, error: bookingsError } = await supabase
      .from('bookings')
      .select(`
        id, booking_number, date, status, payment_status,
        final_amount, discount_amount,
        treatment_name_snapshot, dentist_name_snapshot,
        is_locked
      `)
      .eq('customer_id', customerId)
      .order('date', { ascending: false });

    if (bookingsError) throw bookingsError;

    const all = bookings || [];

    // 2b. Treatment notes left by dentists across this customer's appointments
    const { data: treatmentNoteRows, error: notesError } = await supabase
      .from('treatment_notes')
      .select('id, booking_id, note, created_at, dentist:dentists(id, name)')
      .eq('customer_id', customerId)
      .order('created_at', { ascending: false });

    if (notesError) throw notesError;

    const treatmentNotes = (treatmentNoteRows || []).map(n => ({
      id: n.id,
      bookingId: n.booking_id,
      note: n.note,
      createdAt: n.created_at,
      dentistName: n.dentist?.name || 'Unknown',
    }));

    // 3. Compute aggregates
    let totalVisits = all.length;
    let completedVisits = 0;
    let totalRevenue = 0;
    let totalDiscount = 0;
    let unpaidCount = 0;
    let lastVisitDate = null;
    const treatmentCount = {};

    for (const b of all) {
      if (b.status === 'Completed') {
        completedVisits++;
      }

      if (b.payment_status === 'paid') {
        totalRevenue += Number(b.final_amount);
      }

      totalDiscount += Number(b.discount_amount);

      if (b.payment_status === 'unpaid' && ['Confirmed', 'Completed'].includes(b.status)) {
        unpaidCount++;
      }

      if (!lastVisitDate || b.date > lastVisitDate) {
        lastVisitDate = b.date;
      }

      // Most booked treatment
      const svc = b.treatment_name_snapshot || 'Unknown';
      treatmentCount[svc] = (treatmentCount[svc] || 0) + 1;
    }

    // avgSpend: safe divide
    const avgSpend = completedVisits > 0
      ? Math.round((totalRevenue / completedVisits) * 100) / 100
      : 0;

    // Most booked treatment
    let mostBookedTreatment = null;
    let maxSvcCount = 0;
    for (const [svc, count] of Object.entries(treatmentCount)) {
      if (count > maxSvcCount) {
        maxSvcCount = count;
        mostBookedTreatment = svc;
      }
    }

    // 4. Loyalty classification (computed dynamically, never persisted)
    let loyaltyTier = 'Standard';

    if (completedVisits === 0) {
      loyaltyTier = 'New';
    } else if (completedVisits >= 8 && totalRevenue >= 25000) {
      loyaltyTier = 'VIP';
    } else if (completedVisits >= 4 && totalRevenue >= 10000) {
      loyaltyTier = 'Regular';
    } else if (completedVisits >= 1 && completedVisits <= 3) {
      loyaltyTier = 'Occasional';
    }

    // At Risk overrides Regular/Occasional (but not VIP or New)
    if (completedVisits >= 2 && lastVisitDate && loyaltyTier !== 'VIP' && loyaltyTier !== 'New') {
      const daysSinceLastVisit = Math.floor(
        (new Date().setHours(0, 0, 0, 0) - new Date(lastVisitDate).getTime()) / 86400000
      );
      if (daysSinceLastVisit > 60) {
        loyaltyTier = 'At Risk';
      }
    }

    // 5. Build history list
    const history = all.map(b => ({
      id: b.id,
      bookingNumber: b.booking_number,
      date: b.date,
      treatmentName: b.treatment_name_snapshot || '—',
      dentistName: b.dentist_name_snapshot || 'Unassigned',
      finalAmount: Number(b.final_amount),
      discountAmount: Number(b.discount_amount),
      paymentStatus: b.payment_status,
      status: b.status,
      isLocked: b.is_locked,
    }));

    return {
      data: {
        customer: {
          id: customer.id,
          fullName: customer.full_name,
          phone: customer.phone,
          email: customer.email,
          notes: customer.notes,
          isActive: customer.is_active,
          createdAt: customer.created_at,
        },
        stats: {
          totalVisits,
          completedVisits,
          totalRevenue,
          totalDiscount,
          avgSpend,
          lastVisitDate,
          unpaidCount,
          mostBookedTreatment,
          loyaltyTier,
        },
        history,
        treatmentNotes,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchCustomerProfile error:', error.message);
    return { data: null, error };
  }
}

// Full patient page: the customer, every booking (with payments), consultations and treatment notes. The patient-level numbers
// (balance, paid to date, visits, next/last, in-clinic) come from the same util as the Patients list.
export async function getPatientRecord(customerId, { now = new Date() } = {}) {
  try {
    if (!customerId) return { data: null, error: { code: 'CUSTOMER_REQUIRED', message: 'Customer ID is required.' } };
    const { data: customer, error: custError } = await supabase
      .from('customers')
      .select('id, branch_id, full_name, phone, email, gender, notes, date_of_birth, is_active, created_at')
      .eq('id', customerId)
      .single();
    if (custError) {
      if (custError.code === 'PGRST116') return { data: null, error: { code: 'CUSTOMER_NOT_FOUND', message: 'Patient not found.' } };
      throw custError;
    }
    const [bookings, cons, notes] = await Promise.all([
      // History follows the person across branches (merged customers keep one id).
      pageAll(() => supabase.from('bookings')
        .select('id, customer_id, booking_number, date, start_time, end_time, status, payment_status, final_amount, discount_amount, treatment_name_snapshot, dentist_name_snapshot, dentist_id, is_locked, payments(id, amount, payment_mode, created_at), payment_refunds(amount)')
        .eq('customer_id', customerId)
        .order('date', { ascending: false })
        .order('id')),
      fetchConsultationsForCustomer(customerId),
      fetchTreatmentNotesForCustomer(customerId),
    ]);
    if (cons.error) throw cons.error;
    const patient = buildPatientDirectory({ customers: [customer], bookings, now })[0];
    return {
      data: { customer, patient, bookings, consultations: cons.data || [], treatmentNotes: notes.data || [] },
      error: null,
    };
  } catch (error) {
    console.error('[API] getPatientRecord error:', error.message);
    return { data: null, error };
  }
}

// Inline edits on the patient page (date of birth, notes). Uses the signed-in user's session, so RLS decides who may write;
// zero updated rows means "not allowed" rather than success.
export async function updateCustomerFields(customerId, fields) {
  try {
    const patch = {};
    if ('dateOfBirth' in fields) patch.date_of_birth = fields.dateOfBirth || null;
    if ('notes' in fields) patch.notes = fields.notes?.trim() ? fields.notes.trim() : null;
    const { data, error } = await supabase.from('customers').update(patch).eq('id', customerId).select('id, notes, date_of_birth');
    if (error) throw error;
    if (!data || data.length === 0) return { data: null, error: { code: 'NOT_ALLOWED', message: 'You don\'t have permission to edit this patient.' } };
    return { data: data[0], error: null };
  } catch (error) {
    console.error('[API] updateCustomerFields error:', error.message);
    return { data: null, error };
  }
}

export async function getCustomerIntelligence({ branchId }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    // 1. Parallel fetch: customers + bookings
    let custQuery = supabase
      .from('customers')
      .select('id, full_name, phone, email, is_active, created_at')
      .order('full_name');
    custQuery = withBranch(custQuery, branchId);
    let bookQuery = supabase
      .from('bookings')
      .select('customer_id, status, payment_status, final_amount, discount_amount, date, treatment_name_snapshot')
      .not('customer_id', 'is', null);
    bookQuery = withBranch(bookQuery, branchId);
    const [custResult, bookResult] = await Promise.all([
      custQuery,
      bookQuery,
    ]);

    if (custResult.error) throw custResult.error;
    if (bookResult.error) throw bookResult.error;

    const customers = custResult.data || [];
    const bookings = bookResult.data || [];

    if (customers.length === 0) {
      return {
        data: {
          summary: { totalCustomers: 0, vipCount: 0, regularCount: 0, occasionalCount: 0, atRiskCount: 0, newCount: 0 },
          customers: [],
        },
        error: null,
      };
    }

    // 2. Aggregate bookings by customer_id
    const statsMap = {};
    for (const b of bookings) {
      if (!statsMap[b.customer_id]) {
        statsMap[b.customer_id] = {
          totalVisits: 0,
          completedVisits: 0,
          totalRevenue: 0,
          totalDiscount: 0,
          unpaidCount: 0,
          lastVisitDate: null,
          treatmentCount: {},
        };
      }
      const s = statsMap[b.customer_id];
      s.totalVisits++;

      if (b.status === 'Completed') s.completedVisits++;

      if (b.payment_status === 'paid') {
        s.totalRevenue += Number(b.final_amount);
      }

      s.totalDiscount += Number(b.discount_amount);

      if (b.payment_status === 'unpaid' && ['Confirmed', 'Completed'].includes(b.status)) {
        s.unpaidCount++;
      }

      if (!s.lastVisitDate || b.date > s.lastVisitDate) {
        s.lastVisitDate = b.date;
      }

      const svc = b.treatment_name_snapshot || 'Unknown';
      s.treatmentCount[svc] = (s.treatmentCount[svc] || 0) + 1;
    }

    // 3. Enrich each customer with stats + loyalty tier
    const today = new Date().setHours(0, 0, 0, 0);

    const enriched = customers.map(c => {
      const s = statsMap[c.id] || {
        totalVisits: 0, completedVisits: 0, totalRevenue: 0,
        totalDiscount: 0, unpaidCount: 0, lastVisitDate: null, treatmentCount: {},
      };

      const avgSpend = s.completedVisits > 0
        ? Math.round((s.totalRevenue / s.completedVisits) * 100) / 100
        : 0;

      // Most booked treatment
      let mostBookedTreatment = null;
      let maxSvcCount = 0;
      for (const [svc, count] of Object.entries(s.treatmentCount)) {
        if (count > maxSvcCount) {
          maxSvcCount = count;
          mostBookedTreatment = svc;
        }
      }

      // Loyalty classification (same logic as Step 2C)
      let loyaltyTier = 'Standard';
      if (s.completedVisits === 0) {
        loyaltyTier = 'New';
      } else if (s.completedVisits >= 8 && s.totalRevenue >= 25000) {
        loyaltyTier = 'VIP';
      } else if (s.completedVisits >= 4 && s.totalRevenue >= 10000) {
        loyaltyTier = 'Regular';
      } else if (s.completedVisits >= 1 && s.completedVisits <= 3) {
        loyaltyTier = 'Occasional';
      }

      if (s.completedVisits >= 2 && s.lastVisitDate && loyaltyTier !== 'VIP' && loyaltyTier !== 'New') {
        const daysSince = Math.floor((today - new Date(s.lastVisitDate).getTime()) / 86400000);
        if (daysSince > 60) {
          loyaltyTier = 'At Risk';
        }
      }

      return {
        id: c.id,
        fullName: c.full_name,
        phone: c.phone,
        email: c.email,
        isActive: c.is_active,
        createdAt: c.created_at,
        totalVisits: s.totalVisits,
        completedVisits: s.completedVisits,
        totalRevenue: s.totalRevenue,
        totalDiscount: s.totalDiscount,
        avgSpend,
        unpaidCount: s.unpaidCount,
        lastVisitDate: s.lastVisitDate,
        mostBookedTreatment,
        loyaltyTier,
      };
    });

    // 4. Rank by totalRevenue DESC
    enriched.sort((a, b) => b.totalRevenue - a.totalRevenue);
    enriched.forEach((c, i) => { c.rankByRevenue = i + 1; });

    // 5. Summary
    let vipCount = 0, regularCount = 0, occasionalCount = 0, atRiskCount = 0, newCount = 0;
    for (const c of enriched) {
      if (c.loyaltyTier === 'VIP') vipCount++;
      else if (c.loyaltyTier === 'Regular') regularCount++;
      else if (c.loyaltyTier === 'Occasional') occasionalCount++;
      else if (c.loyaltyTier === 'At Risk') atRiskCount++;
      else if (c.loyaltyTier === 'New') newCount++;
    }

    return {
      data: {
        summary: {
          totalCustomers: enriched.length,
          vipCount,
          regularCount,
          occasionalCount,
          atRiskCount,
          newCount,
        },
        customers: enriched,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getCustomerIntelligence error:', error.message);
    return { data: null, error };
  }
}

// Patients list: every customer of the branch with next/last appointment, balance etc. (derivation in utils/patientDirectory).
// Both tables are paged with .range() so PostgREST's 1,000-row cap never truncates the list.
const pageAll = async (buildQuery) => {
  const PAGE = 1000;
  const rows = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await buildQuery().range(from, from + PAGE - 1);
    if (error) throw error;
    rows.push(...(data || []));
    if (!data || data.length < PAGE) break;
  }
  return rows;
};

export async function getPatientsDirectory({ branchId, now = new Date() }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    const [homeCustomers, bookings] = await Promise.all([
      pageAll(() => withBranch(
        supabase.from('customers').select('id, full_name, phone, email, gender, created_at').order('id'),
        branchId
      )),
      pageAll(() => withBranch(
        supabase.from('bookings')
          .select('id, customer_id, status, payment_status, final_amount, date, start_time, treatment_name_snapshot, dentist_id, dentist_name_snapshot, is_locked, payments(amount), payment_refunds(amount)')
          .not('customer_id', 'is', null)
          .order('id'),
        branchId
      )),
    ]);
    // A patient belongs in this branch's list if they have bookings here, even when their customer row was created at another branch.
    const known = new Set(homeCustomers.map((c) => c.id));
    const missingIds = [...new Set(bookings.map((b) => b.customer_id))].filter((id) => !known.has(id));
    const visitors = missingIds.length
      ? await inChunks(missingIds, (ids) => supabase.from('customers').select('id, full_name, phone, email, gender, created_at').in('id', ids))
      : [];
    const customers = [...homeCustomers, ...visitors];
    const dentists = new Map();
    for (const b of bookings) if (b.dentist_id && b.dentist_name_snapshot && !dentists.has(b.dentist_id)) dentists.set(b.dentist_id, b.dentist_name_snapshot);
    const patients = buildPatientDirectory({ customers, bookings, now });
    return {
      data: {
        patients,
        dentists: [...dentists].map(([id, name]) => ({ id, name })).sort((a, b) => a.name.localeCompare(b.name)),
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getPatientsDirectory error:', error.message);
    return { data: null, error };
  }
}

// Side-panel detail for one patient (loaded when the panel opens): today's in-progress booking, the next booking and the last 3 visits.
export async function getPatientPanelDetail({ customerId, now = new Date() }) {
  try {
    const { data, error } = await supabase
      .from('bookings')
      .select('id, booking_number, status, date, start_time, end_time, treatment_name_snapshot, dentist_name_snapshot, final_amount, payments(amount), payment_refunds(amount)')
      .eq('customer_id', customerId)
      .in('status', ['Pending', 'Confirmed', 'In-Progress', 'Completed'])
      .order('date', { ascending: false })
      .order('start_time', { ascending: false })
      .limit(200);
    if (error) throw error;
    const today = localISO(now);
    const hmNow = `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`;
    const rows = (data || []).map((b) => ({
      id: b.id, bookingNumber: b.booking_number, status: b.status, date: b.date,
      start: (b.start_time || '').slice(0, 5), end: (b.end_time || '').slice(0, 5),
      treatment: b.treatment_name_snapshot || '', dentist: b.dentist_name_snapshot || '',
      money: classifyBooking(b, { today }),
    }));
    const now_ = rows.find((b) => b.status === 'In-Progress' && b.date === today) || null;
    const upcoming = rows
      .filter((b) => ['Pending', 'Confirmed'].includes(b.status) && (b.date > today || (b.date === today && b.start > hmNow)))
      .sort((a, b) => (a.date + a.start).localeCompare(b.date + b.start))[0] || null;
    const recent = rows
      .filter((b) => ['Completed', 'In-Progress'].includes(b.status) && b.date <= today)
      .slice(0, 3);
    return { data: { now: now_, upcoming, recent }, error: null };
  } catch (error) {
    console.error('[API] getPatientPanelDetail error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 10D-4: Risk Indicators (Read-Only)
// ============================================================

export async function getRiskIndicators({ branchId, date }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const today = date || new Date().toISOString().split('T')[0];

    // Date windows
    const sevenDaysAgo = new Date(new Date(today).getTime() - 7 * 86400000).toISOString().split('T')[0];
    const fourteenDaysAgo = new Date(new Date(today).getTime() - 14 * 86400000).toISOString().split('T')[0];
    const thirtyDaysAgo = new Date(new Date(today).getTime() - 30 * 86400000).toISOString().split('T')[0];
    const sixtyDaysAgo = new Date(new Date(today).getTime() - 60 * 86400000).toISOString().split('T')[0];

    // 1. Unpaid risk: Confirmed/Completed + unpaid
    let unpaidQuery = supabase
      .from('bookings')
      .select('id, final_amount')
      .in('status', ['Confirmed', 'Completed'])
      .eq('payment_status', 'unpaid');
    unpaidQuery = withBranch(unpaidQuery, branchId);

    // 2. Last 7 days bookings (for cancellation/no-show rates)
    let last7dQuery = supabase
      .from('bookings')
      .select('id, status')
      .gte('date', sevenDaysAgo)
      .lte('date', today);
    last7dQuery = withBranch(last7dQuery, branchId);

    // 3. Previous 7 days (days 8-14 ago, for trend delta)
    let prev7dQuery = supabase
      .from('bookings')
      .select('id, status')
      .gte('date', fourteenDaysAgo)
      .lt('date', sevenDaysAgo);
    prev7dQuery = withBranch(prev7dQuery, branchId);

    // 4. Last 30 days bookings (for discount analysis)
    let last30dQuery = supabase
      .from('bookings')
      .select('id, base_amount, discount_amount, discount_approved_by')
      .gte('date', thirtyDaysAgo)
      .lte('date', today);
    last30dQuery = withBranch(last30dQuery, branchId);

    // 5. All completed bookings per customer (for retention risk)
    let allCustomerQuery = supabase
      .from('bookings')
      .select('customer_phone, date')
      .eq('status', 'Completed');
    allCustomerQuery = withBranch(allCustomerQuery, branchId);

    // Run all queries in parallel
    const [
      unpaidResult,
      last7dResult,
      prev7dResult,
      last30dResult,
      allCustomerResult,
    ] = await Promise.all([
      unpaidQuery,
      last7dQuery,
      prev7dQuery,
      last30dQuery,
      allCustomerQuery,
    ]);

    if (unpaidResult.error) throw unpaidResult.error;
    if (last7dResult.error) throw last7dResult.error;
    if (prev7dResult.error) throw prev7dResult.error;
    if (last30dResult.error) throw last30dResult.error;
    if (allCustomerResult.error) throw allCustomerResult.error;

    // --- Unpaid Risk ---
    const unpaidBookings = unpaidResult.data || [];
    const totalUnpaidAmount = unpaidBookings.reduce((sum, b) => sum + (Number(b.final_amount) || 0), 0);
    const unpaidCount = unpaidBookings.length;
    const last7dBookings = last7dResult.data || [];
    const total7d = last7dBookings.length;
    const unpaidPercent = total7d > 0 ? Math.round((unpaidCount / total7d) * 100) : 0;

    // --- Cancellation Risk ---
    const cancelled7d = last7dBookings.filter(b => b.status === 'Cancelled').length;
    const noShow7d = last7dBookings.filter(b => b.status === 'No Show').length;
    const cancellationRate7d = total7d > 0 ? Math.round((cancelled7d / total7d) * 100) : 0;
    const noShowRate7d = total7d > 0 ? Math.round((noShow7d / total7d) * 100) : 0;

    const prev7dBookings = prev7dResult.data || [];
    const prevTotal = prev7dBookings.length;
    const prevCancelled = prev7dBookings.filter(b => b.status === 'Cancelled').length;
    const prevCancellationRate = prevTotal > 0 ? Math.round((prevCancelled / prevTotal) * 100) : 0;
    const deltaVsPrevious7d = cancellationRate7d - prevCancellationRate;

    // --- Discount Risk ---
    const last30dBookings = last30dResult.data || [];
    const discountedBookings = last30dBookings.filter(b => Number(b.discount_amount) > 0);
    const discountedCount = discountedBookings.length;
    const total30d = last30dBookings.length;
    const discountedBookingPercent = total30d > 0 ? Math.round((discountedCount / total30d) * 100) : 0;

    let avgDiscountPercent30d = 0;
    if (discountedCount > 0) {
      const totalDiscountPct = discountedBookings.reduce((sum, b) => {
        const base = Number(b.base_amount) || 0;
        const disc = Number(b.discount_amount) || 0;
        return sum + (base > 0 ? (disc / base) * 100 : 0);
      }, 0);
      avgDiscountPercent30d = Math.round(totalDiscountPct / discountedCount);
    }

    // Top discount approver
    const approverCounts = {};
    for (const b of discountedBookings) {
      if (b.discount_approved_by) {
        approverCounts[b.discount_approved_by] = (approverCounts[b.discount_approved_by] || 0) + 1;
      }
    }
    let topDiscountApprover = null;
    let maxApprovals = 0;
    for (const [uid, count] of Object.entries(approverCounts)) {
      if (count > maxApprovals) {
        maxApprovals = count;
        topDiscountApprover = uid;
      }
    }

    // Resolve approver name if exists
    let topApproverName = null;
    if (topDiscountApprover) {
      const { data: approverProfile } = await supabase
        .from('users')
        .select('full_name')
        .eq('id', topDiscountApprover)
        .single();
      topApproverName = approverProfile?.full_name || 'Unknown';
    }

    // --- Retention Risk ---
    const allCompleted = allCustomerResult.data || [];
    const customerVisits = {};
    for (const b of allCompleted) {
      if (!b.customer_phone) continue;
      if (!customerVisits[b.customer_phone]) {
        customerVisits[b.customer_phone] = { count: 0, lastDate: b.date };
      }
      customerVisits[b.customer_phone].count += 1;
      if (b.date > customerVisits[b.customer_phone].lastDate) {
        customerVisits[b.customer_phone].lastDate = b.date;
      }
    }

    const totalCustomers = Object.keys(customerVisits).length;
    let atRiskCustomerCount = 0;
    let revenueAtRiskEstimate = 0;

    for (const [, info] of Object.entries(customerVisits)) {
      if (info.count >= 2 && info.lastDate < sixtyDaysAgo) {
        atRiskCustomerCount += 1;
        // Estimate: avg revenue per visit * visits as potential lost revenue
        // Simplified: count past visits as proxy
        revenueAtRiskEstimate += info.count;
      }
    }

    const atRiskPercent = totalCustomers > 0 ? Math.round((atRiskCustomerCount / totalCustomers) * 100) : 0;

    // Convert atRisk visit-count to estimated revenue (avg booking value from last 30d)
    const avgBookingValue = total30d > 0
      ? last30dBookings.reduce((s, b) => s + (Number(b.base_amount) || 0), 0) / total30d
      : 0;
    revenueAtRiskEstimate = Math.round(revenueAtRiskEstimate * avgBookingValue);

    return {
      data: {
        unpaidRisk: {
          totalUnpaidAmount,
          unpaidCount,
          unpaidPercent,
        },
        cancellationRisk: {
          cancellationRate7d,
          noShowRate7d,
          deltaVsPrevious7d,
        },
        discountRisk: {
          avgDiscountPercent30d,
          discountedBookingPercent,
          topDiscountApprover: topApproverName,
        },
        retentionRisk: {
          atRiskCustomerCount,
          atRiskPercent,
          revenueAtRiskEstimate,
        },
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getRiskIndicators error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 10F-2: Dentist Attendance API (Read + Write)
// ============================================================

const VALID_ATTENDANCE_STATUSES = ['Present', 'Absent', 'Annual Leave', 'Sick Leave', 'Day Off'];

// Statuses that mean the staffer isn't working that day — not deducted from salary (see
// migration-151) and block booking assignment for the date, same as the legacy 'Leave' value
// (kept in the DB enum for historical rows but no longer offered as an entry option).
export const LEAVE_LIKE_ATTENDANCE_STATUSES = ['Leave', 'Annual Leave', 'Sick Leave', 'Day Off'];

// Paid-leave caps, per calendar year (Jan 1 – Dec 31 of the payroll period's year): Sick Leave
// and Annual Leave are only free of deduction up to these many days per year — anything beyond
// is deducted like Absent. Legacy 'Leave' rows and 'Day Off' are uncapped (always paid) — we
// can't retroactively split old 'Leave' rows into sick/annual, and Day Off has no cap per the
// 2026-09-03 spec. Bump these two numbers if the policy changes.
const SICK_LEAVE_PAID_CAP_DAYS = 14;
const ANNUAL_LEAVE_PAID_CAP_DAYS = 18;

// dentist_attendance.check_in_time/check_out_time are timestamptz columns, but the UI only
// ever deals with a plain "HH:MM" clock time (a native <input type="time">, no date picker of
// its own — the date is the attendance page's date filter). These two helpers bridge that gap
// in the Nepal business timezone, matching the `+05:45` offset pattern already used elsewhere
// in this file (e.g. the collections date-range boundary above) rather than trusting the
// Postgres session timezone.
function combineDateTimeKathmandu(date, time) {
  if (!date || !time) return null;
  return `${date}T${time}:00+05:45`;
}

function formatTimeKathmandu(isoTimestamp) {
  if (!isoTimestamp) return null;
  return new Date(isoTimestamp).toLocaleTimeString('en-GB', {
    timeZone: 'Asia/Kathmandu', hour: '2-digit', minute: '2-digit', hour12: false,
  });
}

/**
 * Fetch attendance for all active dentists for a specific branch + date.
 * Dentists without a record get status = null.
 */
export async function fetchAttendance({ branchId, date }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const targetDate = date || new Date().toISOString().split('T')[0];

    // Parallel: active dentists + attendance records. Attendance is one record per
    // (dentist_id, date) globally — not scoped by branch_id — so it's fetched unfiltered
    // by branch (a status marked at a dentist's prior branch earlier the same day still
    // shows up here) and joined in-memory against the branch-scoped dentist list below.
    let dentistsQuery = supabase
      .from('dentists')
      .select('id, name, is_treatment_staff')
      .eq('is_active', true)
      .order('name');
    dentistsQuery = withBranch(dentistsQuery, branchId);
    const attendanceQuery = supabase
      .from('dentist_attendance')
      .select('dentist_id, status, check_in_time, check_out_time, notes')
      .eq('date', targetDate);
    const [dentistsResult, attendanceResult] = await Promise.all([dentistsQuery, attendanceQuery]);
    if (dentistsResult.error) throw dentistsResult.error;
    if (attendanceResult.error) throw attendanceResult.error;

    const dentists = dentistsResult.data || [];
    const attendanceRows = attendanceResult.data || [];

    // Index attendance by dentist_id
    const attendanceMap = {};
    for (const row of attendanceRows) {
      attendanceMap[row.dentist_id] = row;
    }

    // Merge
    const merged = dentists.map(t => {
      const att = attendanceMap[t.id];
      return {
        dentistId: t.id,
        dentistName: t.name,
        isTreatmentStaff: t.is_treatment_staff !== false,
        status: att?.status || null,
        checkInTime: formatTimeKathmandu(att?.check_in_time),
        checkOutTime: formatTimeKathmandu(att?.check_out_time),
        notes: att?.notes || null,
      };
    });

    return { data: merged, error: null };
  } catch (error) {
    console.error('[API] fetchAttendance error:', error.message);
    return { data: null, error };
  }
}

/**
 * Fetch today's attendance record for an arbitrary set of dentist IDs, regardless of their
 * current branch_id — for staff who no longer match a branch-scoped fetchAttendance() query
 * (e.g. moved to a different branch) but may still have checked in earlier today.
 */
export async function fetchAttendanceByDentistIds({ dentistIds, date }) {
  try {
    if (!dentistIds || dentistIds.length === 0) return { data: {}, error: null };

    const targetDate = date || new Date().toISOString().split('T')[0];

    const { data, error } = await supabase
      .from('dentist_attendance')
      .select('dentist_id, status, check_in_time, check_out_time, notes')
      .eq('date', targetDate)
      .in('dentist_id', dentistIds);

    if (error) throw error;

    const map = {};
    (data || []).forEach(row => {
      map[row.dentist_id] = {
        status: row.status || null,
        checkInTime: formatTimeKathmandu(row.check_in_time),
        checkOutTime: formatTimeKathmandu(row.check_out_time),
        notes: row.notes || null,
      };
    });

    return { data: map, error: null };
  } catch (error) {
    console.error('[API] fetchAttendanceByDentistIds error:', error.message);
    return { data: null, error };
  }
}

/**
 * Create or update attendance for a dentist on a date.
 * Uses INSERT-first, UPDATE on UNIQUE violation.
 * Lets DB trigger enforce closed-day lock (P0004).
 */
export async function markAttendance({ dentistId, date, status, checkInTime, checkOutTime, notes }) {
  try {
    // 1. Validate status
    if (!VALID_ATTENDANCE_STATUSES.includes(status)) {
      return { data: null, error: { code: 'INVALID_STATUS', message: `Status must be one of: ${VALID_ATTENDANCE_STATUSES.join(', ')}` } };
    }

    // 2. Auth + role check
    const { user, profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (profile.role === 'staff') {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Staff cannot mark attendance.' } };
    }

    // 3. Resolve dentist's branch for branch isolation
    const { data: dentist, error: dentistError } = await supabase
      .from('dentists')
      .select('id, branch_id')
      .eq('id', dentistId)
      .single();

    if (dentistError) {
      if (dentistError.code === 'PGRST116') {
        return { data: null, error: { code: 'DENTIST_NOT_FOUND', message: 'Dentist not found.' } };
      }
      throw dentistError;
    }

    // 4. Branch isolation: manager can only mark in own branch
    if (profile.role === 'manager' && dentist.branch_id !== profile.branch_id) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'You can only mark attendance for dentists in your branch.' } };
    }

    const targetDate = date || new Date().toISOString().split('T')[0];

    const row = {
      branch_id: dentist.branch_id,
      dentist_id: dentistId,
      date: targetDate,
      status,
      check_in_time: combineDateTimeKathmandu(targetDate, checkInTime),
      check_out_time: combineDateTimeKathmandu(targetDate, checkOutTime),
      notes: notes || null,
      marked_by: user.id,
      source: 'manager',
    };

    // 5. Try INSERT first
    const { data: inserted, error: insertError } = await supabase
      .from('dentist_attendance')
      .insert(row)
      .select('id')
      .single();

    if (!insertError) {
      return { data: { success: true, id: inserted.id }, error: null };
    }

    // 6. UNIQUE violation → UPDATE existing row
    if (insertError.code === '23505') {
      const { data: updated, error: updateError } = await supabase
        .from('dentist_attendance')
        .update({
          status,
          check_in_time: combineDateTimeKathmandu(targetDate, checkInTime),
          check_out_time: combineDateTimeKathmandu(targetDate, checkOutTime),
          notes: notes || null,
          marked_by: user.id,
          source: 'manager',
        })
        .eq('dentist_id', dentistId)
        .eq('date', targetDate)
        .select('id')
        .single();

      if (updateError) {
        // Check for day-locked trigger
        if (updateError.code === 'P0004' || (updateError.message && updateError.message.includes('ATTENDANCE_DAY_LOCKED'))) {
          return { data: null, error: { code: 'ATTENDANCE_DAY_LOCKED', message: 'This day has been closed. Attendance cannot be modified.' } };
        }
        throw updateError;
      }

      return { data: { success: true, id: updated.id }, error: null };
    }

    // 7. Check for day-locked trigger on INSERT
    if (insertError.code === 'P0004' || (insertError.message && insertError.message.includes('ATTENDANCE_DAY_LOCKED'))) {
      return { data: null, error: { code: 'ATTENDANCE_DAY_LOCKED', message: 'This day has been closed. Attendance cannot be modified.' } };
    }

    throw insertError;
  } catch (error) {
    console.error('[API] markAttendance error:', error.message);
    return { data: null, error: { code: 'UNKNOWN_ERROR', message: error.message || 'An unexpected error occurred.' } };
  }
}

/**
 * Return attendance summary for dashboard display.
 */
export async function fetchAttendanceSummary({ branchId, date }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const targetDate = date || new Date().toISOString().split('T')[0];

    // Attendance is keyed by (dentist_id, date) globally, not branch_id, so it's fetched
    // unfiltered by branch (in parallel with the dentist list) and joined in-memory against
    // the resolved dentist_id set — a status marked at a prior branch still counts this way.
    let dentistsQuery = supabase
      .from('dentists')
      .select('id')
      .eq('is_active', true);
    dentistsQuery = withBranch(dentistsQuery, branchId);
    const attendanceQuery = supabase
      .from('dentist_attendance')
      .select('dentist_id, status')
      .eq('date', targetDate);
    const [dentistsResult, attendanceResult] = await Promise.all([dentistsQuery, attendanceQuery]);
    if (dentistsResult.error) throw dentistsResult.error;
    if (attendanceResult.error) throw attendanceResult.error;

    const dentistIds = new Set((dentistsResult.data || []).map(t => t.id));
    const totalDentists = dentistIds.size;
    const records = (attendanceResult.data || []).filter(r => dentistIds.has(r.dentist_id));

    let presentCount = 0;
    let absentCount = 0;
    let leaveCount = 0;
    let halfDayCount = 0;

    for (const r of records) {
      if (r.status === 'Present') presentCount++;
      else if (r.status === 'Absent') absentCount++;
      else if (LEAVE_LIKE_ATTENDANCE_STATUSES.includes(r.status)) leaveCount++;
      else if (r.status === '1st-Half Day' || r.status === '2nd-Half Day') halfDayCount++;
    }

    const attendanceRate = totalDentists > 0
      ? Math.round((presentCount / totalDentists) * 100)
      : 0;

    return {
      data: {
        totalDentists,
        presentCount,
        absentCount,
        leaveCount,
        halfDayCount,
        attendanceRate,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchAttendanceSummary error:', error.message);
    return { data: null, error };
  }
}

/**
 * Attendance report over a date range (inclusive).
 * Aggregates per-staff and overall counts of Present/Absent/Leave/Half Day.
 */
export async function fetchAttendanceReport({ branchId, startDate, endDate }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    if (!startDate || !endDate) {
      return { data: null, error: { code: 'RANGE_REQUIRED', message: 'Start and end dates are required.' } };
    }

    // Attendance is keyed by (dentist_id, date) globally, not branch_id, so it's fetched
    // unfiltered by branch (in parallel with the dentist list) and joined in-memory against
    // the resolved dentist_id set — a status marked at a prior branch still counts this way.
    let dentistsQuery = supabase
      .from('dentists')
      .select('id, name, is_treatment_staff')
      .eq('is_active', true)
      .order('name');
    dentistsQuery = withBranch(dentistsQuery, branchId);
    const attendanceQuery = supabase
      .from('dentist_attendance')
      .select('dentist_id, date, status')
      .gte('date', startDate)
      .lte('date', endDate);
    const [dentistsResult, attendanceResult] = await Promise.all([dentistsQuery, attendanceQuery]);
    if (dentistsResult.error) throw dentistsResult.error;
    if (attendanceResult.error) throw attendanceResult.error;

    const dentists = dentistsResult.data || [];
    const dentistIdSet = new Set(dentists.map(t => t.id));
    const records = (attendanceResult.data || []).filter(r => dentistIdSet.has(r.dentist_id));

    const emptyCounts = () => ({ present: 0, absent: 0, leave: 0, halfDay: 0, marked: 0 });
    const bump = (acc, status) => {
      switch (status) {
        case 'Present': acc.present++; acc.marked++; break;
        case 'Absent': acc.absent++; acc.marked++; break;
        case '1st-Half Day':
        case '2nd-Half Day': acc.halfDay++; acc.marked++; break;
        default:
          if (LEAVE_LIKE_ATTENDANCE_STATUSES.includes(status)) { acc.leave++; acc.marked++; }
          break;
      }
    };

    // Per-dentist aggregation
    const perStaffMap = {};
    for (const t of dentists) {
      perStaffMap[t.id] = {
        dentistId: t.id,
        dentistName: t.name,
        isTreatmentStaff: t.is_treatment_staff !== false,
        ...emptyCounts(),
      };
    }

    const totals = emptyCounts();
    for (const r of records) {
      const acc = perStaffMap[r.dentist_id];
      if (acc) bump(acc, r.status);
      bump(totals, r.status);
    }

    const perStaff = Object.values(perStaffMap).map((s) => ({
      ...s,
      attendanceRate: s.marked > 0 ? Math.round((s.present / s.marked) * 100) : 0,
    }));

    const overallRate = totals.marked > 0
      ? Math.round((totals.present / totals.marked) * 100)
      : 0;

    return {
      data: {
        startDate,
        endDate,
        totalStaff: dentists.length,
        totals: { ...totals, attendanceRate: overallRate },
        perStaff,
        // Raw per-day records for the calendar grid view.
        dayRecords: records.map((r) => ({
          dentistId: r.dentist_id,
          date: r.date,
          status: r.status,
        })),
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchAttendanceReport error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Phase 10D-5: Dentist Performance Index (Read-Only)
// ============================================================

// Grace window before a check-in/check-out counts as "late"/"early" against the branch's
// open_time/close_time — attendance is marked to the minute but a few minutes of slack avoids
// flagging normal clock variance as a lateness event.
const ATTENDANCE_GRACE_MINUTES = 10;

// Stable identity for de-duplicating a booking's customer even when customer_id is null
// (walk-in/guest bookings — bookings.customer_id is nullable, migration-412-ish ALTER).
// Phone is preferred over customer_id: customers.phone is enforced unique per org
// (customers_org_nphone_uniq), so it's a more reliable identity than customer_id when the SAME
// person has one booking linked to their profile and another walk-in booking that staff never
// matched to it (common in practice) — keying on customer_id there would double-count one
// person as two "customers attended".
function bookingCustomerKey(b) {
  const normalizedPhone = (b.customer_phone || '').replace(/\D/g, '');
  if (normalizedPhone) return `phone:${normalizedPhone}`;
  if (b.customer_id) return `id:${b.customer_id}`;
  return `name:${(b.customer_name || '').trim().toLowerCase()}`;
}

// Shared per-dentist metric computation — used by both the bulk getDentistPerformance table
// and the single-dentist getDentistOverview, so the two views can never drift apart for the
// same period (see migration/plan note: "data consistency" requirement).
//
// `bookings` must already be filtered to this dentist + period + status IN
// ('Confirmed','In-Progress','Completed'). `attendanceRows` must already be filtered to this
// dentist + period, selecting at least `status, check_in_time, check_out_time`.
// `dayWindowMinutes` is the branch's operating window (close_time - open_time) in minutes.
function daysInPeriodInclusive(startDate, endDate) {
  return Math.max(1, Math.round((new Date(endDate) - new Date(startDate)) / 86400000) + 1);
}

// periodDays: total calendar days in the requested range — used ONLY as a fallback when a
// dentist has zero attendance rows at all for the period (branches that don't mark
// attendance rigorously would otherwise show 0% utilization for everyone, which both hides
// real utilization and unfairly zeroes out 15% of performanceScore's weighting).
export function computeDentistMetrics(bookings, attendanceRows, dayWindowMinutes, periodDays) {
  const completed = bookings.filter(b => b.status === 'Completed');
  const treatmentsCompleted = completed.length;
  const totalAssigned = bookings.length;

  const paidBookings = completed.filter(b => b.payment_status === 'paid');
  const paidRevenue = paidBookings.reduce((sum, b) => sum + (Number(b.final_amount) || 0), 0);
  const completionRate = totalAssigned > 0 ? treatmentsCompleted / totalAssigned : 0;
  const avgRevenuePerBooking = treatmentsCompleted > 0 ? Math.round(paidRevenue / treatmentsCompleted) : 0;

  const attendedCustomers = new Set(completed.map(bookingCustomerKey));
  const assignedCustomers = new Set(bookings.map(bookingCustomerKey));
  const customersAttended = attendedCustomers.size;
  const customersAssigned = assignedCustomers.size;
  // "Not attended" must only count appointments that have actually already happened — a
  // Confirmed booking scheduled later today/this week hasn't failed to be attended, it just
  // hasn't occurred yet. Using start_datetime (a real timestamptz) rather than customersAssigned
  // - customersAttended avoids mislabeling upcoming bookings as no-shows.
  const now = Date.now();
  const notAttendedCustomers = new Set(
    bookings
      .filter(b => b.status !== 'Completed' && b.start_datetime && new Date(b.start_datetime).getTime() <= now)
      .map(bookingCustomerKey)
  );
  for (const key of attendedCustomers) notAttendedCustomers.delete(key);
  const notAttended = notAttendedCustomers.size;

  const occupiedMinutes = completed.reduce((sum, b) => sum + (b.treatment_duration_snapshot || 0), 0);
  const avgTreatmentDurationMinutes = treatmentsCompleted > 0 ? Math.round(occupiedMinutes / treatmentsCompleted) : 0;

  // Actual worked minutes: real check-in→check-out span where recorded, else fall back to the
  // branch's scheduled window for that day (full for Present, half for Half-day) — same
  // fallback the pre-existing utilization calc used, just now exposed as its own number.
  let workedMinutes = 0;
  let attendedDaysTotal = 0;
  let presentOrHalfDays = 0;
  for (const a of attendanceRows) {
    attendedDaysTotal += 1;
    const isHalf = a.status === '1st-Half Day' || a.status === '2nd-Half Day';
    if (a.status !== 'Present' && !isHalf) continue;
    presentOrHalfDays += 1;
    const dayWindow = isHalf ? dayWindowMinutes / 2 : dayWindowMinutes;
    if (a.check_in_time && a.check_out_time) {
      const span = (new Date(a.check_out_time) - new Date(a.check_in_time)) / 60000;
      workedMinutes += Math.max(0, span);
    } else {
      workedMinutes += dayWindow;
    }
  }
  // No attendance marked at all for the period — assume the full period was worked rather
  // than reporting 0h/0% (matches the pre-refactor behavior this replaced).
  if (attendedDaysTotal === 0 && periodDays > 0) {
    workedMinutes = periodDays * dayWindowMinutes;
  }
  const attendanceRate = attendedDaysTotal > 0 ? presentOrHalfDays / attendedDaysTotal : 1;

  const workedHours = Math.round((workedMinutes / 60) * 10) / 10;
  const occupiedHours = Math.round((occupiedMinutes / 60) * 10) / 10;
  // Utilization = Occupied Time ÷ Actual Worked Time × 100 (capped at 100 for display safety).
  const utilizationRate = workedMinutes > 0 ? Math.round(Math.min(occupiedMinutes / workedMinutes, 1) * 100) : 0;

  return {
    treatmentsCompleted,
    completedBookings: treatmentsCompleted,
    totalAssigned,
    paidRevenue,
    completionRate: Math.round(completionRate * 100),
    avgRevenuePerBooking,
    attendanceRate: Math.round(attendanceRate * 100),
    customersAttended,
    customersAssigned,
    notAttended,
    workedHours,
    occupiedHours,
    utilizationRate,
    avgTreatmentDurationMinutes,
  };
}

export async function getDentistPerformance({ branchId, fromDate, toDate }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }

    const overall = isOverallBranch(branchId);
    const today = new Date().toISOString().split('T')[0];
    const endDate = toDate || today;
    const startDate = fromDate || new Date(new Date(endDate).getTime() - 30 * 86400000).toISOString().split('T')[0];

    // 1. Fetch active dentists + branch hours.
    // Overall: build a branch_id → operating-window map across the org instead of one branch row.
    let dentistsQuery = supabase
      .from('dentists')
      .select(overall ? 'id, name, gender, specialties, branch_id' : 'id, name, gender, specialties')
      .eq('is_active', true)
      .order('name');
    dentistsQuery = withBranch(dentistsQuery, branchId);
    const branchQuery = overall
      ? supabase.from('branches').select('id, open_time, close_time')
      : supabase.from('branches').select('open_time, close_time').eq('id', resolveBranchId(branchId)).single();
    const [dentistsResult, branchResult] = await Promise.all([
      dentistsQuery,
      branchQuery,
    ]);

    if (dentistsResult.error) throw dentistsResult.error;
    if (branchResult.error) throw branchResult.error;

    const dentists = dentistsResult.data || [];
    if (dentists.length === 0) {
      return { data: { dentists: [], periodStart: startDate, periodEnd: endDate }, error: null };
    }

    let operatingMinutesPerDay = 0;
    const branchWindow = {};
    if (overall) {
      for (const br of (branchResult.data || [])) {
        branchWindow[br.id] = timeToMinutes(br.close_time) - timeToMinutes(br.open_time);
      }
    } else {
      const openMin = timeToMinutes(branchResult.data.open_time);
      const closeMin = timeToMinutes(branchResult.data.close_time);
      operatingMinutesPerDay = closeMin - openMin;
    }

    // Operating minutes per day for a given dentist's branch.
    const dayWindowFor = (bid) => overall ? (branchWindow[bid] || 0) : operatingMinutesPerDay;

    const dentistIds = dentists.map(t => t.id);

    // 2. Fetch bookings + attendance in parallel
    let bookingsQuery = supabase
      .from('bookings')
      .select('dentist_id, status, payment_status, final_amount, treatment_duration_snapshot, customer_id, customer_name, customer_phone, start_datetime')
      .gte('date', startDate)
      .lte('date', endDate)
      .in('dentist_id', dentistIds)
      .in('status', ['Confirmed', 'In-Progress', 'Completed']);
    bookingsQuery = withBranch(bookingsQuery, branchId);
    // Not branch-scoped: already filtered to this branch's dentistIds above,
    // and dentist_attendance is keyed by (dentist_id, date) globally — an
    // extra branch_id filter here would drop rows marked at a different branch earlier the same day.
    const attendanceQuery = supabase
      .from('dentist_attendance')
      .select('dentist_id, status, check_in_time, check_out_time')
      .gte('date', startDate)
      .lte('date', endDate)
      .in('dentist_id', dentistIds);
    const [bookingsResult, attendanceResult] = await Promise.all([
      bookingsQuery,
      attendanceQuery,
    ]);

    if (bookingsResult.error) throw bookingsResult.error;
    // Attendance errors are non-fatal
    const allBookings = bookingsResult.data || [];
    const allAttendance = (!attendanceResult.error && attendanceResult.data) || [];

    // 3. Aggregate per dentist
    const bookingsByDentist = {};
    const attendanceByDentist = {};

    for (const t of dentists) {
      bookingsByDentist[t.id] = [];
      attendanceByDentist[t.id] = [];
    }

    for (const b of allBookings) {
      if (bookingsByDentist[b.dentist_id]) {
        bookingsByDentist[b.dentist_id].push(b);
      }
    }

    for (const a of allAttendance) {
      if (attendanceByDentist[a.dentist_id]) {
        attendanceByDentist[a.dentist_id].push(a);
      }
    }

    // 4. Compute metrics per dentist via the shared helper (same code path as
    // getDentistOverview, so the main table and the detail view's Overview tab never drift).
    const rawMetrics = dentists.map(t => {
      const metrics = computeDentistMetrics(
        bookingsByDentist[t.id],
        attendanceByDentist[t.id],
        dayWindowFor(t.branch_id),
        daysInPeriodInclusive(startDate, endDate)
      );

      return {
        dentistId: t.id,
        dentistName: t.name,
        gender: t.gender,
        specialties: t.specialties || [],
        ...metrics,
        _rawRevenue: metrics.paidRevenue,
      };
    });

    // 6. Normalize revenue for scoring (0–100 scale across cohort)
    const maxRevenue = Math.max(...rawMetrics.map(m => m._rawRevenue), 1);

    const scored = rawMetrics.map(m => {
      const revenueNormalized = (m._rawRevenue / maxRevenue) * 100;

      // Weighted score: Revenue 40%, Completion 25%, Attendance 20%, Utilization 15%
      const performanceScore = Math.round(
        revenueNormalized * 0.40 +
        m.completionRate * 0.25 +
        m.attendanceRate * 0.20 +
        m.utilizationRate * 0.15
      );

      const { _rawRevenue, ...rest } = m;
      return { ...rest, performanceScore: Math.max(0, Math.min(performanceScore, 100)) };
    });

    // Sort DESC by performanceScore
    scored.sort((a, b) => b.performanceScore - a.performanceScore);

    return {
      data: {
        dentists: scored,
        periodStart: startDate,
        periodEnd: endDate,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getDentistPerformance error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Dentist Performance — single-dentist drill-down (Overview/Customers/Treatments/Attendance)
// ============================================================

// One dentist's Overview-tab numbers for a period. Built on the same computeDentistMetrics
// helper as the bulk getDentistPerformance table, so the two can never show different numbers
// for the same dentist + period.
export async function getDentistOverview({ branchId, dentistId, fromDate, toDate }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    if (!dentistId) {
      return { data: null, error: { code: 'DENTIST_REQUIRED', message: 'Dentist ID is required.' } };
    }

    const today = new Date().toISOString().split('T')[0];
    const endDate = toDate || today;
    const startDate = fromDate || new Date(new Date(endDate).getTime() - 30 * 86400000).toISOString().split('T')[0];

    // Branch hours come from the branchId PARAM (resolveBranchId, same as getDentistPerformance's
    // non-overall path) — not from the dentist's live branch_id. The bookings/attendance
    // queries below are scoped by branchId via withBranch(); deriving dayWindowMinutes from the
    // dentist's current branch instead would silently use the wrong operating window if the
    // dentist has since moved to a different branch.
    const { data: branch, error: bErr } = await supabase
      .from('branches')
      .select('open_time, close_time')
      .eq('id', resolveBranchId(branchId))
      .single();
    if (bErr) throw bErr;
    const dayWindowMinutes = timeToMinutes(branch.close_time) - timeToMinutes(branch.open_time);

    let bookingsQuery = supabase
      .from('bookings')
      .select('status, payment_status, final_amount, treatment_duration_snapshot, customer_id, customer_name, customer_phone, start_datetime')
      .eq('dentist_id', dentistId)
      .gte('date', startDate)
      .lte('date', endDate)
      .in('status', ['Confirmed', 'In-Progress', 'Completed']);
    bookingsQuery = withBranch(bookingsQuery, branchId);
    let attendanceQuery = supabase
      .from('dentist_attendance')
      .select('status, check_in_time, check_out_time')
      .eq('dentist_id', dentistId)
      .gte('date', startDate)
      .lte('date', endDate);
    attendanceQuery = withBranch(attendanceQuery, branchId);

    const [bookingsResult, attendanceResult] = await Promise.all([bookingsQuery, attendanceQuery]);
    if (bookingsResult.error) throw bookingsResult.error;
    const bookings = bookingsResult.data || [];
    const attendanceRows = (!attendanceResult.error && attendanceResult.data) || [];

    const metrics = computeDentistMetrics(bookings, attendanceRows, dayWindowMinutes, daysInPeriodInclusive(startDate, endDate));

    return { data: { ...metrics, periodStart: startDate, periodEnd: endDate }, error: null };
  } catch (error) {
    console.error('[API] getDentistOverview error:', error.message);
    return { data: null, error };
  }
}

// Customers tab: one row per attended (Completed) visit, classified New/Repeat using the same
// "first-ever completed booking org-wide" definition getCustomerIntelligence uses for CRM
// loyalty tiers. Pass includeMissedCancelled to also list Cancelled/No Show appointments.
export async function getDentistCustomerHistory({ branchId, dentistId, fromDate, toDate, includeMissedCancelled = false }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    if (!dentistId) {
      return { data: null, error: { code: 'DENTIST_REQUIRED', message: 'Dentist ID is required.' } };
    }

    const today = new Date().toISOString().split('T')[0];
    const endDate = toDate || today;
    const startDate = fromDate || new Date(new Date(endDate).getTime() - 30 * 86400000).toISOString().split('T')[0];

    const statuses = includeMissedCancelled ? ['Completed', 'Cancelled', 'No Show'] : ['Completed'];

    let query = supabase
      .from('bookings')
      .select('id, customer_id, customer_name, customer_phone, treatment_name_snapshot, date, start_time, treatment_duration_snapshot, status')
      .eq('dentist_id', dentistId)
      .gte('date', startDate)
      .lte('date', endDate)
      .in('status', statuses)
      .order('date', { ascending: false })
      .order('start_time', { ascending: false });
    query = withBranch(query, branchId);

    const { data: bookings, error } = await query;
    if (error) throw error;
    const rows = bookings || [];

    // For every distinct customer_id present, find their earliest org-wide Completed booking
    // date. A booking whose date equals that earliest date is that customer's "New" visit;
    // everything else is "Repeat". No customer_id (walk-in/guest) → always "New".
    const customerIds = [...new Set(rows.map(r => r.customer_id).filter(Boolean))];
    const firstVisitByCustomer = {};
    if (customerIds.length > 0) {
      const { data: history, error: histErr } = await supabase
        .from('bookings')
        .select('customer_id, date')
        .in('customer_id', customerIds)
        .eq('status', 'Completed')
        .order('date', { ascending: true });
      if (histErr) throw histErr;
      for (const h of (history || [])) {
        if (!(h.customer_id in firstVisitByCustomer)) {
          firstVisitByCustomer[h.customer_id] = h.date;
        }
      }
    }

    const customers = rows.map(r => ({
      bookingId: r.id,
      customerId: r.customer_id,
      customerName: r.customer_name,
      customerPhone: r.customer_phone,
      treatmentName: r.treatment_name_snapshot,
      date: r.date,
      startTime: r.start_time,
      durationMinutes: r.treatment_duration_snapshot,
      status: r.status,
      customerType: r.status !== 'Completed'
        ? null
        : (!r.customer_id || firstVisitByCustomer[r.customer_id] === r.date) ? 'New' : 'Repeat',
    }));

    return { data: { customers, periodStart: startDate, periodEnd: endDate }, error: null };
  } catch (error) {
    console.error('[API] getDentistCustomerHistory error:', error.message);
    return { data: null, error };
  }
}

// Treatments tab: per-treatment Completed/Cancelled/Missed(No Show) counts, avg duration, revenue.
export async function getDentistTreatmentBreakdown({ branchId, dentistId, fromDate, toDate }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    if (!dentistId) {
      return { data: null, error: { code: 'DENTIST_REQUIRED', message: 'Dentist ID is required.' } };
    }

    const today = new Date().toISOString().split('T')[0];
    const endDate = toDate || today;
    const startDate = fromDate || new Date(new Date(endDate).getTime() - 30 * 86400000).toISOString().split('T')[0];

    let query = supabase
      .from('bookings')
      .select('treatment_name_snapshot, status, payment_status, final_amount, treatment_duration_snapshot')
      .eq('dentist_id', dentistId)
      .gte('date', startDate)
      .lte('date', endDate)
      .in('status', ['Completed', 'Cancelled', 'No Show']);
    query = withBranch(query, branchId);

    const { data: bookings, error } = await query;
    if (error) throw error;

    const byTreatment = {};
    for (const b of (bookings || [])) {
      const name = b.treatment_name_snapshot || 'Unknown Treatment';
      if (!byTreatment[name]) {
        byTreatment[name] = { treatmentName: name, completed: 0, cancelled: 0, missed: 0, revenue: 0, _durations: [] };
      }
      const s = byTreatment[name];
      if (b.status === 'Completed') {
        s.completed += 1;
        if (b.payment_status === 'paid') s.revenue += Number(b.final_amount) || 0;
        if (b.treatment_duration_snapshot) s._durations.push(b.treatment_duration_snapshot);
      } else if (b.status === 'Cancelled') {
        s.cancelled += 1;
      } else if (b.status === 'No Show') {
        s.missed += 1;
      }
    }

    const treatments = Object.values(byTreatment).map(s => ({
      treatmentName: s.treatmentName,
      completed: s.completed,
      cancelled: s.cancelled,
      missed: s.missed,
      avgDurationMinutes: s._durations.length > 0
        ? Math.round(s._durations.reduce((a, b) => a + b, 0) / s._durations.length)
        : 0,
      revenue: s.revenue,
    })).sort((a, b) => b.completed - a.completed);

    return { data: { treatments, periodStart: startDate, periodEnd: endDate }, error: null };
  } catch (error) {
    console.error('[API] getDentistTreatmentBreakdown error:', error.message);
    return { data: null, error };
  }
}

// Attendance tab: scheduled vs actual worked hours, late/early/extra/partial counts, and a
// per-day shift history. "Scheduled" = branch open→close window on Present/Half-day days (no
// shift/roster table exists in this app — see migration/plan notes). Late/early are only
// computed for full-day Present rows with recorded check-in/out, using a ±10min grace window.
export async function getDentistAttendanceDetail({ branchId, dentistId, fromDate, toDate }) {
  try {
    if (!branchId) {
      return { data: null, error: { code: 'BRANCH_REQUIRED', message: 'Branch ID is required.' } };
    }
    if (!dentistId) {
      return { data: null, error: { code: 'DENTIST_REQUIRED', message: 'Dentist ID is required.' } };
    }

    const today = new Date().toISOString().split('T')[0];
    const endDate = toDate || today;
    const startDate = fromDate || new Date(new Date(endDate).getTime() - 30 * 86400000).toISOString().split('T')[0];

    // Branch hours come from the branchId PARAM (resolveBranchId), matching what the attendance
    // query below is scoped to via withBranch() — not the dentist's live branch_id, which
    // could point elsewhere if they've since moved to a different branch (see getDentistOverview).
    const { data: branch, error: bErr } = await supabase
      .from('branches')
      .select('open_time, close_time')
      .eq('id', resolveBranchId(branchId))
      .single();
    if (bErr) throw bErr;

    const openMin = timeToMinutes(branch.open_time);
    const closeMin = timeToMinutes(branch.close_time);
    const dayWindowMinutes = closeMin - openMin;

    let query = supabase
      .from('dentist_attendance')
      .select('date, status, check_in_time, check_out_time')
      .eq('dentist_id', dentistId)
      .gte('date', startDate)
      .lte('date', endDate)
      .order('date', { ascending: true });
    query = withBranch(query, branchId);

    const { data: rows, error } = await query;
    if (error) throw error;
    const attendance = rows || [];

    let scheduledMinutes = 0;
    let workedMinutes = 0;
    let lateArrivals = 0;
    let earlyDepartures = 0;
    let extraMinutes = 0;
    let partialShifts = 0;

    const shiftHistory = attendance.map(a => {
      const isHalf = a.status === '1st-Half Day' || a.status === '2nd-Half Day';
      const isWorkDay = a.status === 'Present' || isHalf;
      const dayWindow = isHalf ? dayWindowMinutes / 2 : dayWindowMinutes;

      const checkInTime = formatTimeKathmandu(a.check_in_time);
      const checkOutTime = formatTimeKathmandu(a.check_out_time);
      let workedMin = null;
      let dayStatus = a.status;

      if (isWorkDay) {
        if (isHalf) partialShifts += 1;
        scheduledMinutes += dayWindow;

        if (a.check_in_time && a.check_out_time) {
          workedMin = Math.max(0, (new Date(a.check_out_time) - new Date(a.check_in_time)) / 60000);
        } else {
          workedMin = dayWindow;
        }
        workedMinutes += workedMin;

        if (workedMin > dayWindow) extraMinutes += workedMin - dayWindow;

        // Late/early are only derivable against the branch clock for full-day rows with BOTH a
        // real check-in AND check-out — a half-day slot isn't pinned to a fixed half of
        // open_time/close_time, and judging only one side of a partial pair (e.g. checkout
        // recorded but check-in missing) would contradict workedMin above, which itself only
        // uses the real span when both timestamps are present (falling back to the full
        // scheduled window otherwise) — flagging "Early departure" against that fallback would
        // show a self-contradicting "Worked: <full day> · Early departure" row.
        let flagged = false;
        const hasFullPair = !isHalf && a.check_in_time && a.check_out_time;
        if (hasFullPair && timeToMinutes(checkInTime) > openMin + ATTENDANCE_GRACE_MINUTES) {
          lateArrivals += 1;
          dayStatus = 'Late';
          flagged = true;
        }
        if (hasFullPair && timeToMinutes(checkOutTime) < closeMin - ATTENDANCE_GRACE_MINUTES) {
          earlyDepartures += 1;
          dayStatus = flagged && dayStatus === 'Late' ? 'Late' : 'Early departure';
          flagged = true;
        }
        if (!flagged) dayStatus = isHalf ? a.status : (hasFullPair ? 'On time' : a.status);
      }

      return {
        date: a.date,
        scheduledHours: Math.round((dayWindow / 60) * 10) / 10,
        checkIn: checkInTime,
        checkOut: checkOutTime,
        workedHours: workedMin !== null ? Math.round((workedMin / 60) * 10) / 10 : null,
        status: dayStatus,
      };
    });

    return {
      data: {
        scheduledHours: Math.round((scheduledMinutes / 60) * 10) / 10,
        actualWorkedHours: Math.round((workedMinutes / 60) * 10) / 10,
        lateArrivals,
        earlyDepartures,
        extraHours: Math.round((extraMinutes / 60) * 10) / 10,
        partialShifts,
        shiftHistory,
        periodStart: startDate,
        periodEnd: endDate,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getDentistAttendanceDetail error:', error.message);
    return { data: null, error };
  }
}

// Manager's accessible branches: their primary users.branch_id plus any
// additional grants in user_branches (migration-063). Staff stay single-branch.
export async function fetchManagerBranches() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError || !profile?.id) {
      console.warn('[API] fetchManagerBranches: skipped — no profile. authError:', authError);
      return { data: [], error: null };
    }

    const { data: grants, error } = await supabase
      .from('user_branches')
      .select('branches(id, name, address, phone, is_active)')
      .eq('user_id', profile.id);

    if (error) throw error;

    const byId = new Map();
    for (const g of grants || []) {
      if (g.branches) byId.set(g.branches.id, g.branches);
    }

    // Primary branch isn't embedded on `profile` (getAuthenticatedUser only
    // selects branch_id) — fetch it directly so it doesn't render blank/"(Inactive)".
    if (profile.branch_id && !byId.has(profile.branch_id)) {
      const { data: primaryBranch } = await supabase
        .from('branches')
        .select('id, name, address, phone, is_active')
        .eq('id', profile.branch_id)
        .single();
      if (primaryBranch) byId.set(primaryBranch.id, primaryBranch);
    }

    return { data: Array.from(byId.values()).sort((a, b) => (a.name || '').localeCompare(b.name || '')), error: null };
  } catch (error) {
    console.error('[API] fetchManagerBranches error:', error.message);
    return { data: [], error };
  }
}

export async function fetchAllBranches() {
  try {
    // Get authenticated user's org_id for tenant isolation
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError || !profile?.org_id) {
      console.warn('[API] fetchAllBranches: skipped — no org_id. authError:', authError);
      return { data: [], error: null };
    }

    const { data, error } = await supabase
      .from('branches')
      .select('id, name, address, phone, is_active')
      .eq('org_id', profile.org_id)
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchAllBranches error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Customer-Facing Tenant-Isolated Queries
// ============================================================

/**
 * Fetch organization by slug (for customer-facing booking)
 * Includes industry configuration for terminology
 */
export async function fetchOrganizationBySlug(slug) {
  try {
    const { data, error } = await supabase
      .from('organizations')
      .select(`
        id,
        name,
        code,
        slug,
        owner_email,
        timezone,
        currency,
        is_active
      `)
      .eq('slug', slug)
      .eq('is_active', true)
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchOrganizationBySlug error:', error.message);
    return { data: null, error };
  }
}

/**
 * Fetch branches for a specific organization (customer-facing)
 */
export async function fetchBranchesByOrgId(orgId) {
  try {
    const { data, error } = await supabase
      .from('branches')
      .select('id, name, address, phone, is_active')
      .eq('org_id', orgId)
      .eq('is_active', true)
      .order('name');

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchBranchesByOrgId error:', error.message);
    return { data: null, error };
  }
}

/**
 * Fetch treatments for a specific organization (customer-facing)
 */
export async function fetchTreatmentsByOrgId(orgId, branchId) {
  try {
    const { data, error } = await supabase
      .from('treatments')
      .select('id, name, duration_minutes, price_npr, description, image_url, category')
      .eq('org_id', orgId)
      .eq('is_active', true)
      .order('name');

    if (error) throw error;

    if (branchId && data) {
      const { data: branch } = await supabase
        .from('branches')
        .select('excluded_treatment_categories')
        .eq('id', branchId)
        .single();
      const excluded = branch?.excluded_treatment_categories;
      if (excluded?.length > 0) {
        return { data: data.filter(s => !excluded.includes(s.category)), error: null };
      }
    }

    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchTreatmentsByOrgId error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Treatment Categories Management (Manager + Admin)
// ============================================================

/**
 * Fetch all categories for management (manager/admin view)
 */
export async function fetchCategoriesForManagement() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can manage categories.' } };
    }

    // Filter by user's organization for tenant isolation
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    // Get categories with treatment count - filtered by org
    const { data: categories, error } = await supabase
      .from('treatment_categories')
      .select('id, name, description, is_active, display_order, created_at')
      .eq('org_id', profile.org_id)
      .order('display_order', { ascending: true });

    if (error) throw error;

    // Get treatment counts per category - filtered by org
    const { data: treatments } = await supabase
      .from('treatments')
      .select('category')
      .eq('org_id', profile.org_id);

    const treatmentCounts = {};
    (treatments || []).forEach(s => {
      const cat = s.category || 'Other';
      treatmentCounts[cat] = (treatmentCounts[cat] || 0) + 1;
    });

    // Merge counts into categories
    const categoriesWithCounts = (categories || []).map(cat => ({
      ...cat,
      treatment_count: treatmentCounts[cat.name] || 0
    }));

    return { data: categoriesWithCounts, error: null };
  } catch (error) {
    console.error('[API] fetchCategoriesForManagement error:', error.message);
    return { data: null, error };
  }
}

/**
 * Fetch active categories for dropdowns (org-scoped)
 */
export async function fetchActiveCategories() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    const { data, error } = await supabase
      .from('treatment_categories')
      .select('id, name')
      .eq('org_id', profile.org_id)
      .eq('is_active', true)
      .order('display_order', { ascending: true });

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchActiveCategories error:', error.message);
    return { data: null, error };
  }
}

/**
 * Create a new category
 */
export async function createCategory({ name, description }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can create categories.' } };
    }

    if (!name || !name.trim()) {
      return { data: null, error: { code: 'VALIDATION', message: 'Category name is required.' } };
    }

    // Get max display_order
    const { data: maxOrder } = await supabase
      .from('treatment_categories')
      .select('display_order')
      .order('display_order', { ascending: false })
      .limit(1)
      .single();

    const nextOrder = (maxOrder?.display_order || 0) + 1;

    const { data, error } = await supabase
      .from('treatment_categories')
      .insert({
        name: name.trim(),
        description: description?.trim() || null,
        display_order: nextOrder,
        is_active: true,
        org_id: profile.org_id,
      })
      .select('id, name, description, is_active, display_order, created_at')
      .single();

    if (error) {
      if (error.code === '23505') {
        return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A category with this name already exists.' } };
      }
      throw error;
    }
    return { data, error: null };
  } catch (error) {
    console.error('[API] createCategory error:', error.message);
    return { data: null, error };
  }
}

/**
 * Update an existing category
 */
export async function updateCategory({ categoryId, name, description }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can update categories.' } };
    }

    // Tenant isolation: ensure user has org
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    // Get old name for treatment update - verify category belongs to user's org
    const { data: oldCategory, error: catError } = await supabase
      .from('treatment_categories')
      .select('name')
      .eq('id', categoryId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .single();

    if (catError || !oldCategory) {
      return { data: null, error: { code: 'NOT_FOUND', message: 'Category not found.' } };
    }

    const oldName = oldCategory?.name;

    const updateData = {};
    if (name !== undefined) updateData.name = name.trim();
    if (description !== undefined) updateData.description = description?.trim() || null;

    const { data, error } = await supabase
      .from('treatment_categories')
      .update(updateData)
      .eq('id', categoryId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .select('id, name, description, is_active, display_order, created_at')
      .single();

    if (error) {
      if (error.code === '23505') {
        return { data: null, error: { code: 'DUPLICATE_NAME', message: 'A category with this name already exists.' } };
      }
      throw error;
    }

    // Update treatments with old category name to new name (within this org only)
    if (name && oldName && name.trim() !== oldName) {
      await supabase
        .from('treatments')
        .update({ category: name.trim() })
        .eq('category', oldName)
        .eq('org_id', profile.org_id);  // Tenant isolation filter
    }

    return { data, error: null };
  } catch (error) {
    console.error('[API] updateCategory error:', error.message);
    return { data: null, error };
  }
}

/**
 * Toggle category active status
 */
export async function toggleCategoryActive({ categoryId, isActive }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can toggle categories.' } };
    }

    // Tenant isolation: ensure user has org
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    const { data, error } = await supabase
      .from('treatment_categories')
      .update({ is_active: isActive })
      .eq('id', categoryId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .select('id, name, is_active')
      .single();

    if (error) {
      if (error.code === 'PGRST116') {
        return { data: null, error: { code: 'NOT_FOUND', message: 'Category not found.' } };
      }
      throw error;
    }
    return { data, error: null };
  } catch (error) {
    console.error('[API] toggleCategoryActive error:', error.message);
    return { data: null, error };
  }
}

/**
 * Delete a category (only if no treatments use it)
 */
export async function deleteCategory({ categoryId }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can delete categories.' } };
    }

    // Tenant isolation: ensure user has org
    if (!profile.org_id) {
      return { data: null, error: { code: 'NO_ORG', message: 'User is not associated with an organization.' } };
    }

    // Check if category exists and belongs to user's org
    const { data: category } = await supabase
      .from('treatment_categories')
      .select('name')
      .eq('id', categoryId)
      .eq('org_id', profile.org_id)  // Tenant isolation filter
      .single();

    if (!category) {
      return { data: null, error: { code: 'NOT_FOUND', message: 'Category not found.' } };
    }

    // Check if category has treatments (within this org only)
    const { count } = await supabase
      .from('treatments')
      .select('id', { count: 'exact', head: true })
      .eq('category', category.name)
      .eq('org_id', profile.org_id);  // Tenant isolation filter

    if (count > 0) {
      return { data: null, error: { code: 'HAS_TREATMENTS', message: `Cannot delete category with ${count} treatment(s). Reassign treatments first or deactivate the category.` } };
    }

    const { error } = await supabase
      .from('treatment_categories')
      .delete()
      .eq('id', categoryId)
      .eq('org_id', profile.org_id);  // Tenant isolation filter

    if (error) throw error;
    return { data: { deleted: true }, error: null };
  } catch (error) {
    console.error('[API] deleteCategory error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// PAYROLL
// ============================================================

// Returns active dentists for a branch with their current compensation config.
// Unauthenticated / non-admin callers will receive an empty array (RLS on
// staff_compensation blocks reads; dentists are returned but compensation nulled).
export async function fetchStaffCompensation(branchId) {
  try {
    let query = supabase
      .from('dentists')
      .select('id, name, position, is_treatment_staff, staff_compensation(monthly_salary, commission_rate)')
      .eq('is_active', true)
      .order('name');
    query = withBranch(query, branchId);
    const { data, error } = await query;
    if (error) throw error;
    return {
      data: (data || []).map((t) => ({
        dentistId: t.id,
        name: t.name,
        position: t.position,
        isTreatmentStaff: t.is_treatment_staff,
        monthlySalary: t.staff_compensation?.monthly_salary != null
          ? Number(t.staff_compensation.monthly_salary)
          : 0,
        commissionRate: t.staff_compensation?.commission_rate != null
          ? Number(t.staff_compensation.commission_rate)
          : 0,
      })),
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchStaffCompensation error:', error.message);
    return { data: null, error };
  }
}

// Upsert a staff member's compensation. Admin-only (enforced by RLS).
export async function setStaffCompensation({ dentistId, monthlySalary, commissionRate }) {
  try {
    const salary = Number(monthlySalary);
    const rate = Number(commissionRate);
    if (!(salary >= 0)) {
      return { data: null, error: { code: 'INVALID_VALUE', message: 'Monthly salary must be zero or more.' } };
    }
    if (!(rate >= 0) || rate > 100) {
      return { data: null, error: { code: 'INVALID_VALUE', message: 'Commission rate must be between 0 and 100.' } };
    }

    const { data: { user } } = await supabase.auth.getUser();
    const { error } = await supabase
      .from('staff_compensation')
      .upsert(
        {
          dentist_id: dentistId,
          monthly_salary: salary,
          commission_rate: rate,
          updated_by: user?.id ?? null,
          updated_at: new Date().toISOString(),
        },
        { onConflict: 'dentist_id' }
      );
    if (error) throw error;
    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] setStaffCompensation error:', error.message);
    return { data: null, error };
  }
}

// Fetch an existing payroll run + its items for a branch+month.
// periodMonth: 'YYYY-MM' string (e.g. '2026-06').
export async function getPayrollRun({ branchId, periodMonth }) {
  try {
    const firstDay = `${periodMonth}-01`;
    const { data: run, error: runErr } = await supabase
      .from('payroll_runs')
      .select('*')
      .eq('branch_id', branchId)
      .eq('period_month', firstDay)
      .maybeSingle();
    if (runErr) throw runErr;
    if (!run) return { data: null, error: null };

    const { data: items, error: itemErr } = await supabase
      .from('payroll_items')
      .select('*')
      .eq('payroll_run_id', run.id)
      .order('dentist_name');
    if (itemErr) throw itemErr;

    return {
      data: {
        run: {
          id: run.id,
          branchId: run.branch_id,
          periodMonth: run.period_month,
          status: run.status,
          totalNet: Number(run.total_net),
          generatedAt: run.generated_at,
          finalizedAt: run.finalized_at,
        },
        items: (items || []).map((i) => ({
          id: i.id,
          dentistId: i.dentist_id,
          dentistName: i.dentist_name,
          monthlySalary: Number(i.monthly_salary),
          commissionRate: Number(i.commission_rate),
          daysInMonth: i.days_in_month,
          presentDays: i.present_days,
          absentDays: Number(i.absent_days),
          halfDays: i.half_days,
          leaveDays: i.leave_days,
          unpaidLeaveDays: Number(i.unpaid_leave_days),
          attendanceDeduction: Number(i.attendance_deduction),
          treatmentRevenue: Number(i.treatment_revenue),
          treatmentCommission: Number(i.treatment_commission),
          referralCommission: Number(i.referral_commission),
          netPay: Number(i.net_pay),
        })),
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getPayrollRun error:', error.message);
    return { data: null, error };
  }
}

// Compute and persist a draft payroll run for a branch + month.
// If a draft run already exists it is deleted and regenerated.
// Blocks if a finalized run already exists for the same branch+month.
// periodMonth: 'YYYY-MM' string.
export async function generatePayroll({ branchId, periodMonth }) {
  try {
    const firstDay = `${periodMonth}-01`;
    // Parse year/month for date math
    const [year, month] = periodMonth.split('-').map(Number);
    const daysInMonth = new Date(year, month, 0).getDate();
    const lastDay = `${periodMonth}-${String(daysInMonth).padStart(2, '0')}`;

    // Check for a finalized run — if found, block.
    const { data: existing, error: checkErr } = await supabase
      .from('payroll_runs')
      .select('id, status')
      .eq('branch_id', branchId)
      .eq('period_month', firstDay)
      .maybeSingle();
    if (checkErr) throw checkErr;
    if (existing?.status === 'finalized') {
      return {
        data: null,
        error: {
          code: 'PAYROLL_FINALIZED',
          message: 'This payroll run has already been finalized and cannot be regenerated.',
        },
      };
    }

    // Delete any existing draft so we start fresh (cascade clears items).
    if (existing) {
      const { error: delErr } = await supabase
        .from('payroll_runs')
        .delete()
        .eq('id', existing.id);
      if (delErr) throw delErr;
    }

    // Fetch active dentists with compensation.
    let dentistQuery = supabase
      .from('dentists')
      .select('id, name, staff_compensation(monthly_salary, commission_rate)')
      .eq('is_active', true)
      .order('name');
    dentistQuery = withBranch(dentistQuery, branchId);
    const { data: dentists, error: tErr } = await dentistQuery;
    if (tErr) throw tErr;
    if (!dentists || dentists.length === 0) {
      return { data: null, error: { code: 'NO_STAFF', message: 'No active staff found for this branch.' } };
    }

    const dentistIds = dentists.map((t) => t.id);
    const dentistByName = {};
    for (const t of dentists) {
      dentistByName[t.name.trim().toLowerCase()] = t.id;
    }

    // Fetch attendance in the period.
    const { data: attendance, error: attErr } = await supabase
      .from('dentist_attendance')
      .select('dentist_id, status')
      .in('dentist_id', dentistIds)
      .gte('date', firstDay)
      .lte('date', lastDay);
    if (attErr) throw attErr;

    // Tally attendance per dentist.
    const attMap = {};
    for (const dentistId of dentistIds) {
      attMap[dentistId] = { present: 0, absent: 0, halfDay: 0, leave: 0 };
    }
    for (const row of (attendance || [])) {
      const t = attMap[row.dentist_id];
      if (!t) continue;
      if (row.status === 'Present') t.present += 1;
      else if (row.status === 'Absent') t.absent += 1;
      else if (row.status === '1st-Half Day' || row.status === '2nd-Half Day') t.halfDay += 1;
      else if (LEAVE_LIKE_ATTENDANCE_STATUSES.includes(row.status)) t.leave += 1;
    }

    // Sick/Annual Leave paid-day caps run per calendar year, not per pay period — so a
    // dentist's 15th sick day in June is unpaid even though June itself has plenty of paid
    // days left. Fetch the whole year up to this period's last day, split each type into
    // "before this period" vs. "in this period", and only the days that push the YTD count
    // past the cap WITHIN this period are deducted (days already over the cap before this
    // period were — or will be — deducted in the period they actually landed in).
    const yearStart = `${year}-01-01`;
    const { data: ytdLeaveRows, error: ytdErr } = await supabase
      .from('dentist_attendance')
      .select('dentist_id, status, date')
      .in('dentist_id', dentistIds)
      .in('status', ['Sick Leave', 'Annual Leave'])
      .gte('date', yearStart)
      .lte('date', lastDay);
    if (ytdErr) throw ytdErr;

    const ytdMap = {};
    for (const dentistId of dentistIds) {
      ytdMap[dentistId] = { sickBefore: 0, sickIn: 0, annualBefore: 0, annualIn: 0 };
    }
    for (const row of (ytdLeaveRows || [])) {
      const t = ytdMap[row.dentist_id];
      if (!t) continue;
      const inPeriod = row.date >= firstDay;
      if (row.status === 'Sick Leave') { if (inPeriod) t.sickIn += 1; else t.sickBefore += 1; }
      else if (row.status === 'Annual Leave') { if (inPeriod) t.annualIn += 1; else t.annualBefore += 1; }
    }

    const unpaidLeaveDaysFor = (dentistId) => {
      const t = ytdMap[dentistId];
      const overCap = (before, inPeriod, cap) =>
        Math.max(0, before + inPeriod - cap) - Math.max(0, before - cap);
      return overCap(t.sickBefore, t.sickIn, SICK_LEAVE_PAID_CAP_DAYS)
        + overCap(t.annualBefore, t.annualIn, ANNUAL_LEAVE_PAID_CAP_DAYS);
    };

    // Fetch completed+paid bookings in the period to compute treatment revenue.
    let bookingQuery = supabase
      .from('bookings')
      .select('dentist_id, final_amount, referred_by, referral_commission_type, referral_commission_value')
      .eq('status', 'Completed')
      .eq('payment_status', 'paid')
      .gte('date', firstDay)
      .lte('date', lastDay);
    bookingQuery = withBranch(bookingQuery, branchId);
    const { data: bookings, error: bErr } = await bookingQuery;
    if (bErr) throw bErr;

    // Sum treatment revenue per dentist, and referral commission per dentist name.
    const treatmentRevenueMap = {};
    const referralCommissionMap = {};
    for (const dentistId of dentistIds) {
      treatmentRevenueMap[dentistId] = 0;
      referralCommissionMap[dentistId] = 0;
    }
    for (const b of (bookings || [])) {
      if (b.dentist_id && treatmentRevenueMap[b.dentist_id] !== undefined) {
        treatmentRevenueMap[b.dentist_id] = Math.round(
          (treatmentRevenueMap[b.dentist_id] + Number(b.final_amount)) * 100
        ) / 100;
      }
      // Attribute referral commission by name match.
      if (b.referred_by) {
        const refKey = b.referred_by.trim().toLowerCase();
        const matchedId = dentistByName[refKey];
        if (matchedId !== undefined) {
          const earned = computeReferralCommission(
            b.final_amount,
            b.referral_commission_type,
            b.referral_commission_value
          );
          referralCommissionMap[matchedId] = Math.round(
            (referralCommissionMap[matchedId] + earned) * 100
          ) / 100;
        }
      }
    }

    // Build payroll items.
    const { data: { user } } = await supabase.auth.getUser();
    const itemsPayload = [];
    let totalNet = 0;

    for (const t of dentists) {
      const comp = t.staff_compensation;
      const salary = comp?.monthly_salary != null ? Number(comp.monthly_salary) : 0;
      const rate = comp?.commission_rate != null ? Number(comp.commission_rate) : 0;
      const att = attMap[t.id];
      const unpaidLeaveDays = unpaidLeaveDaysFor(t.id);
      const perDay = daysInMonth > 0 ? salary / daysInMonth : 0;
      const deduction = Math.round(perDay * (att.absent + 0.5 * att.halfDay + unpaidLeaveDays) * 100) / 100;
      const treatmentRev = treatmentRevenueMap[t.id] || 0;
      const svcCommission = Math.round(treatmentRev * (rate / 100) * 100) / 100;
      const refCommission = referralCommissionMap[t.id] || 0;
      const netPay = Math.round(
        (salary - deduction + svcCommission + refCommission) * 100
      ) / 100;
      totalNet = Math.round((totalNet + netPay) * 100) / 100;

      itemsPayload.push({
        dentist_id: t.id,
        dentist_name: t.name,
        monthly_salary: salary,
        commission_rate: rate,
        days_in_month: daysInMonth,
        present_days: att.present,
        absent_days: att.absent,
        half_days: att.halfDay,
        leave_days: att.leave,
        unpaid_leave_days: unpaidLeaveDays,
        attendance_deduction: deduction,
        treatment_revenue: treatmentRev,
        treatment_commission: svcCommission,
        referral_commission: refCommission,
        net_pay: netPay,
      });
    }

    // Insert the run.
    const { data: run, error: runErr } = await supabase
      .from('payroll_runs')
      .insert({
        branch_id: branchId,
        period_month: firstDay,
        status: 'draft',
        total_net: totalNet,
        generated_by: user?.id ?? null,
        generated_at: new Date().toISOString(),
      })
      .select()
      .single();
    if (runErr) throw runErr;

    // Insert items.
    const { error: itemErr } = await supabase
      .from('payroll_items')
      .insert(itemsPayload.map((i) => ({ ...i, payroll_run_id: run.id })));
    if (itemErr) throw itemErr;

    return getPayrollRun({ branchId, periodMonth });
  } catch (error) {
    console.error('[API] generatePayroll error:', error.message);
    return { data: null, error };
  }
}

// Finalize a payroll run. Once finalized the run and its items are immutable
// (enforced by DB trigger and this guard).
export async function finalizePayroll({ runId }) {
  try {
    const { data: run, error: fetchErr } = await supabase
      .from('payroll_runs')
      .select('id, status')
      .eq('id', runId)
      .single();
    if (fetchErr) throw fetchErr;
    if (run.status === 'finalized') {
      return {
        data: null,
        error: { code: 'PAYROLL_FINALIZED', message: 'This run is already finalized.' },
      };
    }

    const { data: { user } } = await supabase.auth.getUser();
    const { error: updateErr } = await supabase
      .from('payroll_runs')
      .update({
        status: 'finalized',
        finalized_by: user?.id ?? null,
        finalized_at: new Date().toISOString(),
      })
      .eq('id', runId);
    if (updateErr) throw updateErr;

    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] finalizePayroll error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// MEMBERSHIPS (Phase 1+2 — migration-045-memberships.sql)
// ============================================================
// Two SECURITY DEFINER fns gate every write:
//   enroll_member(p_customer_id, p_tier_id, p_initial_deposit, p_payment_mode, p_notes)
//   record_membership_transaction(p_membership_id, p_kind, p_amount, p_payment_mode,
//                                 p_booking_id, p_payment_id, p_notes)
// Reads use direct selects; RLS scopes rows to caller's org. Public marketing page
// reads membership_tiers anonymously.

// Deposit/top-up payment modes (exclude 'Membership' — you can't pay a deposit with
// your own balance). Mirrors PAYMENT_MODES above, minus 'Membership'.
export const MEMBERSHIP_DEPOSIT_MODES = ['Cash', 'Card', 'MobileBanking', 'Cheque', 'Esewa', 'Khalti'];

// Org-wide lookup-or-create for a customer. Mirrors the identity logic embedded in
// createBooking() (look up by org+phone first, then org+email; fall back to INSERT;
// re-fetch on the customers_org_nphone_uniq race per migration-036). Used by walk-in
// flows such as direct membership enrollment where there is no booking yet.
export async function findOrCreateCustomer({ orgId, branchId, fullName, phone, email, gender, dateOfBirth }) {
  try {
    if (!orgId || !branchId || !fullName) {
      return { data: null, error: { code: 'INVALID_INPUT', message: 'Org, branch, and name are required.' } };
    }
    fullName = toTitleCase(fullName);
    // Canonical E.164 so the same number always resolves to the same customer
    // regardless of formatting / country code. See src/utils/phone.js.
    const normalizedPhone = toE164(phone);
    const normalizedEmail = email ? String(email).trim().toLowerCase() : null;
    const normalizedGender = gender || null;
    const normalizedDob = dateOfBirth || null;

    // 1. Look up an existing customer in the org by phone. A family shares one phone (migration-019), so there can be several:
    //    take the member whose name matches exactly (case and spaces ignored), else the family contact, else the first.
    const sameName = (a, b) => String(a || '').trim().replace(/\s+/g, ' ').toLowerCase() === String(b || '').trim().replace(/\s+/g, ' ').toLowerCase();
    let existing = null;
    if (normalizedPhone) {
      const { data: rows } = await supabase
        .from('customers')
        .select('id, full_name, phone, email, gender, date_of_birth, family_id')
        .eq('org_id', orgId)
        .eq('phone', normalizedPhone)
        .limit(20);
      if (rows?.length) {
        existing = rows.find((r) => sameName(r.full_name, fullName)) || null;
        if (!existing) {
          const familyId = rows.find((r) => r.family_id)?.family_id;
          if (familyId) {
            const { data: fam } = await supabase.from('families').select('contact_customer_id').eq('id', familyId).maybeSingle();
            existing = rows.find((r) => r.id === fam?.contact_customer_id) || null;
          }
          existing = existing || rows[0];
        }
      }
    }
    if (!existing && normalizedEmail) {
      const { data } = await supabase
        .from('customers')
        .select('id, full_name, phone, email, gender, date_of_birth')
        .eq('org_id', orgId)
        .eq('email', normalizedEmail)
        .limit(1)
        .maybeSingle();
      existing = data;
    }

    if (existing) {
      // Refresh stale fields if the staff member retyped them.
      await supabase
        .from('customers')
        .update({
          // never rename a family member to a different typed name (that would rename the family contact)
          full_name: existing.family_id && !sameName(existing.full_name, fullName) ? existing.full_name : fullName,
          phone: normalizedPhone || existing.phone,
          email: normalizedEmail || existing.email,
          gender: normalizedGender || existing.gender,
          date_of_birth: normalizedDob || existing.date_of_birth,
        })
        .eq('id', existing.id);
      return { data: { customerId: existing.id, isNew: false }, error: null };
    }

    // 2. Create a fresh customer.
    const { data: created, error: insertErr } = await supabase
      .from('customers')
      .insert({
        org_id: orgId,
        branch_id: branchId,
        full_name: fullName,
        phone: normalizedPhone,
        email: normalizedEmail,
        gender: normalizedGender,
        date_of_birth: normalizedDob,
      })
      .select('id')
      .single();
    if (created) {
      return { data: { customerId: created.id, isNew: true }, error: null };
    }

    // 3. Race against customers_org_nphone_uniq (migration-036): re-fetch the winner.
    if (insertErr?.code === '23505' && normalizedPhone) {
      const { data } = await supabase
        .from('customers')
        .select('id')
        .eq('org_id', orgId)
        .eq('phone', normalizedPhone)
        .limit(1)
        .maybeSingle();
      if (data) return { data: { customerId: data.id, isNew: false }, error: null };
    }

    throw insertErr || new Error('Customer create failed without an error code');
  } catch (error) {
    console.error('[API] findOrCreateCustomer error:', error.message);
    return { data: null, error };
  }
}

// Create a new tier in the caller's org. Admin-only via RLS on membership_tiers.
// Caller passes a uniform shape; orgId is resolved from the authenticated profile.
export async function createMembershipTier({
  orgId,
  name,
  codePrefix,
  advanceAmount,
  validityDays = 365,
  displayOrder = 0,
  discountRules = null,
}) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!orgId)       return { data: null, error: { code: 'INVALID_INPUT', message: 'orgId is required.' } };
    if (!name?.trim())       return { data: null, error: { code: 'INVALID_INPUT', message: 'Tier name is required.' } };
    if (!codePrefix?.trim()) return { data: null, error: { code: 'INVALID_INPUT', message: 'Code prefix is required.' } };
    const amt = Number(advanceAmount);
    if (!(amt > 0)) return { data: null, error: { code: 'INVALID_INPUT', message: 'Advance amount must be greater than zero.' } };
    const days = Number(validityDays);
    if (!(days > 0)) return { data: null, error: { code: 'INVALID_INPUT', message: 'Validity days must be greater than zero.' } };

    const { data, error } = await supabase
      .from('membership_tiers')
      .insert({
        org_id: orgId,
        name: name.trim(),
        code_prefix: codePrefix.trim().toUpperCase(),
        advance_amount: amt,
        validity_days: days,
        discount_rules: discountRules || {},
        display_order: Number(displayOrder) || 0,
        is_active: true,
      })
      .select('id, org_id, name, code_prefix, advance_amount, validity_days, discount_rules, display_order, is_active')
      .single();

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createMembershipTier error:', error.message);
    return { data: null, error };
  }
}

export async function updateMembershipTier({ id, name, advanceAmount, validityDays, displayOrder, isActive, discountRules }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };
    if (!id) return { data: null, error: { code: 'INVALID_INPUT', message: 'Tier id is required.' } };

    const patch = {};
    if (name !== undefined)          patch.name = name.trim();
    if (advanceAmount !== undefined) patch.advance_amount = Number(advanceAmount);
    if (validityDays !== undefined)  patch.validity_days = Number(validityDays);
    if (displayOrder !== undefined)  patch.display_order = Number(displayOrder) || 0;
    if (isActive !== undefined)      patch.is_active = !!isActive;
    if (discountRules !== undefined) patch.discount_rules = discountRules || {};

    const { data, error } = await supabase
      .from('membership_tiers')
      .update(patch)
      .eq('id', id)
      .select('id, org_id, name, code_prefix, advance_amount, validity_days, discount_rules, display_order, is_active')
      .single();
    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateMembershipTier error:', error.message);
    return { data: null, error };
  }
}

export async function fetchMembershipTiers(orgId, { includeInactive = false } = {}) {
  try {
    let q = supabase
      .from('membership_tiers')
      .select('id, org_id, name, code_prefix, advance_amount, validity_days, discount_rules, display_order, is_active')
      .order('display_order', { ascending: true });
    if (!includeInactive) q = q.eq('is_active', true);
    if (orgId) q = q.eq('org_id', orgId);
    const { data, error } = await q;
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchMembershipTiers error:', error.message);
    return { data: null, error };
  }
}

// How much was deposited in the CURRENT wallet cycle only, not the lifetime sum
// across every renewal. `total_deposited` on `memberships` never resets on renewal
// (e.g. two 100,000 cycles read as 200,000) -- correct as a lifetime audit figure,
// wrong for "how much is this membership worth right now" display. renew_membership()
// (migration-056) marks the fresh cycle's deposit with notes containing "renewal", so
// we reset the running total whenever we hit one of those rows. Same convention as
// fetchMembershipLedgerReport's cycleDeposited below.
function computeCycleDeposited(depositTxns) {
  const cycleDeposited = new Map();
  for (const row of depositTxns) {
    const isRenewal = /renewal/i.test(row.notes || '');
    const prev = isRenewal ? 0 : (cycleDeposited.get(row.membership_id) || 0);
    cycleDeposited.set(row.membership_id, prev + Number(row.amount || 0));
  }
  return cycleDeposited;
}

// Returns memberships scoped to the caller's org (RLS) joined with tier + customer
// for list rendering. Optional client-side filters: search (name/phone), statusFilter.
export async function fetchMemberships({ search, statusFilter } = {}) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('memberships')
      .select(`
        id, org_id, customer_id, tier_id, membership_number,
        total_deposited, balance,
        activation_date, expiry_date, birthday_perk_used_at,
        notes, created_by, created_at,
        customer:customers ( id, full_name, phone, gender, date_of_birth, branch:branches ( id, name ) ),
        tier:membership_tiers ( id, name, code_prefix, advance_amount, validity_days, discount_rules )
      `)
      .order('created_at', { ascending: false });
    if (error) throw error;

    const rows = transformMemberships(data || []);

    const membershipIds = rows.map((m) => m.id);
    if (membershipIds.length > 0) {
      const { data: depositTxns, error: txnError } = await supabase
        .from('membership_transactions')
        .select('membership_id, amount, notes, created_at')
        .in('membership_id', membershipIds)
        .eq('kind', 'deposit')
        .order('created_at', { ascending: true });
      const cycleDeposited = txnError ? new Map() : computeCycleDeposited(depositTxns || []);
      rows.forEach((m) => { m.cycleDeposited = cycleDeposited.get(m.id) ?? m.totalDeposited; });
    }

    const filtered = rows.filter((m) => {
      if (statusFilter && statusFilter !== 'all' && m.status !== statusFilter) return false;
      if (search && search.trim().length > 0) {
        const q = search.trim().toLowerCase();
        const name = (m.customerName || '').toLowerCase();
        const phone = m.customerPhone || '';
        const number = (m.membershipNumber || '').toLowerCase();
        if (!name.includes(q) && !phone.includes(q) && !number.includes(q)) return false;
      }
      return true;
    });
    return { data: filtered, error: null };
  } catch (error) {
    console.error('[API] fetchMemberships error:', error.message);
    return { data: null, error };
  }
}

export async function fetchMembership(membershipId) {
  try {
    const { data, error } = await supabase
      .from('memberships')
      .select(`
        id, org_id, customer_id, tier_id, membership_number,
        total_deposited, balance,
        activation_date, expiry_date, birthday_perk_used_at,
        notes, created_by, created_at,
        customer:customers ( id, full_name, phone, gender, date_of_birth ),
        tier:membership_tiers ( id, name, code_prefix, advance_amount, validity_days, discount_rules )
      `)
      .eq('id', membershipId)
      .single();
    if (error) throw error;

    const membership = transformMembership(data);

    const { data: depositTxns, error: txnError } = await supabase
      .from('membership_transactions')
      .select('membership_id, amount, notes, created_at')
      .eq('membership_id', membershipId)
      .eq('kind', 'deposit')
      .order('created_at', { ascending: true });
    const cycleDeposited = txnError ? new Map() : computeCycleDeposited(depositTxns || []);
    membership.cycleDeposited = cycleDeposited.get(membershipId) ?? membership.totalDeposited;

    return { data: membership, error: null };
  } catch (error) {
    console.error('[API] fetchMembership error:', error.message);
    return { data: null, error };
  }
}

export async function fetchMembershipTransactions(membershipId) {
  try {
    const { data, error } = await supabase
      .from('membership_transactions')
      .select(`
        id, kind, amount, payment_mode, booking_id, payment_id,
        performed_by, notes, created_at,
        performer:users!performed_by ( id, full_name )
      `)
      .eq('membership_id', membershipId)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchMembershipTransactions error:', error.message);
    return { data: null, error };
  }
}

// Org-wide membership ledger report, powering both the Wallet Usage and
// Membership Collection pages. Replays the full ledger per membership in
// chronological order to compute two things the `memberships` table doesn't
// store directly:
//
// 1. `usage` — the point-in-time balance immediately after each deduction
//    (the `balance` column is itself SUM(amount) over ALL kinds — see the
//    membership_recompute trigger in migration-045-memberships.sql — so this
//    matches the current Memberships page's Balance exactly at the most
//    recent transaction).
//
// 2. `cycleDeposited` — how much was deposited in the CURRENT wallet cycle
//    only, not the lifetime sum across every renewal. `total_deposited` on
//    `memberships` never resets on renewal (e.g. two 100,000 cycles read as
//    200,000), which is correct as a lifetime audit figure but wrong for "how
//    much is this membership worth right now" reporting. renew_membership()
//    (migration-056) marks the fresh cycle's deposit with notes containing
//    "renewal" ('Renewal deposit') right after forfeiting the old balance —
//    the same '%renewal%' marker convention already relied on to audit
//    historical renewals in fix-membership-import-round3.sql — so we reset
//    the running deposited total whenever we hit one of those rows.
export async function fetchMembershipLedgerReport() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('membership_transactions')
      .select(`
        id, membership_id, kind, amount, notes, created_at, booking_id, voucher_payment_id,
        membership:memberships (
          membership_number,
          customer:customers ( full_name ),
          tier:membership_tiers ( name )
        ),
        booking:bookings ( treatment_name_snapshot )
      `)
      .order('membership_id', { ascending: true })
      .order('created_at', { ascending: true });
    if (error) throw error;

    const runningByMembership = new Map();
    const cycleDeposited = new Map();
    const usage = [];
    for (const row of data || []) {
      const prevBalance = runningByMembership.get(row.membership_id) || 0;
      const newBalance = prevBalance + Number(row.amount || 0);
      runningByMembership.set(row.membership_id, newBalance);

      if (row.kind === 'deposit') {
        const isRenewal = /renewal/i.test(row.notes || '');
        const prevCycleDeposited = isRenewal ? 0 : (cycleDeposited.get(row.membership_id) || 0);
        cycleDeposited.set(row.membership_id, prevCycleDeposited + Number(row.amount || 0));
      }

      if (row.kind === 'deduction') {
        usage.push({
          id: row.id,
          membershipId: row.membership_id,
          date: row.created_at,
          memberName: row.membership?.customer?.full_name || '—',
          cardNo: row.membership?.membership_number || '—',
          tierName: row.membership?.tier?.name || '—',
          // Voucher-purchase deductions have no booking to name a treatment from —
          // notes carries the per-voucher code (e.g. "Voucher purchase: NT 4326-0041"),
          // which would fragment this report into one bogus "treatment" per voucher
          // instead of grouping as a single recognizable category.
          treatment: row.voucher_payment_id ? 'Voucher purchase' : (row.booking?.treatment_name_snapshot || row.notes || 'Other'),
          amountUsed: Math.abs(Number(row.amount || 0)),
          remainingBalance: newBalance,
        });
      }
    }
    usage.sort((a, b) => new Date(b.date) - new Date(a.date));
    return { data: { usage, cycleDeposited }, error: null };
  } catch (error) {
    console.error('[API] fetchMembershipLedgerReport error:', error.message);
    return { data: null, error };
  }
}

// Fetch the most-recent membership for the customer attached to a booking.
// Returns null in `data` if the booking has no customer (walk-in) or no
// membership exists. Used by PaymentModal to surface the wallet option and
// balance banner at checkout.
export async function fetchMembershipForBooking(bookingId) {
  try {
    if (!bookingId) return { data: null, error: null };
    const { data: booking, error: bErr } = await supabase
      .from('bookings')
      .select('customer_id')
      .eq('id', bookingId)
      .single();
    if (bErr) throw bErr;
    if (!booking?.customer_id) return { data: null, error: null };
    return fetchMembershipForCustomer(booking.customer_id);
  } catch (error) {
    console.error('[API] fetchMembershipForBooking error:', error.message);
    return { data: null, error };
  }
}

// Membership status — status/tier/usable only, no balance/deposit figures
// (migration-087). Used by searchCustomers (withMembership) for the booking-creation
// tier badge (every role — the badge never needed balance in the first place).
export async function fetchMembershipStatus({ customerId } = {}) {
  try {
    if (!MEMBERSHIP_ENABLED) return { data: [], error: null };
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('list_membership_status_for_org', {
      p_customer_id: customerId || null,
    });
    if (error) throw error;
    return {
      data: (data || []).map((r) => ({
        customerId: r.customer_id,
        membershipId: r.membership_id,
        membershipNumber: r.membership_number,
        tierName: r.tier_name,
        status: r.status,
        usable: r.usable,
      })),
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchMembershipStatus error:', error.message);
    return { data: null, error };
  }
}

// Fetch the active (or pending) membership for a given customer. Returns null
// in `data` if none exists. Used by Phase 3 at the booking checkout.
export async function fetchMembershipForCustomer(customerId) {
  try {
    if (!customerId) return { data: null, error: null };
    const { data, error } = await supabase
      .from('memberships')
      .select(`
        id, org_id, customer_id, tier_id, membership_number,
        total_deposited, balance,
        activation_date, expiry_date, birthday_perk_used_at,
        notes, created_by, created_at,
        customer:customers ( id, full_name, phone, gender, date_of_birth ),
        tier:membership_tiers ( id, name, code_prefix, advance_amount, validity_days, discount_rules )
      `)
      .eq('customer_id', customerId)
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) throw error;
    return { data: data ? transformMembership(data) : null, error: null };
  } catch (error) {
    console.error('[API] fetchMembershipForCustomer error:', error.message);
    return { data: null, error };
  }
}

// Customer-session counterparts of fetchMembershipForCustomer /
// fetchMembershipTransactions — same query shape, but run against
// supabaseCustomer so RLS resolves via customer_accounts, not the staff
// users table (a customer session has no row there).
export async function getCustomerMembership(customerId) {
  try {
    if (!customerId) return { data: null, error: null };
    const { data, error } = await supabaseCustomer
      .from('memberships')
      .select(`
        id, org_id, customer_id, tier_id, membership_number,
        total_deposited, balance,
        activation_date, expiry_date, birthday_perk_used_at,
        notes, created_by, created_at,
        customer:customers ( id, full_name, phone, gender, date_of_birth ),
        tier:membership_tiers ( id, name, code_prefix, advance_amount, validity_days, discount_rules )
      `)
      .eq('customer_id', customerId)
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) throw error;
    return { data: data ? transformMembership(data) : null, error: null };
  } catch (error) {
    console.error('[API] getCustomerMembership error:', error.message);
    return { data: null, error };
  }
}

export async function getCustomerMembershipTransactions(membershipId) {
  try {
    if (!membershipId) return { data: [], error: null };
    const { data, error } = await supabaseCustomer
      .from('membership_transactions')
      .select(`
        id, kind, amount, payment_mode, booking_id, payment_id,
        performed_by, notes, created_at
      `)
      .eq('membership_id', membershipId)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] getCustomerMembershipTransactions error:', error.message);
    return { data: null, error };
  }
}

export async function enrollMember({ customerId, tierId, initialDeposit, paymentMode, notes = null, branchId = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('enroll_member', {
      p_customer_id: customerId,
      p_tier_id: tierId,
      p_initial_deposit: initialDeposit,
      p_payment_mode: paymentMode,
      p_notes: notes,
      p_branch_id: isOverallBranch(branchId) ? null : branchId,
    });
    if (error) throw error;
    capture('staff_membership_enrolled', { tier_id: tierId, initial_deposit: initialDeposit, payment_mode: paymentMode });
    return { data: { membershipId: data }, error: null };
  } catch (error) {
    console.error('[API] enrollMember error:', error.message);
    return { data: null, error };
  }
}

export async function topUpMembership({ membershipId, amount, paymentMode, notes = null, branchId = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('record_membership_transaction', {
      p_membership_id: membershipId,
      p_kind: 'deposit',
      p_amount: amount,
      p_payment_mode: paymentMode,
      p_booking_id: null,
      p_payment_id: null,
      p_notes: notes,
      p_branch_id: isOverallBranch(branchId) ? null : branchId,
    });
    if (error) throw error;
    capture('staff_membership_topup', { membership_id: membershipId, amount, payment_mode: paymentMode });
    return { data: { transactionId: data }, error: null };
  } catch (error) {
    console.error('[API] topUpMembership error:', error.message);
    return { data: null, error };
  }
}

// Renews a depleted/lapsed membership: records the deposit AND starts a fresh
// validity cycle from today (optionally on a different tier) -- unlike
// topUpMembership, which just adds to the balance without touching dates.
export async function renewMembership({ membershipId, amount, paymentMode, tierId = null, notes = null, branchId = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('renew_membership', {
      p_membership_id: membershipId,
      p_amount: amount,
      p_payment_mode: paymentMode,
      p_tier_id: tierId,
      p_notes: notes,
      p_branch_id: isOverallBranch(branchId) ? null : branchId,
    });
    if (error) throw error;
    capture('staff_membership_renewed', { membership_id: membershipId, amount, payment_mode: paymentMode, tier_id: tierId });
    return { data: { transactionId: data }, error: null };
  } catch (error) {
    console.error('[API] renewMembership error:', error.message);
    return { data: null, error };
  }
}

// Reactivates a LAPSED membership (expiry passed, balance still > 0) by moving
// the expiry date forward. Unlike renewMembership, this never touches balance/
// total_deposited/tier -- the existing wallet balance is simply made usable
// again. Only valid while the membership is actually lapsed (enforced in the RPC).
export async function extendMembership({ membershipId, newExpiryDate, notes = null, branchId = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('extend_membership', {
      p_membership_id: membershipId,
      p_new_expiry_date: newExpiryDate,
      p_notes: notes,
      p_branch_id: isOverallBranch(branchId) ? null : branchId,
    });
    if (error) throw error;
    capture('staff_membership_extended', { membership_id: membershipId, new_expiry_date: newExpiryDate });
    return { data: { transactionId: data }, error: null };
  } catch (error) {
    console.error('[API] extendMembership error:', error.message);
    return { data: null, error };
  }
}

// Used by Phase 3 (booking checkout). `amount` is the (positive) charge; the RPC
// stores it as a negative ledger row.
export async function deductMembership({ membershipId, amount, bookingId = null, paymentId = null, notes = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const negativeAmount = -Math.abs(Number(amount));
    const { data, error } = await supabase.rpc('record_membership_transaction', {
      p_membership_id: membershipId,
      p_kind: 'deduction',
      p_amount: negativeAmount,
      p_payment_mode: null,
      p_booking_id: bookingId,
      p_payment_id: paymentId,
      p_notes: notes,
    });
    if (error) throw error;
    capture('staff_membership_deducted', { membership_id: membershipId, amount: Math.abs(Number(amount)) });
    return { data: { transactionId: data }, error: null };
  } catch (error) {
    console.error('[API] deductMembership error:', error.message);
    return { data: null, error };
  }
}

export async function giftBirthdayPerk({ membershipId, notes = null, branchId = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('record_membership_transaction', {
      p_membership_id: membershipId,
      p_kind: 'birthday_perk',
      p_amount: 0,
      p_payment_mode: null,
      p_booking_id: null,
      p_payment_id: null,
      p_notes: notes,
      p_branch_id: isOverallBranch(branchId) ? null : branchId,
    });
    if (error) throw error;
    capture('staff_membership_birthday_perk', { membership_id: membershipId });
    return { data: { transactionId: data }, error: null };
  } catch (error) {
    console.error('[API] giftBirthdayPerk error:', error.message);
    return { data: null, error };
  }
}

// Admin-only correction (positive OR negative amount). The DB CHECK enforces a non-zero
// value, and the SECURITY DEFINER fn enforces the role + required note.
export async function adjustMembership({ membershipId, amount, notes, branchId = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('record_membership_transaction', {
      p_membership_id: membershipId,
      p_kind: 'adjustment',
      p_amount: amount,
      p_payment_mode: null,
      p_booking_id: null,
      p_payment_id: null,
      p_notes: notes,
      p_branch_id: isOverallBranch(branchId) ? null : branchId,
    });
    if (error) throw error;
    capture('staff_membership_adjusted', { membership_id: membershipId, amount });
    return { data: { transactionId: data }, error: null };
  } catch (error) {
    console.error('[API] adjustMembership error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// VOUCHERS (migration-071) — manager/admin only, RLS-enforced.
// ============================================================

export async function fetchVoucherTypes() {
  try {
    const { data, error } = await supabase
      .from('voucher_types')
      .select('id, name, code_prefix, standard_price, is_wallet, is_active, display_order, category')
      .eq('is_active', true)
      .order('display_order', { ascending: true });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchVoucherTypes error:', error.message);
    return { data: null, error };
  }
}

// Vouchers joined with their live balance (from the voucher_balances view, computed
// from voucher_claims — not stored, so it can't drift the way the old Excel sheet's
// hand-maintained Balance Tracking sheet did). Sorted alphabetically by guest name.
export async function fetchVouchers() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [vouchersRes, balancesRes] = await Promise.all([
      supabase
        .from('vouchers')
        .select(`
          id, voucher_code, issued_date, expiry_date, guest_name, guest_info,
          actual_price, discount_percent, total_amount_issued, remarks, created_at,
          branch:branches ( id, name ),
          voucher_type:voucher_types ( id, name, is_wallet ),
          issuer:users!issued_by ( id, full_name )
        `)
        .order('guest_name', { ascending: true }),
      supabase
        .from('voucher_balances')
        .select('voucher_id, total_claimed, remaining_balance, status, last_claim_date'),
    ]);
    if (vouchersRes.error) throw vouchersRes.error;
    if (balancesRes.error) throw balancesRes.error;

    const balanceByVoucher = new Map((balancesRes.data || []).map((b) => [b.voucher_id, b]));

    const rows = (vouchersRes.data || []).map((v) => {
      const balance = balanceByVoucher.get(v.id) || {};
      return {
        id: v.id,
        voucherCode: v.voucher_code,
        issuedDate: v.issued_date,
        expiryDate: v.expiry_date,
        guestName: v.guest_name,
        guestInfo: v.guest_info,
        branchId: v.branch?.id || null,
        branchName: v.branch?.name || '—',
        voucherTypeId: v.voucher_type?.id || null,
        voucherTypeName: v.voucher_type?.name || '—',
        isWallet: !!v.voucher_type?.is_wallet,
        actualPrice: Number(v.actual_price || 0),
        discountPercent: Number(v.discount_percent || 0),
        totalAmountIssued: Number(v.total_amount_issued || 0),
        remarks: v.remarks,
        issuedByName: v.issuer?.full_name || '—',
        totalClaimed: Number(balance.total_claimed || 0),
        remainingBalance: balance.remaining_balance != null
          ? Number(balance.remaining_balance)
          : Number(v.total_amount_issued || 0),
        status: balance.status || 'unused',
        lastClaimDate: balance.last_claim_date || null,
      };
    });

    return { data: rows, error: null };
  } catch (error) {
    console.error('[API] fetchVouchers error:', error.message);
    return { data: null, error };
  }
}

export async function issueVoucher({
  branchId, voucherTypeId, guestName, guestInfo = null, discountPercent = 0,
  actualPrice = null, issuedDate = null, expiryDate = null, remarks = null,
  customerId = null, tenders = [], voucherCode = null,
}) {
  try {
    guestName = toTitleCase(guestName);
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    // Whether an empty tenders array is valid depends on the voucher's actual
    // total (actualPrice minus discount) — a 100%-discounted voucher has
    // nothing to collect, so [] is correct there. That's the RPC's call to
    // make (issue_voucher, migration-170): it knows the resolved total,
    // this wrapper doesn't (actualPrice can be null here, falling back to
    // the voucher type's standard_price server-side). Don't duplicate/guess
    // that check here — let the RPC be the single source of truth.
    const cleanedTenders = (Array.isArray(tenders) ? tenders : [])
      .filter((t) => Number(t.amount) > 0 && t.paymentMode)
      .map((t) => ({ amount: Number(t.amount), payment_mode: t.paymentMode }));

    const { data, error } = await supabase.rpc('issue_voucher', {
      p_branch_id: branchId,
      p_voucher_type_id: voucherTypeId,
      p_guest_name: guestName,
      p_guest_info: guestInfo,
      p_discount_percent: discountPercent,
      p_actual_price: actualPrice,
      p_issued_date: issuedDate,
      p_expiry_date: expiryDate,
      p_remarks: remarks,
      p_customer_id: customerId,
      p_tenders: cleanedTenders,
      // Temporary — manual entry to match pre-printed voucher booklets.
      // See migration-139-voucher-manual-code.sql.
      p_voucher_code: voucherCode,
    });
    if (error) {
      // Cosmetic only — the RPC (issue_voucher, migration-170) is still the
      // sole authority on whether tenders are actually required (depends on
      // the resolved total); this just swaps its raw "issue_voucher: ..."
      // exception text for the friendlier client-facing wording that used to
      // come from this wrapper's own (now-removed) redundant check.
      if (error.message?.includes('at least one payment tender is required')) {
        return { data: null, error: { code: 'TENDERS_REQUIRED', message: 'At least one payment tender is required.' } };
      }
      throw error;
    }
    capture('voucher_issued', { voucher_type_id: voucherTypeId, branch_id: branchId, linked_to_customer: !!customerId });
    return { data, error: null };
  } catch (error) {
    console.error('[API] issueVoucher error:', error.message);
    return { data: null, error };
  }
}

// Admin-only quick-add for voucher types, used inline from the voucher issuance
// flow (NewVoucherModal) — no RPC needed, voucher_types RLS ("Admin can manage
// voucher types") already restricts writes to admin.
export async function createVoucherType({ orgId, name, codePrefix, standardPrice, category }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!orgId)              return { data: null, error: { code: 'INVALID_INPUT', message: 'orgId is required.' } };
    if (!name?.trim())       return { data: null, error: { code: 'INVALID_INPUT', message: 'Voucher type name is required.' } };
    if (!codePrefix?.trim()) return { data: null, error: { code: 'INVALID_INPUT', message: 'Code prefix is required.' } };
    const price = Number(standardPrice);
    if (!(price >= 0)) return { data: null, error: { code: 'INVALID_INPUT', message: 'Standard price must be zero or greater.' } };
    if (!['spa', 'salon', 'body_scrub', 'package'].includes(category)) {
      return { data: null, error: { code: 'INVALID_INPUT', message: 'Category must be one of spa, salon, body_scrub, package.' } };
    }

    const { data, error } = await supabase
      .from('voucher_types')
      .insert({
        org_id: orgId,
        name: name.trim(),
        code_prefix: codePrefix.trim().toUpperCase(),
        standard_price: price,
        category,
        is_active: true,
      })
      .select('id, name, code_prefix, standard_price, is_wallet, is_active, display_order, category')
      .single();
    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] createVoucherType error:', error.message);
    if (error.code === '23505') {
      return {
        data: null,
        error: { code: 'DUPLICATE_NAME', message: `A voucher type named "${name.trim()}" already exists.` },
      };
    }
    return { data: null, error };
  }
}

// Customer-session counterparts — run against supabaseCustomer so RLS
// resolves via customer_accounts, not the staff users/get_user_role() path
// (same pattern as getCustomerMembership / getCustomerMembershipTransactions).
export async function getCustomerVouchers(customerId) {
  try {
    if (!customerId) return { data: [], error: null };

    const { data: vouchers, error } = await supabaseCustomer
      .from('vouchers')
      .select(`
        id, voucher_code, issued_date, expiry_date, actual_price,
        discount_percent, total_amount_issued, remarks,
        voucher_type:voucher_types ( id, name, is_wallet )
      `)
      .eq('customer_id', customerId)
      .order('issued_date', { ascending: false });
    if (error) throw error;
    if (!vouchers || vouchers.length === 0) return { data: [], error: null };

    const { data: balances, error: balanceError } = await supabaseCustomer
      .from('voucher_balances')
      .select('voucher_id, total_claimed, remaining_balance, status, last_claim_date')
      .in('voucher_id', vouchers.map((v) => v.id));
    if (balanceError) throw balanceError;

    const balanceByVoucher = new Map((balances || []).map((b) => [b.voucher_id, b]));
    const merged = vouchers.map((v) => ({ ...v, ...(balanceByVoucher.get(v.id) || {}) }));
    return { data: merged, error: null };
  } catch (error) {
    console.error('[API] getCustomerVouchers error:', error.message);
    return { data: null, error };
  }
}

export async function getCustomerReferralStats(customerId) {
  try {
    if (!customerId) return { data: null, error: null };

    const { data, error } = await supabaseCustomer
      .from('customer_referrals')
      .select('id, reward_status, reward_amount, reward_type, reward_label, created_at, credited_at')
      .eq('referring_customer_id', customerId)
      .order('created_at', { ascending: false });
    if (error) throw error;

    const rows = data || [];
    const totalCredited = rows
      .filter((r) => r.reward_status === 'credited')
      .reduce((sum, r) => sum + Number(r.reward_amount || 0), 0);

    return {
      data: {
        referrals: rows,
        totalReferred: rows.length,
        totalCredited,
        pendingCount: rows.filter((r) => r.reward_status === 'pending').length,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] getCustomerReferralStats error:', error.message);
    return { data: null, error };
  }
}

export async function claimVoucher({
  voucherId, amountClaimed, redeemedDate = null, guestNameUsedBy = null,
  treatmentClaimed = null, branchClaimedId, notes = null,
}) {
  try {
    guestNameUsedBy = toTitleCase(guestNameUsedBy);
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('claim_voucher', {
      p_voucher_id: voucherId,
      p_amount_claimed: amountClaimed,
      p_redeemed_date: redeemedDate,
      p_guest_name_used_by: guestNameUsedBy,
      p_treatment_claimed: treatmentClaimed,
      p_branch_claimed_id: branchClaimedId,
      p_notes: notes,
    });
    if (error) throw error;
    capture('voucher_claimed', { voucher_id: voucherId, amount_claimed: amountClaimed });
    return { data, error: null };
  } catch (error) {
    console.error('[API] claimVoucher error:', error.message);
    return { data: null, error };
  }
}

// Voucher lookup for the booking payment screen — by code or guest name.
// Uses a SECURITY DEFINER RPC so any authenticated org member (staff
// included) can find a voucher to attach to a payment, without needing the
// broader manager/admin-only SELECT on `vouchers` itself. Only returns
// non-expired vouchers with a remaining balance > 0.
export async function searchVouchersForPayment(query) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('search_vouchers_for_payment', { p_query: query });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] searchVouchersForPayment error:', error.message);
    return { data: null, error };
  }
}

// This booking's own customer's linked voucher(s) with a remaining balance
// (migration-084/082) — auto-surfaced at checkout the same way
// fetchMembershipForBooking/fetchReferralRewardForBooking are, instead of
// requiring staff to manually search. A voucher only shows up here if it was
// linked to a customer at issuance (issue_voucher's optional p_customer_id);
// unlinked gift vouchers still rely on searchVouchersForPayment.
export async function fetchVouchersForBooking(bookingId) {
  try {
    if (!VOUCHER_ENABLED || !bookingId) return { data: [], error: null };
    const { data: booking, error: bErr } = await supabase
      .from('bookings')
      .select('customer_id')
      .eq('id', bookingId)
      .single();
    if (bErr) throw bErr;
    if (!booking?.customer_id) return { data: [], error: null };

    const { data, error } = await supabase.rpc('list_vouchers_for_customer', { p_customer_id: booking.customer_id });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchVouchersForBooking error:', error.message);
    return { data: [], error };
  }
}

// Single voucher + its live balance, for the detail/claim modal.
export async function fetchVoucher(voucherId) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [voucherRes, balanceRes] = await Promise.all([
      supabase
        .from('vouchers')
        .select(`
          id, voucher_code, issued_date, expiry_date, guest_name, guest_info,
          actual_price, discount_percent, total_amount_issued, remarks, created_at,
          branch:branches ( id, name ),
          voucher_type:voucher_types ( id, name, is_wallet ),
          issuer:users!issued_by ( id, full_name )
        `)
        .eq('id', voucherId)
        .single(),
      supabase
        .from('voucher_balances')
        .select('total_claimed, remaining_balance, status, last_claim_date')
        .eq('voucher_id', voucherId)
        .maybeSingle(),
    ]);
    if (voucherRes.error) throw voucherRes.error;

    const v = voucherRes.data;
    const balance = balanceRes.data || {};
    return {
      data: {
        id: v.id,
        voucherCode: v.voucher_code,
        issuedDate: v.issued_date,
        expiryDate: v.expiry_date,
        guestName: v.guest_name,
        guestInfo: v.guest_info,
        branchId: v.branch?.id || null,
        branchName: v.branch?.name || '—',
        voucherTypeId: v.voucher_type?.id || null,
        voucherTypeName: v.voucher_type?.name || '—',
        isWallet: !!v.voucher_type?.is_wallet,
        actualPrice: Number(v.actual_price || 0),
        discountPercent: Number(v.discount_percent || 0),
        totalAmountIssued: Number(v.total_amount_issued || 0),
        remarks: v.remarks,
        issuedByName: v.issuer?.full_name || '—',
        totalClaimed: Number(balance.total_claimed || 0),
        remainingBalance: balance.remaining_balance != null
          ? Number(balance.remaining_balance)
          : Number(v.total_amount_issued || 0),
        status: balance.status || 'unused',
        lastClaimDate: balance.last_claim_date || null,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchVoucher error:', error.message);
    return { data: null, error };
  }
}

export async function fetchVoucherClaims(voucherId) {
  try {
    const { data, error } = await supabase
      .from('voucher_claims')
      .select(`
        id, redeemed_date, guest_name_used_by, treatment_claimed, amount_claimed, notes, created_at,
        branch:branches ( id, name ),
        performer:users!performed_by ( id, full_name )
      `)
      .eq('voucher_id', voucherId)
      .order('redeemed_date', { ascending: false });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchVoucherClaims error:', error.message);
    return { data: null, error };
  }
}

// "All Voucher" dashboard: org-wide totals, status breakdown, wallet summary,
// and a per-branch table (vouchers given to each branch, and that branch's
// outstanding liability — the value still unredeemed out of what IT issued).
// Unlike the old Excel Dashboard, "amount claimed" here is never silently
// dropped by a blank branch cell — voucher_claims.branch_claimed_id is
// NOT NULL at the DB level (see migration-071), and outstanding is read
// straight off voucher_balances (computed from ALL claims against a voucher,
// regardless of which branch claimed it).
export async function fetchVoucherOverview() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [vouchersRes, balancesRes, claimsRes, branchesRes] = await Promise.all([
      supabase.from('vouchers').select(`
        id, branch_id, total_amount_issued,
        voucher_type:voucher_types ( is_wallet )
      `),
      supabase.from('voucher_balances').select('voucher_id, total_claimed, remaining_balance, status'),
      supabase.from('voucher_claims').select('branch_claimed_id, amount_claimed'),
      supabase.from('branches').select('id, name').eq('is_active', true).order('name'),
    ]);
    if (vouchersRes.error) throw vouchersRes.error;
    if (balancesRes.error) throw balancesRes.error;
    if (claimsRes.error) throw claimsRes.error;
    if (branchesRes.error) throw branchesRes.error;

    const balanceByVoucher = new Map((balancesRes.data || []).map((b) => [b.voucher_id, b]));
    const vouchers = (vouchersRes.data || []).map((v) => {
      const balance = balanceByVoucher.get(v.id) || {};
      return {
        id: v.id,
        branchId: v.branch_id,
        isWallet: !!v.voucher_type?.is_wallet,
        totalAmountIssued: Number(v.total_amount_issued || 0),
        totalClaimed: Number(balance.total_claimed || 0),
        remainingBalance: balance.remaining_balance != null
          ? Number(balance.remaining_balance)
          : Number(v.total_amount_issued || 0),
        status: balance.status || 'unused',
      };
    });

    const totals = vouchers.reduce((acc, v) => ({
      totalVouchers: acc.totalVouchers + 1,
      totalIssuedAmount: acc.totalIssuedAmount + v.totalAmountIssued,
      totalClaimedAmount: acc.totalClaimedAmount + v.totalClaimed,
      totalRemaining: acc.totalRemaining + v.remainingBalance,
    }), { totalVouchers: 0, totalIssuedAmount: 0, totalClaimedAmount: 0, totalRemaining: 0 });

    const statusCounts = vouchers.reduce((acc, v) => {
      acc[v.status] = (acc[v.status] || 0) + 1;
      return acc;
    }, { unused: 0, partially_used: 0, fully_redeemed: 0 });

    const walletVouchers = vouchers.filter((v) => v.isWallet);
    const walletSummary = walletVouchers.reduce((acc, v) => ({
      count: acc.count + 1,
      issuedAmount: acc.issuedAmount + v.totalAmountIssued,
      claimedAmount: acc.claimedAmount + v.totalClaimed,
      remainingAmount: acc.remainingAmount + v.remainingBalance,
    }), { count: 0, issuedAmount: 0, claimedAmount: 0, remainingAmount: 0 });

    const claimsByBranch = new Map();
    (claimsRes.data || []).forEach((c) => {
      const row = claimsByBranch.get(c.branch_claimed_id) || { count: 0, amount: 0 };
      row.count += 1;
      row.amount += Number(c.amount_claimed || 0);
      claimsByBranch.set(c.branch_claimed_id, row);
    });

    const issuedByBranch = new Map();
    vouchers.forEach((v) => {
      const row = issuedByBranch.get(v.branchId) || { count: 0, amount: 0, outstanding: 0 };
      row.count += 1;
      row.amount += v.totalAmountIssued;
      row.outstanding += v.remainingBalance;
      issuedByBranch.set(v.branchId, row);
    });

    const branches = (branchesRes.data || []).map((b) => {
      const issued = issuedByBranch.get(b.id) || { count: 0, amount: 0, outstanding: 0 };
      const claimed = claimsByBranch.get(b.id) || { count: 0, amount: 0 };
      return {
        branchId: b.id,
        branchName: b.name,
        issuedCount: issued.count,
        issuedAmount: issued.amount,
        claimedCount: claimed.count,
        claimedAmount: claimed.amount,
        outstanding: issued.outstanding,
      };
    });

    return { data: { totals, statusCounts, walletSummary, branches }, error: null };
  } catch (error) {
    console.error('[API] fetchVoucherOverview error:', error.message);
    return { data: null, error };
  }
}

// Wallet-type ("Worth Voucher") detail view: who issued it, which branch(es)
// claimed against it, and — for partially-used ones — the full claim
// breakdown underneath. Mirrors WalletUsagePanel's membership pattern.
export async function fetchVoucherWallets() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [vouchersRes, balancesRes] = await Promise.all([
      supabase.from('vouchers').select(`
        id, voucher_code, issued_date, expiry_date, guest_name, guest_info,
        total_amount_issued, remarks,
        branch:branches ( id, name ),
        voucher_type:voucher_types ( id, name, is_wallet ),
        issuer:users!issued_by ( id, full_name )
      `).order('guest_name', { ascending: true }),
      supabase.from('voucher_balances').select('voucher_id, total_claimed, remaining_balance, status, last_claim_date'),
    ]);
    if (vouchersRes.error) throw vouchersRes.error;
    if (balancesRes.error) throw balancesRes.error;

    const wallets = (vouchersRes.data || []).filter((v) => v.voucher_type?.is_wallet);
    const balanceByVoucher = new Map((balancesRes.data || []).map((b) => [b.voucher_id, b]));

    const walletIds = wallets.map((v) => v.id);
    let claims = [];
    if (walletIds.length > 0) {
      const { data: claimsData, error: claimsError } = await supabase
        .from('voucher_claims')
        .select(`
          id, voucher_id, redeemed_date, guest_name_used_by, treatment_claimed, amount_claimed, notes,
          branch:branches ( id, name )
        `)
        .in('voucher_id', walletIds)
        .order('redeemed_date', { ascending: true });
      if (claimsError) throw claimsError;
      claims = claimsData || [];
    }
    const claimsByVoucher = new Map();
    claims.forEach((c) => {
      if (!claimsByVoucher.has(c.voucher_id)) claimsByVoucher.set(c.voucher_id, []);
      claimsByVoucher.get(c.voucher_id).push({
        id: c.id,
        redeemedDate: c.redeemed_date,
        guestNameUsedBy: c.guest_name_used_by,
        treatmentClaimed: c.treatment_claimed,
        amountClaimed: Number(c.amount_claimed || 0),
        notes: c.notes,
        branchName: c.branch?.name || '—',
      });
    });

    const rows = wallets.map((v) => {
      const balance = balanceByVoucher.get(v.id) || {};
      return {
        id: v.id,
        voucherCode: v.voucher_code,
        voucherTypeName: v.voucher_type?.name || '—',
        issuedDate: v.issued_date,
        expiryDate: v.expiry_date,
        guestName: v.guest_name,
        guestInfo: v.guest_info,
        remarks: v.remarks,
        issuedBranchName: v.branch?.name || '—',
        issuedByName: v.issuer?.full_name || '—',
        totalAmountIssued: Number(v.total_amount_issued || 0),
        totalClaimed: Number(balance.total_claimed || 0),
        remainingBalance: balance.remaining_balance != null
          ? Number(balance.remaining_balance)
          : Number(v.total_amount_issued || 0),
        status: balance.status || 'unused',
        lastClaimDate: balance.last_claim_date || null,
        claims: claimsByVoucher.get(v.id) || [],
      };
    });

    return { data: rows, error: null };
  } catch (error) {
    console.error('[API] fetchVoucherWallets error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// TREATMENT PACKAGES (migration-141) — manager/admin issue; staff/manager/
// admin can read (redemption is a staff-facing action). Mirrors the
// vouchers pattern above, structurally, but each package is bound to
// exactly one treatment_id and tracks *sessions*, not a monetary balance.
// ============================================================

export async function fetchPackageTypes() {
  try {
    const { data, error } = await supabase
      .from('package_types')
      .select('id, name, treatment_id, default_sessions, standard_price, validity_days, is_active, display_order, treatment:treatments ( id, name, duration_minutes )')
      .eq('is_active', true)
      .order('display_order', { ascending: true });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchPackageTypes error:', error.message);
    return { data: null, error };
  }
}

export async function issuePackage({
  orgId, branchId, packageTypeId, customerId = null, guestName = null,
  guestInfo = null, issuedDate = null, expiryDate = null, paidAmount = null,
  sessionsTotal = null, remarks = null,
}) {
  try {
    guestName = toTitleCase(guestName);
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('issue_package', {
      p_org_id: orgId,
      p_branch_id: branchId,
      p_package_type_id: packageTypeId,
      p_customer_id: customerId,
      p_guest_name: guestName,
      p_guest_info: guestInfo,
      p_issued_date: issuedDate,
      p_expiry_date: expiryDate,
      p_paid_amount: paidAmount,
      p_sessions_total: sessionsTotal,
      p_remarks: remarks,
    });
    if (error) throw error;
    capture('package_issued', { package_type_id: packageTypeId, branch_id: branchId, linked_to_customer: !!customerId });
    return { data, error: null };
  } catch (error) {
    console.error('[API] issuePackage error:', error.message);
    return { data: null, error };
  }
}

// Packages joined with their live balance (from the package_balances view,
// computed from package_redemptions — not stored). Sorted alphabetically by
// guest name, same as fetchVouchers.
export async function fetchPackages() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [packagesRes, balancesRes] = await Promise.all([
      supabase
        .from('packages')
        .select(`
          id, package_code, issued_date, expiry_date, guest_name, guest_info,
          paid_amount, sessions_total, remarks, created_at,
          branch:branches ( id, name ),
          package_type:package_types ( id, name ),
          treatment:treatments ( id, name, duration_minutes ),
          issuer:users!issued_by ( id, full_name ),
          customer:customers ( id, full_name, phone )
        `)
        .order('guest_name', { ascending: true }),
      supabase
        .from('package_balances')
        .select('package_id, sessions_used, sessions_remaining, status, last_redeemed_date'),
    ]);
    if (packagesRes.error) throw packagesRes.error;
    if (balancesRes.error) throw balancesRes.error;

    const balanceByPackage = new Map((balancesRes.data || []).map((b) => [b.package_id, b]));

    const rows = (packagesRes.data || []).map((p) => {
      const balance = balanceByPackage.get(p.id) || {};
      return {
        id: p.id,
        packageCode: p.package_code,
        issuedDate: p.issued_date,
        expiryDate: p.expiry_date,
        guestName: p.guest_name || p.customer?.full_name || '—',
        guestInfo: p.guest_info || p.customer?.phone || '',
        branchId: p.branch?.id || null,
        branchName: p.branch?.name || '—',
        packageTypeId: p.package_type?.id || null,
        packageTypeName: p.package_type?.name || '—',
        treatmentName: p.treatment?.name || '—',
        treatmentDurationMinutes: p.treatment?.duration_minutes || null,
        paidAmount: Number(p.paid_amount || 0),
        sessionsTotal: p.sessions_total,
        remarks: p.remarks,
        issuedByName: p.issuer?.full_name || '—',
        sessionsUsed: balance.sessions_used || 0,
        sessionsRemaining: balance.sessions_remaining != null ? balance.sessions_remaining : p.sessions_total,
        status: balance.status || 'unused',
        lastRedeemedDate: balance.last_redeemed_date || null,
      };
    });

    return { data: rows, error: null };
  } catch (error) {
    console.error('[API] fetchPackages error:', error.message);
    return { data: null, error };
  }
}

// Single package + its live balance, for the detail modal.
export async function fetchPackage(packageId) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [packageRes, balanceRes] = await Promise.all([
      supabase
        .from('packages')
        .select(`
          id, package_code, issued_date, expiry_date, guest_name, guest_info,
          paid_amount, sessions_total, remarks, created_at,
          branch:branches ( id, name ),
          package_type:package_types ( id, name ),
          treatment:treatments ( id, name, duration_minutes ),
          issuer:users!issued_by ( id, full_name ),
          customer:customers ( id, full_name, phone )
        `)
        .eq('id', packageId)
        .single(),
      supabase
        .from('package_balances')
        .select('sessions_used, sessions_remaining, status, last_redeemed_date')
        .eq('package_id', packageId)
        .maybeSingle(),
    ]);
    if (packageRes.error) throw packageRes.error;

    const p = packageRes.data;
    const balance = balanceRes.data || {};
    return {
      data: {
        id: p.id,
        packageCode: p.package_code,
        issuedDate: p.issued_date,
        expiryDate: p.expiry_date,
        guestName: p.guest_name || p.customer?.full_name || '—',
        guestInfo: p.guest_info || p.customer?.phone || '',
        branchId: p.branch?.id || null,
        branchName: p.branch?.name || '—',
        packageTypeId: p.package_type?.id || null,
        packageTypeName: p.package_type?.name || '—',
        treatmentName: p.treatment?.name || '—',
        treatmentDurationMinutes: p.treatment?.duration_minutes || null,
        paidAmount: Number(p.paid_amount || 0),
        sessionsTotal: p.sessions_total,
        remarks: p.remarks,
        issuedByName: p.issuer?.full_name || '—',
        sessionsUsed: balance.sessions_used || 0,
        sessionsRemaining: balance.sessions_remaining != null ? balance.sessions_remaining : p.sessions_total,
        status: balance.status || 'unused',
        lastRedeemedDate: balance.last_redeemed_date || null,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] fetchPackage error:', error.message);
    return { data: null, error };
  }
}

export async function fetchPackageRedemptions(packageId) {
  try {
    const { data, error } = await supabase
      .from('package_redemptions')
      .select(`
        id, redeemed_date, guest_name_used_by, notes, created_at, booking_id,
        branch:branches ( id, name ),
        performer:users!performed_by ( id, full_name )
      `)
      .eq('package_id', packageId)
      .order('redeemed_date', { ascending: false });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchPackageRedemptions error:', error.message);
    return { data: null, error };
  }
}

// "All Packages" dashboard: org-wide totals (packages issued, sessions
// issued/used/remaining, amount collected) and a per-branch breakdown —
// same shape as fetchVoucherOverview but tracking sessions instead of a
// monetary balance.
export async function fetchPackageOverview() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const [packagesRes, balancesRes, branchesRes] = await Promise.all([
      supabase.from('packages').select('id, branch_id, paid_amount, sessions_total'),
      supabase.from('package_balances').select('package_id, sessions_used, sessions_remaining, status'),
      supabase.from('branches').select('id, name').eq('is_active', true).order('name'),
    ]);
    if (packagesRes.error) throw packagesRes.error;
    if (balancesRes.error) throw balancesRes.error;
    if (branchesRes.error) throw branchesRes.error;

    const balanceByPackage = new Map((balancesRes.data || []).map((b) => [b.package_id, b]));
    const packages = (packagesRes.data || []).map((p) => {
      const balance = balanceByPackage.get(p.id) || {};
      return {
        id: p.id,
        branchId: p.branch_id,
        paidAmount: Number(p.paid_amount || 0),
        sessionsTotal: p.sessions_total,
        sessionsUsed: balance.sessions_used || 0,
        sessionsRemaining: balance.sessions_remaining != null ? balance.sessions_remaining : p.sessions_total,
        status: balance.status || 'unused',
      };
    });

    const totals = packages.reduce((acc, p) => ({
      totalPackages: acc.totalPackages + 1,
      totalPaidAmount: acc.totalPaidAmount + p.paidAmount,
      totalSessionsIssued: acc.totalSessionsIssued + p.sessionsTotal,
      totalSessionsUsed: acc.totalSessionsUsed + p.sessionsUsed,
      totalSessionsRemaining: acc.totalSessionsRemaining + p.sessionsRemaining,
    }), { totalPackages: 0, totalPaidAmount: 0, totalSessionsIssued: 0, totalSessionsUsed: 0, totalSessionsRemaining: 0 });

    const statusCounts = packages.reduce((acc, p) => {
      acc[p.status] = (acc[p.status] || 0) + 1;
      return acc;
    }, { unused: 0, partially_used: 0, fully_redeemed: 0, expired: 0 });

    const byBranch = new Map();
    packages.forEach((p) => {
      const row = byBranch.get(p.branchId) || { count: 0, paidAmount: 0, sessionsIssued: 0, sessionsUsed: 0, sessionsRemaining: 0 };
      row.count += 1;
      row.paidAmount += p.paidAmount;
      row.sessionsIssued += p.sessionsTotal;
      row.sessionsUsed += p.sessionsUsed;
      row.sessionsRemaining += p.sessionsRemaining;
      byBranch.set(p.branchId, row);
    });

    const branches = (branchesRes.data || []).map((b) => {
      const row = byBranch.get(b.id) || { count: 0, paidAmount: 0, sessionsIssued: 0, sessionsUsed: 0, sessionsRemaining: 0 };
      return {
        branchId: b.id,
        branchName: b.name,
        issuedCount: row.count,
        paidAmount: row.paidAmount,
        sessionsIssued: row.sessionsIssued,
        sessionsUsed: row.sessionsUsed,
        sessionsRemaining: row.sessionsRemaining,
      };
    });

    return { data: { totals, statusCounts, branches }, error: null };
  } catch (error) {
    console.error('[API] fetchPackageOverview error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Outreach (Phase 1) — rules, templates, message outbox/log, provider +
// AI config. Writes to outreach_messages always go through SECURITY
// DEFINER RPCs (outreach_enqueue_for_completed / outreach_scan_winback,
// both migration-108; outreach_send_manual, migration-110) — the table has
// no broad client INSERT policy by design (migration-104). Reads on
// outreach_messages/outreach_drafts/outreach_provider_config/
// outreach_ai_config are manager/admin only at the RLS layer; the writes
// below are additionally gated client-side for a clean error message
// before the DB rejects them.
// ============================================================

// ---- Rules ----------------------------------------------------------------

export async function fetchOutreachRules() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('outreach_rules')
      .select(`
        id, org_id, trigger_type, enabled, channel, template_id, send_mode, use_ai,
        lapsed_days, review_delay_hours, renewal_days_before, rebooking_interval_days,
        birthday_lead_days, quiet_hours, created_at, updated_at,
        template:outreach_templates ( id, key, channel, subject )
      `)
      .eq('org_id', profile.org_id)
      .order('trigger_type', { ascending: true });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchOutreachRules error:', error.message);
    return { data: null, error };
  }
}

export async function createOutreachRule(payload) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can create outreach rules.' } };
    }

    const { data, error } = await supabase
      .from('outreach_rules')
      .insert({
        org_id: profile.org_id,
        trigger_type: payload.triggerType,
        enabled: payload.enabled ?? false,
        channel: payload.channel,
        template_id: payload.templateId,
        send_mode: payload.sendMode || 'review',
        use_ai: payload.useAi ?? false,
        lapsed_days: payload.lapsedDays ?? null,
        review_delay_hours: payload.reviewDelayHours ?? 24,
        renewal_days_before: payload.renewalDaysBefore ?? null,
        rebooking_interval_days: payload.rebookingIntervalDays ?? null,
        birthday_lead_days: payload.birthdayLeadDays ?? null,
        quiet_hours: payload.quietHours || {},
      })
      .select('id, trigger_type, enabled, channel, template_id, send_mode')
      .single();

    if (error) throw error;
    capture('outreach_rule_created', { trigger_type: payload.triggerType, channel: payload.channel, send_mode: payload.sendMode || 'review' });
    return { data, error: null };
  } catch (error) {
    console.error('[API] createOutreachRule error:', error.message);
    return { data: null, error };
  }
}

export async function updateOutreachRule(id, payload) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can update outreach rules.' } };
    }

    const updates = {};
    if (payload.channel !== undefined) updates.channel = payload.channel;
    if (payload.templateId !== undefined) updates.template_id = payload.templateId;
    if (payload.sendMode !== undefined) updates.send_mode = payload.sendMode;
    if (payload.useAi !== undefined) updates.use_ai = payload.useAi;
    if (payload.enabled !== undefined) updates.enabled = payload.enabled;
    if (payload.lapsedDays !== undefined) updates.lapsed_days = payload.lapsedDays;
    if (payload.reviewDelayHours !== undefined) updates.review_delay_hours = payload.reviewDelayHours;
    if (payload.renewalDaysBefore !== undefined) updates.renewal_days_before = payload.renewalDaysBefore;
    if (payload.rebookingIntervalDays !== undefined) updates.rebooking_interval_days = payload.rebookingIntervalDays;
    if (payload.birthdayLeadDays !== undefined) updates.birthday_lead_days = payload.birthdayLeadDays;
    if (payload.quietHours !== undefined) updates.quiet_hours = payload.quietHours;
    updates.updated_at = new Date().toISOString();

    const { data, error } = await supabase
      .from('outreach_rules')
      .update(updates)
      .eq('id', id)
      .eq('org_id', profile.org_id)
      .select('id, trigger_type, enabled, channel, template_id, send_mode')
      .single();

    if (error) throw error;
    capture('outreach_rule_updated', { rule_id: id, trigger_type: data.trigger_type });
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateOutreachRule error:', error.message);
    return { data: null, error };
  }
}

export async function deleteOutreachRule(id) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can delete outreach rules.' } };
    }

    const { error } = await supabase
      .from('outreach_rules')
      .delete()
      .eq('id', id)
      .eq('org_id', profile.org_id);

    if (error) throw error;
    capture('outreach_rule_deleted', { rule_id: id });
    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] deleteOutreachRule error:', error.message);
    return { data: null, error };
  }
}

export async function toggleOutreachRule(id, enabled) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can enable/disable outreach rules.' } };
    }

    const { data, error } = await supabase
      .from('outreach_rules')
      .update({ enabled: !!enabled, updated_at: new Date().toISOString() })
      .eq('id', id)
      .eq('org_id', profile.org_id)
      .select('id, trigger_type, enabled')
      .single();

    if (error) throw error;
    capture('outreach_rule_toggled', { rule_id: id, enabled: !!enabled, trigger_type: data.trigger_type });
    return { data, error: null };
  } catch (error) {
    console.error('[API] toggleOutreachRule error:', error.message);
    return { data: null, error };
  }
}

export async function setOutreachRuleSendMode(id, sendMode) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can change the send mode.' } };
    }

    if (!['auto', 'review'].includes(sendMode)) {
      return { data: null, error: { code: 'VALIDATION', message: 'sendMode must be "auto" or "review".' } };
    }

    const { data, error } = await supabase
      .from('outreach_rules')
      .update({ send_mode: sendMode, updated_at: new Date().toISOString() })
      .eq('id', id)
      .eq('org_id', profile.org_id)
      .select('id, trigger_type, send_mode')
      .single();

    if (error) throw error;
    capture('outreach_rule_send_mode_changed', { rule_id: id, send_mode: sendMode, trigger_type: data.trigger_type });
    return { data, error: null };
  } catch (error) {
    console.error('[API] setOutreachRuleSendMode error:', error.message);
    return { data: null, error };
  }
}

// ---- Templates --------------------------------------------------------------

export async function fetchOutreachTemplates() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('outreach_templates')
      .select('id, org_id, branch_id, key, channel, subject, body, whatsapp_template_name, whatsapp_template_lang, is_active, created_at, updated_at')
      .eq('org_id', profile.org_id)
      .order('key', { ascending: true });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchOutreachTemplates error:', error.message);
    return { data: null, error };
  }
}

export async function upsertOutreachTemplate(payload) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can manage outreach templates.' } };
    }

    if (!payload.key || !payload.key.trim()) {
      return { data: null, error: { code: 'VALIDATION', message: 'Template key is required.' } };
    }
    if (!payload.body || !payload.body.trim()) {
      return { data: null, error: { code: 'VALIDATION', message: 'Template body is required.' } };
    }

    const row = {
      org_id: profile.org_id,
      branch_id: payload.branchId ?? null,
      key: payload.key.trim(),
      channel: payload.channel,
      subject: payload.subject ?? null,
      body: payload.body,
      whatsapp_template_name: payload.whatsappTemplateName ?? null,
      whatsapp_template_lang: payload.whatsappTemplateLang ?? null,
      is_active: payload.isActive ?? true,
      updated_at: new Date().toISOString(),
    };
    if (payload.id) row.id = payload.id;

    const { data, error } = await supabase
      .from('outreach_templates')
      .upsert(row, { onConflict: payload.id ? 'id' : 'org_id,key' })
      .select('id, key, channel, subject, body, is_active')
      .single();

    if (error) throw error;
    capture('outreach_template_saved', { template_id: data.id, key: data.key, channel: data.channel, is_new: !payload.id });
    return { data, error: null };
  } catch (error) {
    console.error('[API] upsertOutreachTemplate error:', error.message);
    return { data: null, error };
  }
}

export async function deleteOutreachTemplate(id) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can delete outreach templates.' } };
    }

    const { error } = await supabase
      .from('outreach_templates')
      .delete()
      .eq('id', id)
      .eq('org_id', profile.org_id);

    if (error) throw error;
    capture('outreach_template_deleted', { template_id: id });
    return { data: { success: true }, error: null };
  } catch (error) {
    console.error('[API] deleteOutreachTemplate error:', error.message);
    return { data: null, error };
  }
}

// Preview-only, client-side string replace — mirrors the server-side
// `replace(body, '{{customer_name}}', ...)` calls in outreach_scan_winback /
// outreach_enqueue_for_completed (migration-108/109). Not used to generate
// what actually gets sent — those RPCs render server-side at insert time.
export function renderTemplatePreview(template, sampleCustomerName = 'Jane Doe') {
  if (!template) return { subject: '', body: '' };
  const name = sampleCustomerName || 'Jane Doe';
  return {
    subject: (template.subject || '').split('{{customer_name}}').join(name),
    body: (template.body || '').split('{{customer_name}}').join(name),
  };
}

// ---- Messages (outbox / send log) --------------------------------------------

// filters: { status, channel, dateFrom, dateTo, customerId } — all optional.
// Manager/admin only (RLS-enforced on outreach_messages; see migration-104).
export async function fetchOutreachMessages(filters = {}) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can view outreach messages.' } };
    }

    let query = supabase
      .from('outreach_messages')
      .select(`
        id, org_id, rule_id, customer_id, booking_id, channel, to_address, subject, body,
        status, source, provider, provider_message_id, error, dedupe_key, scheduled_for,
        sent_at, created_at, updated_at,
        customer:customers ( id, full_name, email, phone ),
        rule:outreach_rules ( id, trigger_type )
      `)
      .eq('org_id', profile.org_id)
      .order('created_at', { ascending: false });

    if (filters.status) query = query.eq('status', filters.status);
    if (filters.channel) query = query.eq('channel', filters.channel);
    if (filters.customerId) query = query.eq('customer_id', filters.customerId);
    if (filters.dateFrom) query = query.gte('created_at', filters.dateFrom);
    if (filters.dateTo) query = query.lte('created_at', filters.dateTo);
    if (filters.limit) query = query.limit(filters.limit);

    const { data, error } = await query;
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchOutreachMessages error:', error.message);
    return { data: null, error };
  }
}

export async function fetchOutreachReviewQueue() {
  return fetchOutreachMessages({ status: 'review' });
}

// overrides: { subject, body } — optional. When provided (e.g. the operator
// edited the message in ReviewQueuePanel before approving), they're
// persisted onto the row via the outreach_approve_message SECURITY DEFINER
// RPC (migration-111) so the edited content is what actually gets sent.
// Omitting overrides approves the message as queued, unchanged.
export async function approveOutreachMessage(id, overrides = {}) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can approve outreach messages.' } };
    }

    const { error } = await supabase.rpc('outreach_approve_message', {
      p_message_id: id,
      p_subject: overrides.subject ?? null,
      p_body: overrides.body ?? null,
    });

    if (error) throw error;
    capture('outreach_message_approved', { message_id: id, edited: Boolean(overrides.subject || overrides.body) });
    return { data: { id, status: 'approved' }, error: null };
  } catch (error) {
    console.error('[API] approveOutreachMessage error:', error.message);
    return { data: null, error };
  }
}

export async function cancelOutreachMessage(id) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can cancel outreach messages.' } };
    }

    const { error } = await supabase.rpc('outreach_cancel_message', {
      p_message_id: id,
    });

    if (error) throw error;
    capture('outreach_message_cancelled', { message_id: id });
    return { data: { id, status: 'cancelled' }, error: null };
  } catch (error) {
    console.error('[API] cancelOutreachMessage error:', error.message);
    return { data: null, error };
  }
}

export async function bulkApproveOutreach(ids) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can approve outreach messages.' } };
    }

    if (!Array.isArray(ids) || ids.length === 0) {
      return { data: null, error: { code: 'VALIDATION', message: 'At least one message id is required.' } };
    }

    const { data: updatedCount, error } = await supabase.rpc('outreach_bulk_approve_messages', {
      p_message_ids: ids,
    });

    if (error) throw error;
    capture('outreach_message_bulk_approved', { count: updatedCount ?? 0, requested: ids.length });
    return { data: { updatedCount: updatedCount ?? 0, requested: ids.length }, error: null };
  } catch (error) {
    console.error('[API] bulkApproveOutreach error:', error.message);
    return { data: null, error };
  }
}

// Status counts for the current org, last 30 days — powers a lightweight
// outreach dashboard summary card.
export async function fetchOutreachAnalytics() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can view outreach analytics.' } };
    }

    const since = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString();

    const { data, error } = await supabase
      .from('outreach_messages')
      .select('status')
      .eq('org_id', profile.org_id)
      .gte('created_at', since);

    if (error) throw error;

    const counts = { queued: 0, review: 0, approved: 0, sending: 0, sent: 0, delivered: 0, failed: 0, cancelled: 0 };
    (data || []).forEach((row) => {
      if (counts[row.status] !== undefined) counts[row.status] += 1;
    });

    return { data: { total: (data || []).length, byStatus: counts, sinceDate: since }, error: null };
  } catch (error) {
    console.error('[API] fetchOutreachAnalytics error:', error.message);
    return { data: null, error };
  }
}

// ---- Provider config (non-secret settings only — no API keys) ---------------

export async function fetchOutreachProviderConfig() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can view provider configuration.' } };
    }

    const { data, error } = await supabase
      .from('outreach_provider_config')
      .select('id, channel, provider, from_address, settings, created_at, updated_at')
      .eq('org_id', profile.org_id)
      .order('channel', { ascending: true });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchOutreachProviderConfig error:', error.message);
    return { data: null, error };
  }
}

// No API key / secret field is ever accepted here by design — the
// outreach_provider_config table has no column for one (migration-106).
// Secrets live only in Edge Function environment variables. This guard
// throws a clear client-side error if a caller mistakenly tries to pass a
// key-shaped field, rather than silently dropping it.
const PROVIDER_CONFIG_SECRET_KEY_PATTERN = /(api[_-]?key|secret|token|password|credential)/i;

export async function upsertOutreachProviderConfig(payload) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can update provider configuration.' } };
    }

    const suspectKey = Object.keys(payload || {}).find((k) => PROVIDER_CONFIG_SECRET_KEY_PATTERN.test(k));
    if (suspectKey) {
      return { data: null, error: { code: 'VALIDATION', message: `Refusing to store key-shaped field "${suspectKey}" — provider secrets must never be sent from the client. Configure them as Edge Function environment variables instead.` } };
    }
    const settingsSuspectKey = payload?.settings && typeof payload.settings === 'object'
      ? Object.keys(payload.settings).find((k) => PROVIDER_CONFIG_SECRET_KEY_PATTERN.test(k))
      : null;
    if (settingsSuspectKey) {
      return { data: null, error: { code: 'VALIDATION', message: `Refusing to store key-shaped field "${settingsSuspectKey}" in settings — provider secrets must never be sent from the client.` } };
    }

    const row = {
      org_id: profile.org_id,
      channel: payload.channel,
      provider: payload.provider,
      from_address: payload.fromAddress ?? null,
      settings: payload.settings || {},
      updated_at: new Date().toISOString(),
    };
    if (payload.id) row.id = payload.id;

    const { data, error } = await supabase
      .from('outreach_provider_config')
      .upsert(row, { onConflict: payload.id ? 'id' : 'org_id,channel' })
      .select('id, channel, provider, from_address, settings')
      .single();

    if (error) throw error;
    capture('outreach_provider_config_saved', { channel: data.channel, provider: data.provider });
    return { data, error: null };
  } catch (error) {
    console.error('[API] upsertOutreachProviderConfig error:', error.message);
    return { data: null, error };
  }
}

// ---- AI config (ships now; nothing calls AI yet in Phase 1) -----------------

export async function fetchOutreachAiConfig() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can view AI configuration.' } };
    }

    const { data, error } = await supabase
      .from('outreach_ai_config')
      .select('id, org_id, ai_enabled, chatbot_enabled, monthly_token_budget, tokens_used_this_period, period_started_at, model, created_at, updated_at')
      .eq('org_id', profile.org_id)
      .maybeSingle();
    if (error) throw error;
    return { data: data || null, error: null };
  } catch (error) {
    console.error('[API] fetchOutreachAiConfig error:', error.message);
    return { data: null, error };
  }
}

export async function updateOutreachAiConfig(payload) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!['manager', 'admin'].includes(profile.role)) {
      return { data: null, error: { code: 'UNAUTHORIZED', message: 'Only managers and admins can update AI configuration.' } };
    }

    const row = {
      org_id: profile.org_id,
      updated_at: new Date().toISOString(),
    };
    if (payload.aiEnabled !== undefined) row.ai_enabled = payload.aiEnabled;
    if (payload.chatbotEnabled !== undefined) row.chatbot_enabled = payload.chatbotEnabled;
    if (payload.monthlyTokenBudget !== undefined) row.monthly_token_budget = payload.monthlyTokenBudget;
    if (payload.model !== undefined) row.model = payload.model;

    const { data, error } = await supabase
      .from('outreach_ai_config')
      .upsert(row, { onConflict: 'org_id' })
      .select('id, ai_enabled, chatbot_enabled, monthly_token_budget, model')
      .single();

    if (error) throw error;
    capture('outreach_ai_config_updated', { ai_enabled: data.ai_enabled, chatbot_enabled: data.chatbot_enabled });
    return { data, error: null };
  } catch (error) {
    console.error('[API] updateOutreachAiConfig error:', error.message);
    return { data: null, error };
  }
}

// ---- Manual one-off send ------------------------------------------------------

// Inserts one outreach_messages row via the outreach_send_manual SECURITY
// DEFINER RPC (migration-110) — outreach_messages has no client INSERT
// policy by design (migration-104), so this cannot be a raw .insert().
export async function sendCustomerMessage({ customerId, bookingId = null, channel, toAddress, subject = null, body }) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!customerId || !channel || !toAddress || !body) {
      return { data: null, error: { code: 'VALIDATION', message: 'customerId, channel, toAddress, and body are required.' } };
    }

    const dedupeKey = typeof crypto !== 'undefined' && crypto.randomUUID
      ? `manual:${crypto.randomUUID()}`
      : `manual:${customerId}:${Date.now()}`;

    const { data: messageId, error } = await supabase.rpc('outreach_send_manual', {
      p_customer_id: customerId,
      p_booking_id: bookingId,
      p_channel: channel,
      p_to_address: toAddress,
      p_subject: subject,
      p_body: body,
      p_dedupe_key: dedupeKey,
    });

    if (error) throw error;
    capture('outreach_manual_message_sent', { customer_id: customerId, channel, has_booking: !!bookingId, sender_role: profile.role });
    return { data: { id: messageId }, error: null };
  } catch (error) {
    console.error('[API] sendCustomerMessage error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Manual Blocks (supabase/migration-001-manual-blocks.sql) — Calendar "block time off"
// ============================================================

// 'YYYY-MM-DD' +/- N days, calendar math only (no timezone drift).
function shiftDateStr(dateStr, days) {
  const [y, m, d] = dateStr.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + days));
  return dt.toISOString().split('T')[0];
}

function transformBlockRow(row) {
  return {
    id: row.id,
    orgId: row.org_id,
    branchId: row.branch_id,
    dentistId: row.dentist_id,
    chairId: row.chair_id,
    blockDate: row.block_date,
    startTime: row.start_time,
    durationMinutes: row.duration_minutes,
    description: row.description,
    preventOnlineBooking: row.prevent_online_booking,
    recurrenceFreq: row.recurrence_freq,
    recurrenceInterval: row.recurrence_interval,
    recurrenceEndDate: row.recurrence_end_date,
    recurrenceCount: row.recurrence_count,
    seriesId: row.series_id,
    isCancelled: row.is_cancelled,
  };
}

export async function createBlock({
  orgId, branchId, dentistId = null, chairId = null, blockDate, startTime,
  durationMinutes, description = null, preventOnlineBooking = true,
  recurrenceFreq = null, recurrenceInterval = 1, recurrenceEndDate = null, recurrenceCount = null,
}) {
  try {
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (!orgId || !branchId) return { data: null, error: { code: 'INVALID_INPUT', message: 'orgId and branchId are required.' } };
    if (!blockDate || !startTime) return { data: null, error: { code: 'INVALID_INPUT', message: 'A date and start time are required.' } };
    const duration = Number(durationMinutes);
    if (!Number.isFinite(duration) || duration <= 0) {
      return { data: null, error: { code: 'INVALID_INPUT', message: 'Duration must be greater than zero.' } };
    }

    const isRecurring = !!recurrenceFreq;
    const { data, error } = await supabase
      .from('manual_blocks')
      .insert({
        org_id: orgId,
        branch_id: resolveBranchId(branchId),
        dentist_id: dentistId,
        chair_id: chairId,
        block_date: blockDate,
        start_time: startTime,
        duration_minutes: duration,
        description: description?.trim() || null,
        prevent_online_booking: preventOnlineBooking,
        created_by: user?.id || null,
        recurrence_freq: recurrenceFreq,
        recurrence_interval: recurrenceInterval || 1,
        recurrence_end_date: isRecurring ? recurrenceEndDate : null,
        recurrence_count: isRecurring ? recurrenceCount : null,
        series_id: isRecurring ? crypto.randomUUID() : null,
      })
      .select('id')
      .single();

    if (error) throw error;
    return { data: { id: data.id }, error: null };
  } catch (error) {
    console.error('[API] createBlock error:', error.message);
    return { data: null, error };
  }
}

// Full row for the Edit Block modal — occurrence rows from fetchBlocksForRange carry only what's
// needed to render/gate, not the full recurrence rule.
export async function fetchBlockById(blockId) {
  try {
    const { data, error } = await supabase
      .from('manual_blocks')
      .select('*')
      .eq('id', blockId)
      .single();
    if (error) throw error;
    return { data: transformBlockRow(data), error: null };
  } catch (error) {
    console.error('[API] fetchBlockById error:', error.message);
    return { data: null, error };
  }
}

// Fetches manual_blocks rows (+ exceptions) whose recurrence could touch [startDate, endDate],
// expands them client-side, and returns flat occurrence rows
// { date, startTime, endTime, blockId, seriesId, dentistId, chairId, description, preventOnlineBooking }.
export async function fetchBlocksForRange(branchId, startDate, endDate) {
  try {
    const resolvedBranchId = resolveBranchId(branchId);

    const { data: rows, error } = await supabase
      .from('manual_blocks')
      .select('*')
      .eq('branch_id', resolvedBranchId)
      .eq('is_cancelled', false)
      .lte('block_date', endDate)
      .or(`recurrence_freq.not.is.null,block_date.gte.${startDate}`);
    if (error) throw error;

    const blocks = (rows || []).map(transformBlockRow);
    const seriesIds = [...new Set(blocks.map(b => b.seriesId).filter(Boolean))];

    const exceptionsBySeriesId = {};
    if (seriesIds.length > 0) {
      const { data: exceptions, error: excError } = await supabase
        .from('manual_block_exceptions')
        .select('series_id, exception_date')
        .in('series_id', seriesIds);
      if (excError) throw excError;
      for (const e of (exceptions || [])) {
        (exceptionsBySeriesId[e.series_id] ||= []).push(e.exception_date);
      }
    }

    const occurrences = [];
    for (const block of blocks) {
      const exceptions = block.seriesId ? (exceptionsBySeriesId[block.seriesId] || []) : [];
      for (const occ of expandBlockOccurrences(block, exceptions, startDate, endDate)) {
        occurrences.push({
          ...occ,
          blockId: block.id,
          seriesId: block.seriesId,
          dentistId: block.dentistId,
          chairId: block.chairId,
          description: block.description,
          preventOnlineBooking: block.preventOnlineBooking,
        });
      }
    }
    return { data: occurrences, error: null };
  } catch (error) {
    console.error('[API] fetchBlocksForRange error:', error.message);
    return { data: null, error };
  }
}

// scope: 'this' (cancel just this occurrence), 'following' (cap the series the day before
// occurrenceDate), or 'series' (cancel the whole thing).
export async function deleteBlock({ blockId, scope, occurrenceDate = null }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    if (scope === 'series') {
      const { error } = await supabase
        .from('manual_blocks')
        .update({ is_cancelled: true, cancelled_at: new Date().toISOString() })
        .eq('id', blockId);
      if (error) throw error;
      return { data: { ok: true }, error: null };
    }

    if (scope === 'this') {
      if (!occurrenceDate) return { data: null, error: { code: 'INVALID_INPUT', message: 'occurrenceDate is required.' } };
      const { data: block, error: fetchError } = await supabase
        .from('manual_blocks')
        .select('series_id, block_date, recurrence_freq')
        .eq('id', blockId)
        .single();
      if (fetchError) throw fetchError;

      if (!block.recurrence_freq) {
        const { error } = await supabase
          .from('manual_blocks')
          .update({ is_cancelled: true, cancelled_at: new Date().toISOString() })
          .eq('id', blockId);
        if (error) throw error;
        return { data: { ok: true }, error: null };
      }

      const { error } = await supabase
        .from('manual_block_exceptions')
        .insert({ series_id: block.series_id, exception_date: occurrenceDate });
      if (error) throw error;
      return { data: { ok: true }, error: null };
    }

    if (scope === 'following') {
      if (!occurrenceDate) return { data: null, error: { code: 'INVALID_INPUT', message: 'occurrenceDate is required.' } };
      const { error } = await supabase
        .from('manual_blocks')
        .update({ recurrence_end_date: shiftDateStr(occurrenceDate, -1) })
        .eq('id', blockId);
      if (error) throw error;
      return { data: { ok: true }, error: null };
    }

    return { data: null, error: { code: 'INVALID_INPUT', message: `Unknown scope: ${scope}` } };
  } catch (error) {
    console.error('[API] deleteBlock error:', error.message);
    return { data: null, error };
  }
}

// scope 'this'/'following' edits split the series like deleteBlock's scopes, then insert a new
// row carrying the edited fields from occurrenceDate onward. scope 'series' updates in place.
export async function updateBlock({ blockId, scope, occurrenceDate = null, ...fields }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data: existing, error: fetchError } = await supabase
      .from('manual_blocks')
      .select('*')
      .eq('id', blockId)
      .single();
    if (fetchError) throw fetchError;

    const patch = {};
    if (fields.description !== undefined) patch.description = fields.description?.trim() || null;
    if (fields.startTime !== undefined) patch.start_time = fields.startTime;
    if (fields.durationMinutes !== undefined) patch.duration_minutes = Number(fields.durationMinutes);
    if (fields.preventOnlineBooking !== undefined) patch.prevent_online_booking = fields.preventOnlineBooking;
    if (fields.dentistId !== undefined) patch.dentist_id = fields.dentistId;
    if (fields.chairId !== undefined) patch.chair_id = fields.chairId;
    // blockDate = where the occurrence is moving to; occurrenceDate = the ORIGINAL occurrence acted on.
    if (fields.blockDate !== undefined) patch.block_date = fields.blockDate;

    if (scope === 'series') {
      const { error } = await supabase.from('manual_blocks').update(patch).eq('id', blockId);
      if (error) throw error;
      return { data: { ok: true }, error: null };
    }

    if (scope === 'this' || scope === 'following') {
      if (!occurrenceDate) return { data: null, error: { code: 'INVALID_INPUT', message: 'occurrenceDate is required.' } };

      if (!existing.recurrence_freq) {
        const { error } = await supabase.from('manual_blocks').update(patch).eq('id', blockId);
        if (error) throw error;
        return { data: { ok: true }, error: null };
      }

      // Fields explicitly passed as null (e.g. "whole branch") must clear, so use `in` not `??`.
      const pick = (key) => (key in patch ? patch[key] : existing[key]);
      const base = {
        org_id: existing.org_id,
        branch_id: existing.branch_id,
        dentist_id: pick('dentist_id'),
        chair_id: pick('chair_id'),
        block_date: patch.block_date ?? occurrenceDate,
        start_time: pick('start_time'),
        duration_minutes: pick('duration_minutes'),
        description: pick('description'),
        prevent_online_booking: pick('prevent_online_booking'),
        created_by: existing.created_by,
      };

      if (scope === 'this') {
        const { error: excError } = await supabase
          .from('manual_block_exceptions')
          .insert({ series_id: existing.series_id, exception_date: occurrenceDate });
        if (excError) throw excError;

        const { error: insError } = await supabase.from('manual_blocks').insert({
          ...base,
          recurrence_freq: null,
          series_id: null,
        });
        if (insError) throw insError;
        return { data: { ok: true }, error: null };
      }

      // 'following': cap the existing series the day before occurrenceDate, then start a new
      // row at occurrenceDate with the edited fields.
      const endDateStr = shiftDateStr(occurrenceDate, -1);
      const { error: capError } = await supabase
        .from('manual_blocks')
        .update({ recurrence_end_date: endDateStr })
        .eq('id', blockId);
      if (capError) throw capError;

      // The new row restarts occurrence counting at n=0, so subtract what the original series
      // already consumed before the split.
      const remainingCount = existing.recurrence_count != null
        ? Math.max(existing.recurrence_count - expandBlockOccurrences(transformBlockRow(existing), [], existing.block_date, endDateStr).length, 0)
        : null;

      const { error: insError } = await supabase.from('manual_blocks').insert({
        ...base,
        recurrence_freq: existing.recurrence_freq,
        recurrence_interval: existing.recurrence_interval,
        recurrence_end_date: existing.recurrence_end_date,
        recurrence_count: remainingCount,
        series_id: existing.series_id,
      });
      if (insError) throw insError;
      return { data: { ok: true }, error: null };
    }

    return { data: null, error: { code: 'INVALID_INPUT', message: `Unknown scope: ${scope}` } };
  } catch (error) {
    console.error('[API] updateBlock error:', error.message);
    return { data: null, error };
  }
}

/**
 * Transfer a dentist to another branch in the same org, either Temporary (required
 * duration, auto-reverts) or Permanent (no duration, stays until transferred again).
 * Authorization + the audit row are enforced server-side by the SECURITY DEFINER
 * transfer_dentist() function (migration-004): only an admin, or the
 * manager of the dentist's CURRENT branch, may transfer.
 */
export async function transferDentist({
  dentistId,
  toBranchId,
  permanent = false,
  startTime = null,
  durationValue = null,
  durationUnit = null,
  note = null,
  effectiveDate = null,
}) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('transfer_dentist', {
      p_dentist_id: dentistId,
      p_to_branch_id: toBranchId,
      p_start_time: permanent ? null : startTime,
      p_duration_value: permanent ? null : durationValue,
      p_duration_unit: permanent ? null : durationUnit,
      p_note: note,
      p_effective_date: effectiveDate,
      p_permanent: permanent,
    });

    if (error) throw error;
    capture('staff_transfer_scheduled', {
      dentist_id: dentistId,
      to_branch_id: toBranchId,
      effective_date: effectiveDate,
      permanent,
      duration_value: durationValue,
      duration_unit: durationUnit,
    });

    const { data: row } = await supabase
      .from('staff_transfers')
      .select('applied, effective_date, start_time')
      .eq('id', data)
      .single();

    return {
      data: {
        transferId: data,
        applied: row?.applied ?? null,
        effectiveDate: row?.effective_date ?? null,
        startTime: row?.start_time ?? null,
      },
      error: null,
    };
  } catch (error) {
    console.error('[API] transferDentist error:', error.message);
    return { data: null, error };
  }
}


// Org-wide staff transfer history. RLS scopes rows to the caller's org.
export async function fetchStaffTransfers() {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('staff_transfers')
      .select(`
        id, transferred_at, effective_date, applied, note,
        start_time, duration_value, duration_unit, revert_at, reverted, reverted_at, is_permanent,
        is_return_leg,
        dentist:dentists!staff_transfers_dentist_id_fkey(name),
        fromBranch:branches!staff_transfers_from_branch_id_fkey(name),
        toBranch:branches!staff_transfers_to_branch_id_fkey(name),
        transferredBy:users!staff_transfers_transferred_by_fkey(full_name)
      `)
      .order('transferred_at', { ascending: false });

    if (error) throw error;

    const transfers = (data || []).map(t => ({
      id: t.id,
      transferredAt: t.transferred_at,
      effectiveDate: t.effective_date,
      applied: t.applied,
      note: t.note,
      startTime: t.start_time,
      durationValue: t.duration_value,
      durationUnit: t.duration_unit,
      revertAt: t.revert_at,
      isPermanent: t.is_permanent,
      reverted: t.reverted,
      revertedAt: t.reverted_at,
      isReturnLeg: t.is_return_leg,
      dentistName: t.dentist?.name || '—',
      fromBranch: t.fromBranch?.name || '—',
      toBranch: t.toBranch?.name || '—',
      transferredBy: t.transferredBy?.full_name || 'System',
    }));

    return { data: transfers, error: null };
  } catch (error) {
    console.error('[API] fetchStaffTransfers error:', error.message);
    return { data: null, error };
  }
}

// Pending (scheduled, not-yet-applied) transfers. When branchId is given, returns
// only those moving a dentist OUT of that branch (the source branch's manager view).
export async function fetchPendingTransfers(branchId = null) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    let query = supabase
      .from('staff_transfers')
      .select(`
        id, transferred_at, effective_date, applied, note, dentist_id,
        start_time, duration_value, duration_unit, revert_at, reverted, reverted_at, is_permanent,
        dentist:dentists!staff_transfers_dentist_id_fkey(name),
        fromBranch:branches!staff_transfers_from_branch_id_fkey(name),
        toBranch:branches!staff_transfers_to_branch_id_fkey(name),
        transferredBy:users!staff_transfers_transferred_by_fkey(full_name)
      `)
      .eq('applied', false)
      .order('effective_date', { ascending: true });

    if (branchId && !isOverallBranch(branchId)) {
      query = query.eq('from_branch_id', branchId);
    }

    const { data, error } = await query;
    if (error) throw error;

    const transfers = (data || []).map(t => ({
      id: t.id,
      dentistId: t.dentist_id,
      transferredAt: t.transferred_at,
      effectiveDate: t.effective_date,
      applied: t.applied,
      note: t.note,
      startTime: t.start_time,
      durationValue: t.duration_value,
      durationUnit: t.duration_unit,
      revertAt: t.revert_at,
      isPermanent: t.is_permanent,
      reverted: t.reverted,
      revertedAt: t.reverted_at,
      dentistName: t.dentist?.name || '—',
      fromBranch: t.fromBranch?.name || '—',
      toBranch: t.toBranch?.name || '—',
      transferredBy: t.transferredBy?.full_name || 'System',
    }));

    return { data: transfers, error: null };
  } catch (error) {
    console.error('[API] fetchPendingTransfers error:', error.message);
    return { data: null, error };
  }
}

// Cancel a scheduled (not-yet-applied) transfer. Org/role checked server-side.
export async function cancelScheduledTransfer(transferId) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('cancel_scheduled_transfer', {
      p_id: transferId,
    });

    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] cancelScheduledTransfer error:', error.message);
    return { data: null, error };
  }
}

/**
 * Push an ACTIVE (applied, not yet reverted) transfer's revert_at further out —
 * "Add Extra Time" — without creating a second transfer row. Only the destination
 * branch's manager (whoever currently has the dentist) or an admin may do this;
 * enforced server-side by extend_staff_transfer() (migration-004). Fails cleanly if
 * the transfer has already auto-reverted (race-safe — checked atomically server-side).
 */
export async function extendStaffTransfer({ transferId, additionalValue, additionalUnit }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('extend_staff_transfer', {
      p_transfer_id: transferId,
      p_additional_value: additionalValue,
      p_additional_unit: additionalUnit,
    });

    if (error) throw error;
    capture('staff_transfer_extended', { transfer_id: transferId, additional_value: additionalValue, additional_unit: additionalUnit });
    return { data: { revertAt: data }, error: null };
  } catch (error) {
    console.error('[API] extendStaffTransfer error:', error.message);
    return { data: null, error };
  }
}

/**
 * Move an ACTIVE (applied, not yet reverted) transfer's scheduled return to a new, still-FUTURE
 * date/time — e.g. a 2-day transfer that only turns out to be needed for 1 day, so the manager
 * wants the dentist back tomorrow instead of waiting the full original duration. Distinct from
 * revertStaffTransferNow(), which only records a return that already happened (a past time).
 * The destination branch's manager, the origin branch's manager, or an admin may do this;
 * enforced server-side by reschedule_staff_transfer_return() (migration-004).
 */
export async function rescheduleStaffTransferReturn({ transferId, newRevertAt }) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('reschedule_staff_transfer_return', {
      p_transfer_id: transferId,
      p_new_revert_at: new Date(newRevertAt).toISOString(),
    });

    if (error) throw error;
    capture('staff_transfer_return_rescheduled', { transfer_id: transferId });
    return { data: { revertAt: data }, error: null };
  } catch (error) {
    console.error('[API] rescheduleStaffTransferReturn error:', error.message);
    return { data: null, error };
  }
}

/**
 * End an ACTIVE (applied, not yet reverted) transfer right now — "Mark Returned Early" —
 * instead of waiting for the scheduled revert_at / the apply_due_staff_reverts() cron tick.
 * The destination branch's manager (whoever currently has the dentist), the origin branch's
 * manager, or an admin may do this; enforced server-side by revert_staff_transfer_now()
 * (migration-004). Fails cleanly
 * if the transfer has already ended (race-safe — checked atomically server-side).
 *
 * @param {string} transferId
 * @param {Date|string} [revertedAt] - When the dentist actually returned, if not "right now".
 *   Must be in the past and before the transfer's scheduled revert_at (validated server-side).
 *   Omit to use the server's current time.
 */
export async function revertStaffTransferNow({ transferId, revertedAt } = {}) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase.rpc('revert_staff_transfer_now', {
      p_transfer_id: transferId,
      p_reverted_at: revertedAt ? new Date(revertedAt).toISOString() : null,
    });

    if (error) throw error;
    capture('staff_transfer_reverted_early', { transfer_id: transferId, custom_time: !!revertedAt });
    return { data: { revertedAt: data }, error: null };
  } catch (error) {
    console.error('[API] revertStaffTransferNow error:', error.message);
    return { data: null, error };
  }
}

/**
 * For each dentist currently AT branchId, the single most recent staff_transfers
 * row (either direction), used by the Attendance panel to decide what the Transfer
 * button should open: a blank create form, the ACTIVE transfer (destination's view,
 * offering "Add Extra Time"), or a just-COMPLETED summary (origin's view, offering
 * "Transfer Dentist Again").
 */
export async function fetchDentistTransferStatus(branchId) {
  try {
    const { error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };

    const { data, error } = await supabase
      .from('staff_transfers')
      .select(`
        id, dentist_id, from_branch_id, to_branch_id, transferred_at, effective_date,
        start_time, duration_value, duration_unit, revert_at, applied, reverted, reverted_at, is_permanent, note,
        dentist:dentists!staff_transfers_dentist_id_fkey(name),
        fromBranch:branches!staff_transfers_from_branch_id_fkey(name),
        toBranch:branches!staff_transfers_to_branch_id_fkey(name)
      `)
      .or(`from_branch_id.eq.${branchId},to_branch_id.eq.${branchId}`)
      .order('transferred_at', { ascending: false });

    if (error) throw error;

    // Keep only the latest row per dentist (data is already ordered newest-first).
    const map = {};
    (data || []).forEach(t => {
      if (map[t.dentist_id]) return;
      map[t.dentist_id] = {
        id: t.id,
        dentistId: t.dentist_id,
        dentistName: t.dentist?.name || '—',
        fromBranchId: t.from_branch_id,
        toBranchId: t.to_branch_id,
        fromBranch: t.fromBranch?.name || '—',
        toBranch: t.toBranch?.name || '—',
        transferredAt: t.transferred_at,
        effectiveDate: t.effective_date,
        startTime: t.start_time,
        durationValue: t.duration_value,
        durationUnit: t.duration_unit,
        revertAt: t.revert_at,
        isPermanent: t.is_permanent,
        applied: t.applied,
        reverted: t.reverted,
        revertedAt: t.reverted_at,
        note: t.note,
      };
    });

    return { data: map, error: null };
  } catch (error) {
    console.error('[API] fetchDentistTransferStatus error:', error.message);
    return { data: null, error };
  }
}

// ============================================================
// Doctor consultations (voice recording, AI summary, X-ray/photo analysis)
// ============================================================

const CONSULTATION_BUCKETS = { audio: 'consultation-audio', image: 'consultation-images' };

const CONSULTATION_UPLOAD_TYPES = {
  audio: ['audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg', 'audio/wav', 'audio/x-m4a'],
  image: ['image/jpeg', 'image/png', 'image/webp'],
};
const CONSULTATION_MAX_BYTES = { audio: 50 * 1024 * 1024, image: 10 * 1024 * 1024 };

/**
 * Upload a recording or X-ray/photo to the private consultation buckets under
 * "<org_id>/<booking_id>/<file>" (the storage RLS matches the first segment
 * against the caller's org). Returns { path, error }.
 */
export async function uploadConsultationFile(bookingId, file, kind) {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { path: null, error: authError };
    if (!['staff', 'manager', 'admin', 'practitioner'].includes(profile.role)) {
      return { path: null, error: { code: 'FORBIDDEN', message: 'You do not have permission to upload consultation files.' } };
    }

    const baseType = (file.type || '').split(';')[0];
    if (!CONSULTATION_UPLOAD_TYPES[kind]?.includes(baseType)) {
      return { path: null, error: { code: 'INVALID_FILE_TYPE', message: kind === 'audio' ? 'Unsupported audio format.' : 'Please upload a JPEG, PNG or WebP image.' } };
    }
    if (file.size > CONSULTATION_MAX_BYTES[kind]) {
      return { path: null, error: { code: 'FILE_TOO_LARGE', message: `File is too large (max ${CONSULTATION_MAX_BYTES[kind] / 1024 / 1024}MB).` } };
    }

    const ext = (baseType.split('/')[1] || 'bin').replace('x-m4a', 'm4a').replace('mpeg', 'mp3');
    const path = `${profile.org_id}/${bookingId}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${ext}`;
    const { error } = await supabase.storage
      .from(CONSULTATION_BUCKETS[kind])
      .upload(path, file, { contentType: baseType, cacheControl: '3600', upsert: false });
    if (error) throw error;
    return { path, error: null };
  } catch (error) {
    console.error('[API] uploadConsultationFile error:', error.message);
    return { path: null, error };
  }
}

/** Short-lived signed URL for playing a recording or previewing an image. */
export async function getConsultationFileUrl(kind, path) {
  const { data, error } = await supabase.storage
    .from(CONSULTATION_BUCKETS[kind])
    .createSignedUrl(path, 3600);
  return { url: data?.signedUrl || null, error };
}

// Calls a consultation Edge Function and turns its JSON error body into a
// readable message. A missing provider key comes back as code AI_KEY_MISSING.
async function invokeConsultationFunction(name, body) {
  const { data, error } = await supabase.functions.invoke(name, { body });
  if (!error) return { data, error: null };

  let payload = null;
  try { payload = await error.context?.json?.(); } catch { /* not JSON */ }
  const status = typeof error.context?.status === 'number' ? error.context.status : null;
  // AI_KEY_MISSING comes back as a 503 with a JSON body; check the body first, so it isn't mistaken for "unavailable"
  return { data: null, error: consultationAiError(status, payload) };
}

/** consultationId (migration 020): lets the server check recording consent and store the whisper segments for note sources. */
export async function transcribeConsultationAudio(audioPath, consultationId = null) {
  const { data, error } = await invokeConsultationFunction('consultation-transcribe', consultationId ? { audioPath, consultationId } : { audioPath });
  return { text: data?.text ?? '', language: data?.language ?? null, error };
}

/** mode 'preliminary' (from transcript), 'final' (combines everything) or 'note' (structured six-section clinical note → `note`). */
// With payload.consultationId (migration 020) the server stores the draft, its provenance and its filtered sources itself and returns
// `provenance` ({provider, model, inputs, drafted_at}; null if nothing was stored). drafted_at stays a STRING: it goes back to consultation_sign
// as p_expected_drafted_at and must match to the microsecond (a JS Date would cut it to milliseconds).
export async function summarizeConsultation(payload) {
  const { data, error } = await invokeConsultationFunction('consultation-summarize', payload);
  return { summary: data?.summary ?? '', note: data?.note ?? null, provenance: data?.provenance ?? null, error };
}

// ── Migration 020 (CMD-54/55): consent and signing go through server functions; the new columns can't be written directly. ──────────
// Each returns { data, error } with error = { code, message } (codes from the action layer: FORBIDDEN, NOT_FOUND, CONSENT_ALREADY_RECORDED,
// UNKNOWN_SCRIPT, SIGNED_LOCKED, ALREADY_SIGNED, NOTE_EMPTY, AI_DRAFT_CHANGED, UNSIGN_NOT_ALLOWED, …).
async function callConsultationAction(fn, args) {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) {
    console.error(`[API] ${fn} error:`, error.message);
    return { data: null, error: { code: error.code || 'FAILED', message: error.message } };
  }
  if (!data?.ok) return { data: data?.data ?? null, error: data?.error || { code: 'FAILED', message: 'Something went wrong.' } };
  return { data: data.data, error: null };
}

/** Add one recording's words to the transcript (migration 023). A path already in the transcript does nothing (added=false). Returns { added, transcript, language, pieces }. */
export async function addConsultationTranscriptPiece(consultationId, audioPath, text, language) {
  return callConsultationAction('consultation_add_transcript_piece', { p_consultation: consultationId, p_audio_path: audioPath, p_text: text || '', p_language: language || null });
}

/**
 * Delete one recording (migration 024): the database first (piece, segments, audio path, the words if still verbatim; refused when signed or for
 * front desk), then the audio file through the Storage API. A storage failure is returned as `storageError` and can be retried: the database
 * call is idempotent for a path that is already gone.
 */
export async function deleteConsultationRecording(consultationId, audioPath) {
  const { data, error } = await callConsultationAction('consultation_delete_recording', { p_consultation: consultationId, p_audio_path: audioPath });
  if (error) return { data: null, error, storageError: null };
  const { error: storageError } = await supabase.storage.from(CONSULTATION_BUCKETS.audio).remove([audioPath]);
  if (storageError) console.error('[API] deleteConsultationRecording storage error:', storageError.message);
  return { data, error: null, storageError: storageError || null };
}

/** answer 'agreed' | 'declined'; device 'computer' | 'phone'; script = the id of the words shown (consentScripts.js). */
export async function recordConsultationConsent(consultationId, answer, device, script) {
  return callConsultationAction('consultation_record_consent', { p_consultation: consultationId, p_answer: answer, p_device: device, p_script: script });
}

/** expectedDraftedAt: the row's ai_drafted_at as last seen (string or null). A newer draft → AI_DRAFT_CHANGED. */
export async function signConsultation(consultationId, expectedDraftedAt) {
  return callConsultationAction('consultation_sign', { p_consultation: consultationId, p_expected_drafted_at: expectedDraftedAt ?? null });
}

/** The signer, within 15 minutes of signing. */
export async function unsignConsultation(consultationId) {
  return callConsultationAction('consultation_unsign', { p_consultation: consultationId });
}

/** kind: 'xray' | 'photo'; imagePaths from uploadConsultationFile. */
export async function analyzeConsultationImages(kind, imagePaths) {
  const { data, error } = await invokeConsultationFunction('consultation-analyze-image', { kind, imagePaths });
  return { analysis: data?.analysis ?? '', error };
}

/** Most recent consultation for a booking (to resume a saved draft). */
/** Every consultation recorded for a patient, newest first (for the patient chart). */
export async function fetchConsultationsForCustomer(customerId) {
  try {
    const { data, error } = await supabase
      .from('consultations')
      .select('*')
      .eq('customer_id', customerId)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchConsultationsForCustomer error:', error.message);
    return { data: [], error };
  }
}

export async function fetchConsultationForBooking(bookingId) {
  try {
    const { data, error } = await supabase
      .from('consultations')
      .select('*')
      .eq('booking_id', bookingId)
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) throw error;
    return { data, error: null };
  } catch (error) {
    console.error('[API] fetchConsultationForBooking error:', error.message);
    return { data: null, error };
  }
}

/**
 * Create or update the consultation for a booking. `fields` uses the DB column
 * names. On the first completed save a short summary is also added to the
 * booking's treatment notes (only the first time, not on re-saves) so it
 * shows with the patient's other notes.
 *
 * Migration 020: status 'completed' now means "sign". The fields are saved with the row still a draft, then consultation_sign
 * (server) sets completed + the signature + edited_sections. expectedDraftedAt = the ai_drafted_at the page last saw (string or null).
 * If signing is refused, the fields are saved, the row stays a draft, and the error is returned (signError: true).
 */
export async function saveConsultation({ booking, consultationId, fields, status, expectedDraftedAt = null }) {
  try {
    const { user, profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: null, error: authError };
    if (!['staff', 'manager', 'admin', 'practitioner'].includes(profile.role)) {
      return { data: null, error: { code: 'FORBIDDEN', message: 'You do not have permission to save consultations.' } };
    }

    const signing = status === 'completed';
    const row = { ...fields, status: signing ? 'draft' : status };
    let saved;
    if (consultationId) {
      const { data, error } = await supabase
        .from('consultations')
        .update(row)
        .eq('id', consultationId)
        .select('*')
        .single();
      if (error) throw error;
      saved = data;
    } else {
      const { data, error } = await supabase
        .from('consultations')
        .insert({
          ...row,
          org_id: profile.org_id,
          branch_id: booking.branch_id,
          booking_id: booking.id,
          customer_id: booking.customer_id || null,
          dentist_id: booking.dentist_id || null,
          created_by: user.id,
          patient_name: booking.customer_name,
        })
        .select('*')
        .single();
      if (error) throw error;
      saved = data;
    }

    if (signing) {
      const { error: signError } = await signConsultation(saved.id, expectedDraftedAt);
      if (signError) return { data: saved, error: signError, signError: true };
      const { data: signedRow, error: readError } = await supabase.from('consultations').select('*').eq('id', saved.id).single();
      if (readError) throw readError;
      saved = signedRow;
    }

    // The treatment-note summary follows the consultation: created on the first completion and UPDATED on every later save
    // (e.g. after Edit note), so the chart never keeps a stale copy and never gets a duplicate.
    let noteError = null;
    if (status === 'completed') {
      const noteText = (fields.final_summary || fields.preliminary_summary || fields.doctor_notes || '').trim();
      if (noteText) {
        const body = `Consultation ${fields.session_date || ''}\n\n${noteText}`.trim();
        const { data: existing } = await supabase
          .from('treatment_notes')
          .select('id')
          .eq('booking_id', booking.id)
          .ilike('note', 'Consultation %')
          .order('created_at', { ascending: true })
          .limit(1)
          .maybeSingle();
        if (existing) {
          const { error: updateError } = await supabase.from('treatment_notes').update({ note: body }).eq('id', existing.id);
          noteError = updateError;
        } else {
          const note = await createTreatmentNote({ bookingId: booking.id, customerId: booking.customer_id, dentistId: booking.dentist_id, note: body });
          noteError = note.error;
        }
      }
    }
    capture('consultation_saved', { status, has_transcript: !!fields.transcript });
    return { data: saved, error: null, noteError };
  } catch (error) {
    console.error('[API] saveConsultation error:', error.message);
    return { data: null, error };
  }
}

/**
 * Get the booking's open consultation, creating an empty draft the first time.
 * Two devices opening the same booking at once is safe: the unique open-draft
 * index makes the second insert fail, and we simply read the winner's row.
 */
export async function getOrCreateConsultation(booking) {
  const existing = await fetchConsultationForBooking(booking.id);
  if (existing.error || existing.data) return existing;

  const { user, profile, error: authError } = await getAuthenticatedUser();
  if (authError) return { data: null, error: authError };
  if (!['staff', 'manager', 'admin', 'practitioner'].includes(profile.role)) {
    return { data: null, error: { code: 'FORBIDDEN', message: 'You do not have permission to start a consultation.' } };
  }

  const { error } = await supabase.from('consultations').insert({
    org_id: profile.org_id,
    branch_id: booking.branch_id,
    booking_id: booking.id,
    customer_id: booking.customer_id || null,
    dentist_id: booking.dentist_id || null,
    created_by: user.id,
    created_by_name: profile.full_name || null,
    patient_name: booking.customer_name,
    status: 'draft',
  });
  // 23505 = the other device created the draft first; just read it.
  if (error && error.code !== '23505') {
    console.error('[API] getOrCreateConsultation error:', error.message);
    return { data: null, error };
  }
  return fetchConsultationForBooking(booking.id);
}

/** Push only the changed columns of a consultation (used by live sync). */
export async function updateConsultationColumns(consultationId, columns) {
  if (!columns || Object.keys(columns).length === 0) return { data: null, error: null };
  const { data, error } = await supabase
    .from('consultations')
    .update(columns)
    .eq('id', consultationId)
    .select('*')
    .single();
  if (error) console.error('[API] updateConsultationColumns error:', error.message);
  return { data, error };
}

/** Call onRow with each updated row of this consultation. Returns an unsubscribe fn. */
export function subscribeToConsultation(consultationId, onRow) {
  const channel = supabase
    .channel(`consultation-${consultationId}`)
    .on(
      'postgres_changes',
      { event: 'UPDATE', schema: 'public', table: 'consultations', filter: `id=eq.${consultationId}` },
      (payload) => onRow(payload.new),
    )
    .subscribe();
  return () => { supabase.removeChannel(channel); };
}

/** Always start a fresh draft (used by Clear & New after a saved consultation). */
export async function createConsultationDraft(booking) {
  const { user, profile, error: authError } = await getAuthenticatedUser();
  if (authError) return { data: null, error: authError };
  if (!['staff', 'manager', 'admin', 'practitioner'].includes(profile.role)) {
    return { data: null, error: { code: 'FORBIDDEN', message: 'You do not have permission to start a consultation.' } };
  }
  const { data, error } = await supabase
    .from('consultations')
    .insert({
      org_id: profile.org_id,
      branch_id: booking.branch_id,
      booking_id: booking.id,
      customer_id: booking.customer_id || null,
      dentist_id: booking.dentist_id || null,
      created_by: user.id,
      created_by_name: profile.full_name || null,
      patient_name: booking.customer_name,
      status: 'draft',
    })
    .select('*')
    .single();
  if (error) console.error('[API] createConsultationDraft error:', error.message);
  return { data, error };
}

/**
 * Bookings that are In-Progress right now for this user's branch (all branches
 * for admins). The Doctor phone uses this to find the patient to record.
 */
export async function fetchInProgressBookings() {
  try {
    const { profile, error: authError } = await getAuthenticatedUser();
    if (authError) return { data: [], error: authError };

    let query = supabase
      .from('bookings')
      .select('id, booking_number, customer_name, treatment_name_snapshot, dentist_name_snapshot, start_time, date, branch_id')
      .eq('status', 'In-Progress')
      .order('start_datetime', { ascending: true })
      .limit(20);
    if (profile.branch_id && profile.role !== 'admin') query = query.eq('branch_id', profile.branch_id);

    const { data, error } = await query;
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchInProgressBookings error:', error.message);
    return { data: [], error };
  }
}

/**
 * Ask the server to send the user's phone(s) a "tap to record" notification.
 * Also returns a one-time 6-digit code to show on the computer: the phone asks for
 * it after the notification is tapped.
 */
export async function notifyDoctorPhone(bookingId) {
  const { data, error } = await supabase.functions.invoke('consultation-push', { body: { bookingId } });
  if (error) {
    let payload = null;
    try { payload = await error.context?.json?.(); } catch { /* not JSON */ }
    return { sent: 0, shortCode: null, expiresAt: null, error: { code: payload?.error || 'PUSH_FAILED', message: payload?.message || error.message } };
  }
  return { sent: data?.sent ?? 0, shortCode: data?.shortCode ?? null, expiresAt: data?.expiresAt ?? null, error: null };
}

/** Phone (already signed in): check the code shown on the computer before opening a patient. Never signs anyone in. */
export async function verifyPhoneCode(shortCode) {
  const { error } = await supabase.functions.invoke('phone-pair', { body: { action: 'verify', shortCode } });
  if (!error) return { ok: true, error: null };
  let payload = null;
  try { payload = await error.context?.json?.(); } catch { /* not JSON */ }
  return { ok: false, error: { code: payload?.error, message: payload?.message || 'That code could not be checked.' } };
}

/**
 * Computer: get a one-time code. purpose 'signin' (default): the long code for the QR link, the only thing that can sign a phone in.
 * purpose 'verify': 6 digits to type on a phone that is already signed in as this user.
 */
export async function createPhonePairing({ purpose = 'signin' } = {}) {
  const { data, error } = await supabase.functions.invoke('phone-pair', { body: { action: 'create', purpose } });
  if (error) {
    let payload = null;
    try { payload = await error.context?.json?.(); } catch { /* not JSON */ }
    return { code: null, shortCode: null, expiresAt: null, error: { code: payload?.error, message: payload?.message || 'Could not create a pairing code.' } };
  }
  return { code: data.code ?? null, shortCode: data.shortCode ?? null, expiresAt: data.expiresAt, error: null };
}

/** Phone: sign this phone in with the long pairing code from the QR link. (6-digit codes cannot sign in.) */
export async function redeemPhonePairing({ code }) {
  const { data, error } = await supabase.functions.invoke('phone-pair', { body: { action: 'redeem', code } });
  if (error) {
    let payload = null;
    try { payload = await error.context?.json?.(); } catch { /* not JSON */ }
    return { error: { message: payload?.message || 'This code could not be used.' } };
  }
  const { error: verifyError } = await supabase.auth.verifyOtp({ token_hash: data.tokenHash, type: 'magiclink' });
  if (verifyError) return { error: { message: 'Could not sign this phone in. Show a new code on the computer.' } };
  return { error: null };
}

/** Recent consultations (newest activity first) with the booking details, for the history list. */
export async function fetchRecentConsultations(limit = 60, { mine = true, customerId = null } = {}) {
  try {
    // mine = only consultations this login recorded; mine: false = every doctor's (a colleague covering for someone on leave).
    const { user, error: authError } = await getAuthenticatedUser();
    if (authError) throw authError;

    let query = supabase
      .from('consultations')
      .select(`
        id, booking_id, customer_id, created_by, created_by_name, attended_by_names, patient_name, status, session_date, created_at, updated_at,
        transcript, detected_language, recording_duration_seconds, audio_paths,
        preliminary_summary, xray_analysis, xray_image_paths, photo_analysis, photo_image_paths,
        additional_notes, doctor_notes, final_summary,
        bookings(booking_number, status, treatment_name_snapshot, dentist_name_snapshot)
      `)
      .order('updated_at', { ascending: false })
      .limit(limit);
    if (mine) query = query.eq('created_by', user.id);
    if (customerId) query = query.eq('customer_id', customerId);

    const { data, error } = await query;
    if (error) throw error;
    return { data: data || [], error: null };
  } catch (error) {
    console.error('[API] fetchRecentConsultations error:', error.message);
    return { data: [], error };
  }
}

/**
 * The patient's last visit before this one: their most recent Completed booking
 * (any doctor), excluding the booking being looked at. null = first visit.
 */
export async function fetchLastVisit(customerId, excludeBookingId) {
  if (!customerId) return { data: null, error: null };
  try {
    let query = supabase
      .from('bookings')
      .select('id, date, treatment_name_snapshot')
      .eq('customer_id', customerId)
      .eq('status', 'Completed')
      .order('date', { ascending: false })
      .order('start_time', { ascending: false })
      .limit(1);
    if (excludeBookingId) query = query.neq('id', excludeBookingId);
    const { data, error } = await query.maybeSingle();
    if (error) throw error;
    return { data: data || null, error: null };
  } catch (error) {
    console.error('[API] fetchLastVisit error:', error.message);
    return { data: null, error };
  }
}
