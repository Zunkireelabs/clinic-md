import React, { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate, useParams } from 'react-router-dom';
import Icon from '../../../../components/AppIcon';
import { statusLine } from './calendarChrome';

// ── Hover-card controller (module singleton) ──────────────────────────────────────────────────────────────────────────
// One popover for the whole calendar. Cards report enter/leave/focus; this decides when to show it:
//  * ~350ms hover intent on first open; once something is open (or was closed < 600ms ago, "warm"), switching to another
//    booking is instant. Closing waits 150ms after the pointer leaves BOTH the card and the popover, so the pointer can
//    travel into the popover (it is interactive: phone link, copy buttons).
//  * suppressed while a mouse button is down (any drag: booking, block, drag-to-create), while a modal dialog is open,
//    and for touch pointers.
export const HOVER_CARD_ID = 'booking-hover-card';
const OPEN_DELAY = 350;
const CLOSE_DELAY = 150;
const WARM_MS = 600;

let state = { booking: null, anchor: null, draggable: false, id: 0 };
const listeners = new Set();
let openTimer = null;
let closeTimer = null;
let lastClosedAt = 0;
let pointerDown = false;
const emit = () => listeners.forEach((l) => l());
const subscribe = (l) => { listeners.add(l); return () => listeners.delete(l); };
const getState = () => state;

const modalOpen = () => !!document.querySelector('[aria-modal="true"]');
const canHoverDevice = () => typeof window === 'undefined' || !window.matchMedia || window.matchMedia('(hover: hover)').matches;

function setOpen(booking, anchor, draggable) {
  clearTimeout(openTimer); clearTimeout(closeTimer);
  state = { booking, anchor, draggable, id: state.id + 1 };
  emit();
}
function hide() {
  clearTimeout(openTimer); clearTimeout(closeTimer);
  if (state.booking) { lastClosedAt = Date.now(); state = { booking: null, anchor: null, draggable: false, id: state.id + 1 }; emit(); }
}
function scheduleClose() {
  clearTimeout(openTimer); clearTimeout(closeTimer);
  closeTimer = setTimeout(hide, CLOSE_DELAY);
}
function request(booking, anchor, draggable, { immediate = false } = {}) {
  clearTimeout(closeTimer); clearTimeout(openTimer);
  if (pointerDown || modalOpen()) return;
  const warm = state.booking || Date.now() - lastClosedAt < WARM_MS;
  if (immediate || warm) setOpen(booking, anchor, draggable);
  else openTimer = setTimeout(() => { if (!pointerDown && !modalOpen()) setOpen(booking, anchor, draggable); }, OPEN_DELAY);
}

if (typeof document !== 'undefined') {
  document.addEventListener('pointerdown', (e) => {
    if (e.target?.closest?.(`#${HOVER_CARD_ID}`)) return; // pressing inside the popover (copy buttons, phone link) must not dismiss it
    pointerDown = true; hide();
  }, true);
  const up = () => { pointerDown = false; };
  document.addEventListener('pointerup', up, true);
  document.addEventListener('pointercancel', up, true);
  window.addEventListener('blur', hide);
  window.addEventListener('scroll', hide, true);
}

// Props to spread on a booking element (card or overflow row). `suppress` = e.g. the booking open in the side panel.
export function useBookingHover(booking, { draggable = false, suppress = false } = {}) {
  const ref = useRef(null);
  const key = booking.bookingId || booking.id;
  const open = useSyncExternalStore(subscribe, () => (getState().booking && (getState().booking.bookingId || getState().booking.id) === key && getState().anchor === ref.current));
  // capture the element now: React clears ref.current before this cleanup runs, which left the popover stuck after a view switch
  useEffect(() => { const el = ref.current; return () => { if (getState().anchor === el) hide(); }; }, []);
  const handlers = {
    onPointerEnter: (e) => {
      if (e.pointerType !== 'mouse' || suppress || !canHoverDevice()) return;
      request(booking, ref.current, draggable);
    },
    onPointerLeave: (e) => { if (e.pointerType === 'mouse') scheduleClose(); },
    onFocus: (e) => {
      if (suppress || e.target !== e.currentTarget || !e.target.matches?.(':focus-visible')) return;
      request(booking, ref.current, draggable);
    },
    onBlur: (e) => { if (e.target === e.currentTarget) hide(); },
    onKeyDown: (e) => {
      if (e.key === 'Escape' && getState().booking) { e.preventDefault(); hide(); }
    },
  };
  return { ref, handlers, open, hideNow: hide };
}

