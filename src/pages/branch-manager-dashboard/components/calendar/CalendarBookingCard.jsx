import React, { useState, useRef, useEffect, useCallback } from 'react';
import { useDraggable } from '@dnd-kit/core';
import { useOptionalAuth } from '../../../../contexts/AuthContext';
import { CSS } from '@dnd-kit/utilities';
import Icon from '../../../../components/AppIcon';

import { getBookingStatusColors } from '../../../../utils/bookingStatusColors';
import { useBookingHover, HOVER_CARD_ID } from './BookingHoverCard';
import { statusLine, minutesOver, alertChip } from './calendarChrome';

// Convert "HH:MM" or "HH:MM:SS" to 12h format
function to12h(timeStr) {
  if (!timeStr) return '';
  const [h, m] = timeStr.split(':').map(Number);
  const period = h >= 12 ? 'pm' : 'am';
  const h12 = h === 0 ? 12 : h > 12 ? h - 12 : h;
  return `${h12}:${String(m).padStart(2, '0')}${period}`;
}

// Board range: "2:30–3:15 pm", or "11:30 am–12:15 pm" when the period differs
function compactRange12h(startStr, endStr) {
  if (!startStr) return '';
  const spaced = (t) => t.replace(/(am|pm)$/, ' $1');
  const start = spaced(to12h(startStr));
  if (!endStr) return start;
  const end = spaced(to12h(endStr));
  return start.slice(-2) === end.slice(-2) ? `${start.slice(0, -3)}–${end}` : `${start}–${end}`;
}

// Statuses that cannot be dragged (terminal states)
const NON_DRAGGABLE_STATUSES = ['Completed', 'Cancelled', 'No Show'];

function getNepalNow() {
  return new Date(new Date().toLocaleString('en-US', { timeZone: 'Asia/Kathmandu' }));
}

// Confirmed/In-Progress lock once their start time has passed; Pending stays
// movable even if overdue, since staff still need to reschedule/assign it.
function isTimeLocked(booking) {
  if (booking.status === 'Pending') return false;
  if (!booking.date || !booking.startTime) return false;
  const start = new Date(`${booking.date}T${booking.startTime}`);
  return getNepalNow() >= start;
}

// Check if booking can be dragged
// TODO(CMD-224): practitioners may only move their own bookings; unify with panelPermissions once 224 merges (this base has no linked-dentist id).
export function canDragBooking(booking, role) {
  // Read-only viewers never move bookings
  if (role === 'admin_viewer') return false;
  // Cannot drag terminal statuses
  if (NON_DRAGGABLE_STATUSES.includes(booking.status)) return false;
  // Cannot drag paid bookings
  if (booking.paymentStatus === 'paid') return false;
  // Cannot drag locked bookings (day-closed)
  if (booking.isLocked) return false;
  // Cannot drag once the booking has started — status check catches an early
  // start (before the scheduled slot), isTimeLocked catches an overdue one.
  if (booking.status === 'In-Progress') return false;
  if (isTimeLocked(booking)) return false;
  return true;
}

