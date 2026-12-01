import React, { useEffect, useRef, useState } from 'react';
import Icon from '../../../../components/AppIcon';
import { slotFromPointer } from './calendarSlots';
import { placeBarText } from '../../../../components/ui/bookingPanel/rebookPlacement';
import { to12h } from '../../../../components/ui/bookingPanel/panelFormat';

// Pick-a-time mode for Reschedule (moves the booking) and Book again (creates a new one): board CalBookAgainPlace.
// A dark bar over the top of the calendar with Cancel, a dashed ghost at the hovered slot, and a card that follows the cursor.
// Placing is the grid's own click (handleEmptySlotClick); this component only draws. Esc is handled by useCalendarPanels.
const SNAP_MIN = 10; // same as CalendarGrid's click snap (HOVER_SNAP_MIN)
const TOP_PAD = 12;  // same as CalendarGrid's TOP_PAD

const clock = (m) => `${String(Math.floor(m / 60) % 24).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;

export default function RebookOverlay({ source, gridRef, onCancel }) {
  const cardRef = useRef(null);
  const [ghost, setGhost] = useState(null);   // { left, top, width, height, label }
  const [bar, setBar] = useState({ left: 264, right: 32, top: 80 });
  const mins = parseInt(source.duration, 10) || 30;

  // The bar sits above the grid's header row, spanning the grid.
  useEffect(() => {
    const place = () => {
      const r = gridRef?.current?.getBoundingClientRect();
      if (r) setBar({ left: Math.max(8, r.left), right: Math.max(8, window.innerWidth - r.right), top: Math.max(8, r.top - 76) });
    };
    place();
    // The panel closing reflows the grid after this mounts, so re-measure when the grid resizes and once after the close animation.
    const ro = typeof ResizeObserver !== 'undefined' && gridRef?.current ? new ResizeObserver(place) : null;
    ro?.observe(gridRef.current);
    const t = setTimeout(place, 350);
    window.addEventListener('resize', place);
    return () => { ro?.disconnect(); clearTimeout(t); window.removeEventListener('resize', place); };
  }, [gridRef]);

  useEffect(() => {
    const onMove = (e) => {
      const card = cardRef.current;
      const grid = gridRef?.current;
      const r = grid?.getBoundingClientRect();
      const over = !!r && e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
      if (card) { card.style.left = `${Math.min(e.clientX + 24, window.innerWidth - 232)}px`; card.style.top = `${e.clientY + 24}px`; card.style.opacity = over ? '0.95' : '0.5'; }
      const col = over ? document.elementFromPoint(e.clientX, e.clientY)?.closest?.('[data-cal-column]') : null;
      if (!col || !grid) { setGhost(null); return; }
      const hourHeight = parseFloat(grid.dataset.hourHeight);
      const openHour = parseInt(grid.dataset.openHour, 10);
      const rect = col.getBoundingClientRect();
      const slot = slotFromPointer({ clientY: e.clientY, columnTop: rect.top, hourHeight, topPad: TOP_PAD, openHour, closeHour: 24, snapMin: SNAP_MIN });
      if (!slot) { setGhost(null); return; }
      const start = slot.hour * 60 + slot.minute;
      setGhost({
        left: rect.left + 2, width: rect.width - 4, top: rect.top + TOP_PAD + ((start - openHour * 60) / 60) * hourHeight + 1, height: (mins / 60) * hourHeight - 2,
        label: `${to12h(clock(start))}–${to12h(clock(start + mins))}`,
      });
    };
    document.addEventListener('mousemove', onMove);
    return () => document.removeEventListener('mousemove', onMove);
  }, [gridRef, mins]);

  const { lead, text } = placeBarText(source);
  return (
    <>
      <div role="status" aria-live="polite" className="fixed z-notification flex items-center gap-3 h-12 pl-4 pr-3 rounded-xl text-white text-[13px] shadow-[0_8px_24px_rgba(0,0,0,0.22)]"
        style={{ background: '#1b1b1b', left: bar.left, right: bar.right, top: bar.top }}>
        <Icon name="Calendar" size={16} />
        <span className="flex-1 min-w-0 truncate"><strong>{lead}:</strong> {text}</span>
        <button type="button" onClick={onCancel} className="h-7 px-2.5 rounded-lg bg-white/15 hover:bg-white/25 font-medium shrink-0">Cancel</button>
      </div>
      {ghost && (
        <div aria-hidden="true" className="fixed pointer-events-none z-notification rounded-lg px-2 py-1 text-[12px] font-semibold"
          style={{ left: ghost.left, top: ghost.top, width: ghost.width, height: ghost.height, border: '2px dashed #1b1b1b', background: 'rgba(0,0,0,0.04)', boxSizing: 'border-box' }}>{ghost.label}</div>
      )}
      <div ref={cardRef} aria-hidden="true" className="fixed pointer-events-none z-notification w-[220px] px-3 py-2.5 rounded-[10px] bg-surface shadow-[0_8px_24px_rgba(0,0,0,0.22)]" style={{ left: -9999, top: -9999, opacity: 0.95 }}>
        <div className="text-[13px] font-semibold">{source.customerName}</div>
        <div className="text-[12px] text-text-secondary">{[source.treatmentName, source.duration].filter(Boolean).join(' · ')}</div>
      </div>
    </>
  );
}