// id of the booking whose popover is open, so linked highlights (shared-booking copies) survive the pointer moving
// from the card onto its popover.
export function useHoverCardBookingId() {
  return useSyncExternalStore(subscribe, () => (getState().booking ? (getState().booking.bookingId || getState().booking.id) : null));
}

// ── Content ───────────────────────────────────────────────────────────────────────────────────────────────────────────
const AMBER = { fill: '#FBF5E6', text: '#7A5408' };

function to12h(t) {
  if (!t) return '';
  const [h, m] = t.split(':').map(Number);
  return `${h % 12 === 0 ? 12 : h % 12}:${String(m).padStart(2, '0')}${h >= 12 ? 'pm' : 'am'}`;
}
export function compactRange(startStr, endStr) { // board: "12:15–1:00 pm", "11:30 am–12:15 pm"
  if (!startStr) return '';
  const sp = (t) => t.replace(/(am|pm)$/, ' $1');
  const a = sp(to12h(startStr));
  if (!endStr) return a;
  const b = sp(to12h(endStr));
  return a.slice(-2) === b.slice(-2) ? `${a.slice(0, -3)}–${b}` : `${a}–${b}`;
}
const npr = (n) => `NPR ${Number(n || 0).toLocaleString('en-IN')}`;
export const formatPhone = (raw) => {
  if (!raw) return '';
  const s = String(raw).replace(/[\s-]/g, '');
  const m = s.match(/^\+?(977)?(\d{10})$/);
  if (m) return `+977 ${m[2]}`;
  const m2 = s.match(/^(\+\d{1,3})(\d{6,})$/);
  return m2 ? `${m2[1]} ${m2[2]}` : String(raw);
};
export const initialsOf = (name) => String(name || '').split(/\s+/).filter((w) => w && !/^dr\.?$/i.test(w)).slice(0, 2).map((w) => w[0]).join('').toUpperCase();

// "ALERTS" block shared by the hover card and the side panel's Details tab: patient notes + this visit's special request.
export function AlertsBlock({ patientNotes, specialRequests, className = '' }) {
  if (!patientNotes && !specialRequests) return null;
  const rows = [
    patientNotes && { key: 'p', icon: 'AlertTriangle', text: patientNotes, tag: 'Patient' },
    specialRequests && { key: 'v', icon: 'MessageSquare', text: specialRequests, tag: 'This visit' },
  ].filter(Boolean);
  return (
    <div className={`rounded-spa px-3 py-2 space-y-1.5 ${className}`} style={{ backgroundColor: AMBER.fill, color: AMBER.text }} role="note" aria-label="Alerts">
      {rows.map((r) => (
        <div key={r.key} className="flex items-start gap-2 text-[13px] leading-snug">
          <Icon name={r.icon} size={14} className="mt-0.5 shrink-0" />
          <span className="flex-1 min-w-0 wrap-break-word" style={{ display: '-webkit-box', WebkitLineClamp: 3, WebkitBoxOrient: 'vertical', overflow: 'hidden' }}>{r.text}</span>
          <span className="shrink-0 text-[10px] uppercase tracking-wider opacity-70 mt-0.5">{r.tag}</span>
        </div>
      ))}
    </div>
  );
}