const CalendarBookingCard = ({ booking, style, onClick, columnMode = 'dentist', onResize, isSelected = false, onSelect, isPanelSelected = false, isLinkedActive = false, onSharedActivate, onSharedDeactivate }) => {
  const colors = getBookingStatusColors(booking.status);
  const isPaid = booking.paymentStatus === 'paid';
  const isDraggable = canDragBooking(booking, useOptionalAuth()?.profile?.role);
  // status check catches a treatment started before its scheduled slot, which
  // isTimeLocked (wall-clock vs. scheduled start) would otherwise miss.
  const isLocked = booking.isLocked || booking.status === 'In-Progress' || isTimeLocked(booking);

  // Hover card: one shared popover (see BookingHoverCard.jsx). Not shown for the booking already open in the side panel.
  const { ref: cardRef, handlers: hoverHandlers, open: hoverOpen, hideNow } = useBookingHover(booking, { draggable: isDraggable, suppress: isPanelSelected });
  const [isResizing, setIsResizing] = useState(false);
  const [resizeDir, setResizeDir] = useState(null); // 'top' or 'bottom'
  const [resizeDelta, setResizeDelta] = useState(0);
  const resizeStartY = useRef(null);
  const canResize = false; // Disabled: resize handles temporarily turned off

  const handleResizeStart = useCallback((e, direction) => {
    if (!canResize) return;
    e.stopPropagation();
    e.preventDefault();
    resizeStartY.current = e.clientY;
    setIsResizing(true);
    setResizeDir(direction);
    setResizeDelta(0);

    const handleMouseMove = (me) => {
      setResizeDelta(me.clientY - resizeStartY.current);
    };

    const handleMouseUp = (me) => {
      document.removeEventListener('mousemove', handleMouseMove);
      document.removeEventListener('mouseup', handleMouseUp);
      const finalDelta = me.clientY - resizeStartY.current;
      setIsResizing(false);
      setResizeDir(null);
      setResizeDelta(0);
      resizeStartY.current = null;
      if (Math.abs(finalDelta) > 5 && onResize) {
        onResize(booking, finalDelta, direction);
      }
    };

    document.addEventListener('mousemove', handleMouseMove);
    document.addEventListener('mouseup', handleMouseUp);
  }, [canResize, booking, onResize]);

  // Setup draggable
  const {
    attributes,
    listeners,
    setNodeRef,
    transform,
    isDragging,
  } = useDraggable({
    id: booking._colDentistId
      ? `${booking.bookingId || booking.id}__${booking._colDentistId}`
      : (booking.bookingId || booking.id),
    data: {
      booking,
      type: 'booking',
    },
    disabled: !isDraggable,
  });

  const dragStyle = transform ? {
    transform: CSS.Translate.toString(transform),
    zIndex: 9999,
    opacity: isDragging ? 0.9 : 1,
    boxShadow: isDragging ? '0 8px 24px rgba(0,0,0,0.2)' : undefined,
  } : {};

  const durationMins = (() => {
    if (!booking.startTime || !booking.endTime) return null;
    const [sh, sm] = booking.startTime.split(':').map(Number);
    const [eh, em] = booking.endTime.split(':').map(Number);
    return (eh * 60 + em) - (sh * 60 + sm);
  })();

  const rangeLabel = compactRange12h(booking.startTime, booking.endTime);
  const cardHeight = typeof style?.height === 'number' ? style.height : parseFloat(style?.height) || 0;
  const isTall = cardHeight >= 56;
  const isShort = cardHeight > 0 && cardHeight < 50;
  const sharedLabel = booking.isShared ? `Shared with ${booking.dentistName}` : null;
  const now = getNepalNow();
  const status = statusLine(booking, now);
  const over = minutesOver(booking, now);
  const overExtendPx = over > 0 && durationMins > 0 && cardHeight > 0 ? Math.round(over * (cardHeight / durationMins)) : 0;
  const alert = alertChip(booking.patientAlerts);
  const hasNotes = !!(booking.specialRequests || booking.patientNotes);
  const showNotesIcon = hasNotes && !alert; // an alert chip replaces the notes icon
  const TONE = { green: '#00490b', yellow: '#4b3900', gray: '#474747', plain: 'inherit' };
  // Board: a booking with no practitioner (the Unassigned column) is a dashed yellow card that says what to do.
  const isUnassignedCard = !booking.dentistId && !booking.isShared;
  const agentMark = booking.agentMark && ['Confirmed', 'Completed'].includes(booking.status) && (
    <span aria-label="Confirmed by the Follow-up agent" title="Confirmed by the Follow-up agent" className="shrink-0 w-[18px] h-[18px] rounded-full inline-flex items-center justify-center" style={{ background: '#F1EAFF', color: '#5A1FCF' }}><Icon name="Sparkle" size={11} /></span>
  );
  const chips = (alert || booking.isNewCustomer) && (
    <>
      {alert && (
        <span title={`Alert: ${alert.full}${alert.more ? ` (+${alert.more} more)` : ''}`} className="inline-flex items-center h-[18px] px-1.5 rounded-full text-[11px] font-semibold leading-none max-w-full truncate"
          style={alert.tone === 'red' ? { background: '#ffc4be', color: '#76000c' } : { background: '#e2e2e2', color: '#1b1b1b' }}>
          {alert.label}{alert.more ? ` +${alert.more}` : ''}
        </span>
      )}
      {booking.isNewCustomer && <span className="inline-flex items-center h-[18px] px-1.5 rounded-full text-[11px] font-semibold leading-none" style={{ background: '#e2e2e2', color: '#1b1b1b' }}>New</span>}
    </>
  );

  return (
    <div
      ref={(node) => {
        cardRef.current = node;
        setNodeRef(node);
      }}
      className={`absolute left-1 right-1 rounded-[8px] box-border overflow-visible outline-hidden focus-visible:ring-2 focus-visible:ring-primary/60 transition-shadow duration-150 ease-out hover:z-dropdown hover:shadow-[0_4px_12px_rgba(0,0,0,0.16)] ${
        isDraggable && !isResizing ? 'cursor-grab active:cursor-grabbing' : 'cursor-pointer'
      } ${isSelected ? 'ring-2 ring-violet-500 ring-offset-1' : ''} ${isPanelSelected ? 'z-3 shadow-[0_4px_12px_rgba(0,0,0,0.16)]' : ''}`}
      data-booking-card="true"
      data-booking-key={booking.bookingId || booking.id}
      data-booking-id={booking.isShared ? booking.bookingId : undefined}
      data-shared={booking.isShared ? 'true' : undefined}
      data-bar={booking.isShared ? colors.bar : undefined}
      style={{
        ...style,
        ...(isResizing ? {} : dragStyle),
        ...(isResizing && resizeDir === 'bottom' ? { height: Math.max((style?.height || 60) + resizeDelta, 20), zIndex: 9999 } : {}),
        ...(isResizing && resizeDir === 'top' ? { top: (style?.top || 0) + resizeDelta, height: Math.max((style?.height || 60) - resizeDelta, 20), zIndex: 9999 } : {}),
        // Board card: white, 1px line, no status bar (the status reads in the text line). Secondary copies of a shared booking are a touch lighter.
        backgroundColor: isUnassignedCard ? '#fff8e1' : booking._isFaded ? '#fafafa' : '#ffffff',
        border: isPanelSelected ? '2px solid #1b1b1b' : isUnassignedCard ? '1px dashed #4b3900' : over > 0 ? '1px solid #8a5a00' : '1px solid rgba(0,0,0,0.14)',
        opacity: isDragging ? 0.3 : booking.status === 'Completed' ? 0.55 : 1,
        // Linked highlight (all copies of the hovered/focused/open shared booking); the panel border wins on the open card.
        ...(isLinkedActive && !isPanelSelected && !isDragging ? { outline: '1.5px solid #1b1b1b', outlineOffset: 1 } : {}),
      }}
      onClick={(e) => {
        if (!isDragging && !isResizing) {
          e.stopPropagation();
          hideNow();
          if (onSelect && (e.metaKey || e.ctrlKey)) {
            onSelect(booking, e);
          } else {
            onClick(booking);
          }
        }
      }}
      tabIndex={0}
      aria-label={`${booking.customerName}, ${booking.status}, ${rangeLabel}${booking.treatmentName ? `, ${booking.treatmentName}` : ''}`}
      aria-describedby={hoverOpen ? HOVER_CARD_ID : undefined}
      onKeyDown={(e) => {
        hoverHandlers.onKeyDown(e);
        if (!e.defaultPrevented && e.key === 'Enter' && e.target === e.currentTarget && !isResizing) { e.preventDefault(); hideNow(); onClick(booking); }
      }}
      onPointerEnter={(e) => { hoverHandlers.onPointerEnter?.(e); if (booking.isShared) onSharedActivate?.(booking.bookingId); }}
      onPointerLeave={(e) => { hoverHandlers.onPointerLeave?.(e); if (booking.isShared) onSharedDeactivate?.(); }}
      onFocus={(e) => { hoverHandlers.onFocus?.(e); if (booking.isShared) onSharedActivate?.(booking.bookingId); }}
      onBlur={(e) => { hoverHandlers.onBlur?.(e); if (booking.isShared) onSharedDeactivate?.(); }}
    >
      {/* Drag handle area — middle section of card, not edges */}
      <div
        className={`px-2 py-[5px] h-full flex flex-col gap-px overflow-hidden`}
        {...(isDraggable && !isResizing ? { ...listeners, ...attributes, tabIndex: -1, role: undefined, 'aria-describedby': undefined } : {})}
      >
        {isShort ? (
          <div className="flex flex-col justify-center gap-px min-w-0">
            <div className="flex items-center gap-1.5 min-w-0">
              <span className="flex-1 min-w-0 font-body font-semibold text-[13px] leading-[1.3] text-text-primary truncate">{booking.customerName}</span>
              {agentMark}
              {sharedLabel && <span title={sharedLabel} aria-label={sharedLabel} className="shrink-0 text-text-tertiary"><Icon name="Users" size={11} /></span>}
              {showNotesIcon && <span className="shrink-0" title="Has notes" aria-label="Has notes" style={{ color: booking.patientNotes ? '#C98A12' : undefined }}><Icon name="AlertTriangle" size={11} /></span>}
              <span className="shrink-0 font-data text-[11px] text-text-secondary whitespace-nowrap tabular-nums">{rangeLabel}</span>
            </div>
            {chips && cardHeight >= 40 && <div className="flex items-center gap-1 min-w-0">{chips}</div>}
          </div>
        ) : isUnassignedCard ? (
          <>
            <div className="font-data text-[11px] leading-[13px] text-text-secondary shrink-0">{rangeLabel}</div>
            <div className="font-body font-semibold text-[13px] leading-[15px] text-text-primary truncate shrink-0">{booking.customerName}</div>
            <div className="font-body text-xs leading-[14px] text-text-secondary truncate shrink-0">{booking.treatmentName}</div>
            <div className="text-[11px] font-semibold leading-[13px] truncate shrink-0" style={{ color: '#4b3900' }}>{booking.createdByName ? 'No practitioner' : 'Booked online'} · assign</div>
          </>
        ) : (
          <>
            <div className="flex items-center gap-1.5 min-w-0 shrink-0">
              <span className="flex-1 min-w-0 font-body font-semibold text-[13px] leading-[15px] text-text-primary truncate">{booking.customerName}</span>
              <span className="flex items-center gap-1 shrink-0 text-text-tertiary">
                {agentMark}
                {sharedLabel && (
                  <span title={sharedLabel} aria-label={sharedLabel} className="flex items-center gap-0.5">
                    <Icon name="Users" size={12} />
                    <span className="text-[10px] font-data leading-none">{booking.sharedCount}</span>
                  </span>
                )}
                {showNotesIcon && <span title="Has notes" aria-label="Has notes" style={booking.patientNotes ? { color: '#C98A12' } : undefined}><Icon name="AlertTriangle" size={12} /></span>}
                {isLocked && <Icon name="Lock" size={12} title="Locked" />}
                {!isLocked && isPaid && <Icon name="Check" size={12} title="Paid" />}
              </span>
            </div>
            <div className="font-body text-xs text-text-secondary leading-[14px] truncate shrink-0">
              {rangeLabel}{booking.treatmentName ? ` · ${booking.treatmentName}` : ''}
            </div>
            <div className="flex items-center gap-1 min-w-0 shrink-0 overflow-hidden">
              <span className="text-[11px] font-semibold leading-[13px] whitespace-nowrap" style={{ color: TONE[status.tone] }}>{status.label}</span>
              {chips}
            </div>
            {isTall && columnMode === 'chair' && booking.dentistName && (
              <div className="font-body text-[11px] text-text-tertiary leading-tight truncate shrink-0">
                {booking.dentistName}
              </div>
            )}
            {isTall && columnMode === 'dentist' && booking.chairName && (
              <div className="font-body text-[11px] text-text-tertiary leading-tight truncate shrink-0">
                {booking.chairName}
              </div>
            )}
          </>
        )}
      </div>

      {overExtendPx > 0 && (
        <div aria-hidden="true" className="absolute pointer-events-none" style={{ left: -1, right: -1, top: cardHeight, height: overExtendPx, border: '1px dashed #8a5a00', borderTop: 0, borderRadius: '0 0 8px 8px', background: 'repeating-linear-gradient(135deg, rgba(138,90,0,0.10) 0 6px, transparent 6px 12px)' }} />
      )}

      {/* Resize handles for shared booking cards */}
      {canResize && (
        <>
          <div
            className="absolute -top-1 left-0 right-0 h-3 cursor-n-resize z-10 group/resize-top"
            onMouseDown={(e) => handleResizeStart(e, 'top')}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="absolute top-1 left-1 right-1 h-1 rounded-full bg-violet-400/60 group-hover/resize-top:bg-violet-500 transition-colors" />
          </div>
          <div
            className="absolute -bottom-1 left-0 right-0 h-3 cursor-s-resize z-10 group/resize-bottom"
            onMouseDown={(e) => handleResizeStart(e, 'bottom')}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="absolute bottom-1 left-1 right-1 h-1 rounded-full bg-violet-400/60 group-hover/resize-bottom:bg-violet-500 transition-colors" />
          </div>
        </>
      )}

    </div>
  );
};

export default CalendarBookingCard;
