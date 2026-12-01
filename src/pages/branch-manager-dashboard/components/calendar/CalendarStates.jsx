import React from 'react';
import Icon from '../../../../components/AppIcon';

const LINE = 'rgba(0,0,0,0.08)';

// Loading (board CalFrontDeskLoading): a card with skeleton headers and blocks in four columns. aria-busy, no spinner.
export const CalendarSkeleton = () => (
  <div aria-busy="true" aria-label="Loading the calendar" className="rounded-xl bg-surface overflow-hidden" style={{ border: `1px solid ${LINE}` }}>
    <div className="flex h-12" style={{ borderBottom: `1px solid ${LINE}` }}>
      <div className="w-14 shrink-0" />
      {[0, 1, 2, 3].map((i) => <div key={i} className="flex-1 p-3" style={{ borderLeft: `1px solid ${LINE}` }}><div className="h-3.5 w-3/5 rounded-md" style={{ background: '#d4d4d4' }} /></div>)}
    </div>
    <div className="flex" style={{ height: 576 }}>
      <div className="w-14 shrink-0" />
      {[0, 1, 2, 3].map((i) => (
        <div key={i} className="flex-1 relative" style={{ borderLeft: `1px solid ${LINE}` }}>
          {[[20 + i * 30, 52], [180 + i * 20, 80], [360, 60], [470 - i * 10, 44]].map(([t, h]) => <div key={t} className="absolute left-1.5 right-1.5 rounded-lg" style={{ top: t, height: h, background: '#e6e6e6' }} />)}
        </div>
      ))}
    </div>
  </div>
);

// Error (board CalFrontDeskError): a centred card under the toolbar. `onOpenList` is omitted for roles that have no bookings list.
export const CalendarError = ({ onRetry, onOpenList, dayLabel = 'today' }) => (
  <div role="alert" className="rounded-xl bg-surface px-5 py-10 text-center" style={{ border: `1px solid ${LINE}` }}>
    <span className="mx-auto mb-3 w-10 h-10 rounded-full flex items-center justify-center" style={{ background: '#ffc4be', color: '#76000c' }}><Icon name="AlertCircle" size={18} /></span>
    <h3 className="text-[15px] font-semibold text-text-primary mb-1.5">{dayLabel === 'today' ? 'Today’s bookings' : 'The bookings'} did not load</h3>
    <p className="text-sm text-text-secondary mb-4 max-w-md mx-auto leading-snug">Nothing has changed. Bookings made online and by agents are still being saved. Try again{onOpenList ? ', or open the bookings list' : ''}.</p>
    <div className="flex items-center justify-center gap-2">
      <button type="button" onClick={onRetry} className="h-9 px-3 rounded-[10px] text-sm font-medium text-text-primary" style={{ background: 'rgba(0,0,0,0.06)' }}>Try again</button>
      {onOpenList && <button type="button" onClick={onOpenList} className="h-9 px-3 rounded-[10px] text-sm font-medium text-text-primary hover:bg-black/5">Open bookings list</button>}
    </div>
  </div>
);

// Empty range: a slim note above the (still usable) grid. (The board's centred "closed day" card needs open-days data we don't have.)
export const EmptyDayNote = ({ label }) => (
  <div role="status" className="px-3 py-2 rounded-[10px] bg-surface text-[13px] text-text-secondary shrink-0" style={{ border: `1px solid ${LINE}` }}>No bookings {label}. Click or drag an empty slot to add one.</div>
);

// Board CalFrontDeskPaused: full-width yellow bar above the page. Demo data only until the AI budget state exists.
export const AgentsPausedBanner = () => (
  <div role="status" className="flex items-center gap-3 px-5 py-3 shrink-0" style={{ background: '#fae19e', color: '#4b3900' }}>
    <div className="flex-1"><span className="font-semibold">Agents are paused.</span> The AI budget is used up. Confirmations still send from fixed templates. Running-late notices and replies wait for a person.</div>
    <a href="#" onClick={(e) => e.preventDefault()} className="shrink-0 whitespace-nowrap font-semibold" style={{ color: '#4b3900' }}>Details</a>
  </div>
);

// Board CalFrontDeskEmpty: a closed day replaces the grid. There is no open-days data yet, so this only shows with demo data (Saturdays).
export const ClosedDayCard = ({ label, closedText, nextLabel, onNext, onHours }) => (
  <div role="status" className="rounded-xl bg-surface px-5 py-12 text-center" style={{ border: `1px solid ${LINE}` }}>
    <span className="mx-auto mb-3 w-10 h-10 rounded-full flex items-center justify-center" style={{ background: '#e2e2e2' }}><Icon name="Calendar" size={18} /></span>
    <h3 className="text-[15px] font-semibold text-text-primary mb-1.5">No bookings on {label}</h3>
    <p className="text-sm text-text-secondary mb-4 max-w-sm mx-auto leading-snug">{closedText}</p>
    <div className="flex items-center justify-center gap-2">
      <button type="button" onClick={onNext} className="h-9 px-3 rounded-[10px] text-sm font-medium text-text-primary" style={{ background: 'rgba(0,0,0,0.06)' }}>{nextLabel}</button>
      <button type="button" onClick={onHours} className="h-9 px-3 rounded-[10px] text-sm font-medium text-text-primary hover:bg-black/5">Change opening hours</button>
    </div>
  </div>
);