// Board CalFrontDeskHover: name + status chip; time · treatment; practitioner · chair; alert chips; agent line; price · paid state + Open chart;
// number · hint. (Notes text, discount and previous due have no place on the board; they show only when the booking has them.)
const CHIP = { green: ['#bce0bb', '#00490b'], yellow: ['#fae19e', '#4b3900'], gray: ['#e2e2e2', '#1b1b1b'] };
export function BookingHoverContent({ booking, draggable }) {
  const range = compactRange(booking.startTime, booking.endTime);
  const names = (booking.dentistName || '').split(/,\s*/).filter(Boolean);
  const shownNames = names.length > 2 ? `${names.slice(0, 2).join(', ')} +${names.length - 2}` : names.join(', ');
  const amount = booking.finalAmount ?? booking.baseAmount;
  const paidText = booking.paymentStatus === 'paid' ? 'paid' : booking.paymentStatus === 'partial' ? 'partly paid' : 'not paid';
  const prev = booking.previousDue;
  const sl = statusLine(booking, new Date(new Date().toLocaleString('en-US', { timeZone: 'Asia/Kathmandu' })));
  const [chipBg, chipInk] = CHIP[sl.tone === 'plain' ? 'gray' : sl.tone === 'green' ? 'green' : sl.tone === 'yellow' ? 'yellow' : 'gray'];
  const touch = typeof window !== 'undefined' && window.matchMedia && !window.matchMedia('(hover: hover)').matches;
  const { orgSlug } = useParams();
  const navigate = useNavigate();
  // Same rule and route as the booking panel's "Open chart" (BookingActionModal): needs the patient and the org slug.
  const openChart = booking.customerId && orgSlug ? () => navigate(`/${orgSlug}/patients/${booking.customerId}`) : null;
  return (
    <div className="p-[14px] flex flex-col gap-2 text-[14px] text-text-primary">
      <div className="flex items-center gap-2 min-w-0">
        <span className="flex-1 min-w-0 text-[15px] font-semibold truncate">{booking.customerName}</span>
        {booking.isNewCustomer && <span className="shrink-0 inline-flex items-center h-5 px-2 rounded-full text-[12px] font-medium" style={{ background: '#e2e2e2', color: '#1b1b1b' }}>New</span>}
        <span className="shrink-0 inline-flex items-center h-5 px-2 rounded-full text-[12px] font-medium whitespace-nowrap" style={{ background: chipBg, color: chipInk }}>{sl.label}</span>
      </div>
      <div>{[range, booking.treatmentName].filter(Boolean).join(' · ')}</div>
      {(names.length > 0 || booking.chairName) && <div className="text-text-secondary">{[shownNames, booking.chairName].filter(Boolean).join(' · ')}</div>}
      {booking.patientAlerts?.length > 0 && (
        <div className="flex flex-wrap gap-1.5" aria-label="Alerts on the patient's record">
          {booking.patientAlerts.map((a, i) => (
            <span key={i} title={a.text} className="inline-flex items-center h-5 px-2 rounded-full text-[12px] font-medium max-w-full truncate"
              style={a.severity === 'note' ? { background: '#e2e2e2', color: '#1b1b1b' } : { background: '#ffc4be', color: '#76000c' }}>{a.text}</span>
          ))}
        </div>
      )}
      <AlertsBlock patientNotes={booking.patientNotes} specialRequests={booking.specialRequests} />
      {booking.agentMark && (
        <div className="flex items-center gap-1.5 text-[13px]">
          <span className="shrink-0 inline-flex items-center gap-1 h-5 px-2 rounded-full text-[12px] font-medium whitespace-nowrap" style={{ background: '#F1EAFF', color: '#5A1FCF' }}><Icon name="Sparkle" size={12} />Follow-up agent</span>
          <span className="text-text-secondary">Confirmed by SMS reply yesterday</span>
        </div>
      )}
      <div className="flex items-center justify-between gap-2 pt-2 text-[13px]" style={{ borderTop: '1px solid rgba(0,0,0,0.08)' }}>
        <span className="tabular-nums">{[amount != null ? npr(amount) : null, paidText].filter(Boolean).join(' · ')}{booking.discountAmount > 0 ? ` · −${npr(booking.discountAmount)} discount` : ''}{prev?.amount > 0 ? ` · prev. due ${npr(prev.amount)}` : ''}</span>
        {openChart && <button type="button" onClick={openChart} className="shrink-0 font-medium text-text-primary underline underline-offset-2 hover:no-underline">Open chart</button>}
      </div>
      <div className="text-[12px] text-text-secondary">{[booking.bookingNumber, !touch ? (draggable ? 'Drag to move · Click for details' : 'Click for details') : null].filter(Boolean).join(' · ')}</div>
    </div>
  );
}

