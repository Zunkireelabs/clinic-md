import React from 'react';
import Icon from '../../../../components/AppIcon';

// Loading: a placeholder grid shaped like the real one (columns of cards). aria-busy, no spinner.
export const CalendarSkeleton = () => (
  <div aria-busy="true" aria-label="Loading the calendar" className="m-3 sm:m-4 rounded-spa-lg border border-border bg-surface overflow-hidden">
    <div className="flex h-12 border-b border-border">
      <div className="w-14 shrink-0" />
      {[0, 1, 2, 3].map((i) => <div key={i} className="flex-1 p-3 border-l border-border"><div className="h-3.5 w-3/5 rounded bg-border/70 animate-pulse" /></div>)}
    </div>
    <div className="flex" style={{ height: 420 }}>
      <div className="w-14 shrink-0" />
      {[0, 1, 2, 3].map((i) => (
        <div key={i} className="flex-1 relative border-l border-border">
          {[[20 + i * 30, 52], [180 + i * 20, 80], [330, 60]].map(([t, h]) => <div key={t} className="absolute left-1.5 right-1.5 rounded-spa bg-border/70 animate-pulse" style={{ top: t, height: h }} />)}
        </div>
      ))}
    </div>
  </div>
);

// Error: only when nothing is loaded yet. `onOpenList` is omitted for roles that have no bookings list.
export const CalendarError = ({ onRetry, onOpenList }) => (
  <div role="alert" className="m-3 sm:m-4 rounded-spa-lg border border-border bg-surface px-5 py-10 text-center">
    <span className="mx-auto mb-3 w-10 h-10 rounded-full flex items-center justify-center" style={{ background: '#ffc4be', color: '#76000c' }}><Icon name="AlertCircle" size={20} /></span>
    <h3 className="font-heading text-base font-semibold text-text-primary mb-1">The bookings did not load</h3>
    <p className="text-sm text-text-secondary mb-4 max-w-md mx-auto">Nothing has changed. Bookings made online and by agents are still being saved. Try again{onOpenList ? ', or open the bookings list' : ''}.</p>
    <div className="flex items-center justify-center gap-2">
      <button type="button" onClick={onRetry} className="inline-flex items-center gap-2 h-9 px-4 rounded-spa bg-text-primary text-white text-sm font-medium"><Icon name="RefreshCw" size={14} />Try again</button>
      {onOpenList && <button type="button" onClick={onOpenList} className="h-9 px-4 rounded-spa border border-border text-sm font-medium text-text-primary hover:bg-background">Open bookings list</button>}
    </div>
  </div>
);

// Empty range: a slim note above the (still usable) grid.
export const EmptyDayNote = ({ label }) => (
  <div role="status" className="px-3 sm:px-4 py-1.5 border-b border-border bg-background text-[13px] text-text-secondary shrink-0">No bookings {label}. Click or drag an empty slot to add one.</div>
);