// ── Layer: positions + renders the single popover ─────────────────────────────────────────────────────────────────────
export function BookingHoverLayer() {
  const { booking, anchor, draggable, id } = useSyncExternalStore(subscribe, getState);
  const tooltipRef = useRef(null);
  const [pos, setPos] = useState(null);
  const [shown, setShown] = useState(false);
  const reduce = typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;

  useLayoutEffect(() => {
    if (!booking || !anchor || !tooltipRef.current) { setPos(null); return; }
    const W = 320;
    const H = tooltipRef.current.offsetHeight;
    const r = anchor.getBoundingClientRect();
    const M = 8; const GAP = 6;
    const panel = document.querySelector('[data-side-panel]');
    const pr = panel ? panel.getBoundingClientRect() : null;
    const rightBound = (pr && pr.width > 0 && pr.left < window.innerWidth ? Math.min(window.innerWidth, pr.left) : window.innerWidth) - M;
    const clampTop = (t) => Math.max(M, Math.min(t, window.innerHeight - M - H));
    let left; let top; let side;
    if (r.right + GAP + W <= rightBound) { side = 'right'; left = r.right + GAP; top = clampTop(r.top); }
    else if (r.left - GAP - W >= M) { side = 'left'; left = r.left - GAP - W; top = clampTop(r.top); }
    else {
      // Not enough room beside the card: below, else above, centred on the card and clamped inside the usable width.
      left = Math.max(M, Math.min(r.left + r.width / 2 - W / 2, rightBound - W));
      if (r.bottom + GAP + H <= window.innerHeight - M) { side = 'below'; top = r.bottom + GAP; }
      else { side = 'above'; top = Math.max(M, r.top - GAP - H); }
    }
    setPos({ left, top, side });
  }, [id, booking, anchor]);

  useEffect(() => {
    setShown(false);
    if (!booking) return undefined;
    const raf = requestAnimationFrame(() => setShown(true));
    return () => cancelAnimationFrame(raf);
  }, [id, !!booking]); // eslint-disable-line react-hooks/exhaustive-deps

  if (!booking) return null;
  const hiddenUntilPlaced = !pos;
  const offset = { right: '-4px, 0', left: '4px, 0', below: '0, -4px', above: '0, 4px' }[pos?.side || 'right'];
  // Invisible bridge across the 6px gap so the pointer never leaves the card+popover union while crossing.
  const bridge = { right: { left: -8, top: 0, bottom: 0, width: 8 }, left: { right: -8, top: 0, bottom: 0, width: 8 }, below: { top: -8, left: 0, right: 0, height: 8 }, above: { bottom: -8, left: 0, right: 0, height: 8 } }[pos?.side || 'right'];
  return createPortal(
    <div
      id={HOVER_CARD_ID}
      role="tooltip"
      ref={tooltipRef}
      onPointerEnter={() => { clearTimeout(closeTimer); }}
      onPointerLeave={scheduleClose}
      className="fixed z-dropdown cal-board"
      style={{
        // portalled to <body>, so it must opt back into the board's font and leading (Inter / line-height normal otherwise)
        fontFamily: 'var(--font-family-body)',
        top: pos?.top ?? 0, left: pos?.left ?? 0, width: 320,
        visibility: hiddenUntilPlaced ? 'hidden' : 'visible',
        opacity: shown || reduce ? 1 : 0,
        transform: shown || reduce ? 'translate(0, 0)' : `translate(${offset})`,
        transition: reduce ? 'none' : 'opacity 120ms ease-out, transform 120ms ease-out',
      }}
    >
      <div aria-hidden="true" className="absolute" style={bridge} />
      <div className="bg-surface rounded-xl" style={{ boxShadow: '0 8px 24px rgba(0,0,0,0.18)' }}>
        <BookingHoverContent booking={booking} draggable={draggable} />
      </div>
    </div>,
    document.body
  );
}
