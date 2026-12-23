import React, { useState, useRef, useEffect } from 'react';
import Icon from '../../../../components/AppIcon';
import { FOCUS_RING } from '../../../../components/ui/PanelFormKit';
import MiniMonthCalendar from './MiniMonthCalendar';

const LINE = 'rgba(0,0,0,0.16)';
const ctl = `h-9 rounded-[10px] font-medium text-[14px] spa-transition-fast ${FOCUS_RING}`;

// Board title: "Tuesday 1 December" for a day, "1 – 4 December" / "28 Nov – 1 Dec" for 4 days. No year.
function formatDateTitle(dateStr, viewMode) {
  const d = new Date(dateStr + 'T00:00:00');
  if (viewMode === '4day') {
    const end = new Date(d);
    end.setDate(end.getDate() + 3);
    if (d.getMonth() === end.getMonth()) return `${d.getDate()} – ${end.toLocaleDateString('en-GB', { day: 'numeric', month: 'long' })}`;
    const f = (x) => x.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
    return `${f(d)} – ${f(end)}`;
  }
  return d.toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });
}

// Click-outside + Esc for one popover.
function usePopover(open, setOpen) {
  const ref = useRef(null);
  useEffect(() => {
    if (!open) return undefined;
    const onDown = (e) => { if (ref.current && !ref.current.contains(e.target)) setOpen(false); };
    const onKey = (e) => { if (e.key === 'Escape') { e.preventDefault(); setOpen(false); } }; // claimed: the panel / rebook handlers must not also act on this Esc
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    return () => { document.removeEventListener('mousedown', onDown); document.removeEventListener('keydown', onKey); };
  }, [open, setOpen]);
  return ref;
}

// The calendar's top bar, to the board (CalFrontDeskDay): Today · ‹ › · date title on the left; "By practitioner", the practitioner
// filter, the view segment, ⋯ (shortcuts and who is away) and New booking on the right. The shortcuts tip state lives in the
// caller because the "?" shortcut toggles it.
const CalendarToolbar = ({
  staffLabel, staffLabelPlural, locationLabel, enableChairs,
  columnMode, setColumnMode, awayList,
  currentDate, setCurrentDate, viewMode, setViewMode, goToday, goPrev, goNext,
  tipOpen, setTipOpen,
  showTreatmentOnly, setShowTreatmentOnly, selectedPositions, setSelectedPositions, calendarPositionOptions,
  practitioners = [], selectedDentistIds = [], setSelectedDentistIds = () => {},
  futureViews = false, onFutureView,
  onNewBooking, branchId,
}) => {
  const [dateOpen, setDateOpen] = useState(false);
  const [groupOpen, setGroupOpen] = useState(false);
  const [filterOpen, setFilterOpen] = useState(false);
  const dateRef = usePopover(dateOpen, setDateOpen);
  const groupRef = usePopover(groupOpen, setGroupOpen);
  const filterRef = usePopover(filterOpen, setFilterOpen);
  const tipRef = usePopover(tipOpen, setTipOpen);

  const filterCount = selectedDentistIds.length + selectedPositions.length;
  const filterLabel = selectedDentistIds.length === 1
    ? (practitioners.find(p => p.id === selectedDentistIds[0])?.name || '1 selected')
    : filterCount === 0 ? `All ${staffLabelPlural.toLowerCase()}`.replace('dentists', 'practitioners') : `${filterCount} selected`;
  const toggleId = (id) => setSelectedDentistIds(prev => (prev.includes(id) ? prev.filter(x => x !== id) : [...prev, id]));

  const views = [{ key: 'day', label: 'Day' }, { key: '4day', label: '4 days' }, ...(futureViews ? [{ key: 'week', label: 'Week' }, { key: 'month', label: 'Month' }] : [])];

  return (
    <div className="flex flex-wrap sm:flex-nowrap items-center gap-2 shrink-0">
      {/* Left: Today · ‹ › · date title */}
      <div className="flex items-center gap-2 w-full sm:w-auto sm:min-w-0">
        <button
          onClick={goToday}
          title="Today (T)"
          aria-keyshortcuts="t"
          className={`${ctl} px-3 shrink-0 text-text-primary hover:bg-black/10`}
          style={{ background: 'rgba(0,0,0,0.06)' }}
        >
          Today
        </button>
        <button onClick={goPrev} className={`${ctl} w-9 shrink-0 flex items-center justify-center text-[#474747] hover:bg-black/5`} aria-label="Previous"
          title={viewMode === '4day' ? 'Previous 4 days (J or ←)' : 'Previous day (J or ←)'} aria-keyshortcuts="j ArrowLeft">
          <Icon name="ChevronLeft" size={18} />
        </button>
        <button onClick={goNext} className={`${ctl} w-9 shrink-0 flex items-center justify-center text-[#474747] hover:bg-black/5`} aria-label="Next"
          title={viewMode === '4day' ? 'Next 4 days (K or →)' : 'Next day (K or →)'} aria-keyshortcuts="k ArrowRight">
          <Icon name="ChevronRight" size={18} />
        </button>
        <div className="relative min-w-0" ref={dateRef}>
          <button
            onClick={() => setDateOpen(prev => !prev)}
            className={`h-9 max-w-full flex items-center gap-1.5 px-2 text-[17px] font-semibold text-text-primary rounded-[10px] hover:bg-black/5 spa-transition-fast ${FOCUS_RING}`}
            aria-haspopup="dialog"
            aria-expanded={dateOpen}
          >
            <span className="truncate">{formatDateTitle(currentDate, viewMode)}</span>
            <Icon name="ChevronDown" size={16} className={`spa-transition-fast ${dateOpen ? 'rotate-180' : ''}`} />
          </button>
          {dateOpen && (
            <div className="absolute left-0 top-full max-sm:fixed max-sm:top-auto mt-1 bg-surface border border-border rounded-spa-lg shadow-spa-elevated z-dropdown p-3 max-w-[calc(100vw-16px)]">
              <MiniMonthCalendar selectedDate={currentDate} branchId={branchId} onDateSelect={(d) => { setCurrentDate(d); setDateOpen(false); }} />
            </div>
          )}
        </div>
      </div>

      {/* Right */}
      <div className="flex flex-wrap sm:flex-nowrap items-center gap-2 ml-auto sm:min-w-0">
        {/* By practitioner / By chair */}
        {enableChairs && (
          <div className="relative shrink-0" ref={groupRef}>
            <button type="button" onClick={() => setGroupOpen(prev => !prev)} aria-haspopup="listbox" aria-expanded={groupOpen}
              className={`${ctl} inline-flex items-center gap-1.5 px-3 bg-surface text-text-primary whitespace-nowrap`} style={{ border: `1px solid ${LINE}` }}>
              {columnMode === 'chair' ? `By ${locationLabel.toLowerCase()}` : 'By practitioner'}
              <Icon name="ChevronDown" size={14} />
            </button>
            {groupOpen && (
              <div role="listbox" aria-label="Group columns by" className="absolute right-0 top-full mt-1 w-48 bg-surface border border-border rounded-spa-lg shadow-spa-elevated z-dropdown py-1">
                {[{ key: 'dentist', label: 'By practitioner' }, { key: 'chair', label: `By ${locationLabel.toLowerCase()}` }].map(o => (
                  <button key={o.key} role="option" aria-selected={columnMode === o.key} onClick={() => { setColumnMode(o.key); setGroupOpen(false); }}
                    className="w-full flex items-center justify-between px-3 py-2 text-[14px] text-text-primary hover:bg-background text-left">
                    {o.label}{columnMode === o.key && <Icon name="Check" size={14} />}
                  </button>
                ))}
              </div>
            )}
          </div>
        )}

        {/* Practitioner filter (positions live inside it) */}
        {columnMode === 'dentist' && (
          <div className="relative min-w-0" ref={filterRef}>
            <button type="button" onClick={() => setFilterOpen(prev => !prev)} aria-haspopup="dialog" aria-expanded={filterOpen}
              className={`${ctl} inline-flex max-w-full items-center gap-1.5 px-3 bg-surface text-text-primary whitespace-nowrap`} style={{ border: `1px solid ${filterCount ? '#1b1b1b' : LINE}` }}>
              <Icon name="Filter" size={16} />
              <span className="hidden sm:inline truncate">{filterLabel}</span>
              <Icon name="ChevronDown" size={14} />
            </button>
            {filterOpen && (
              <div role="dialog" aria-label="Filter practitioners" className="absolute right-0 top-full mt-1 w-64 bg-surface border border-border rounded-spa-lg shadow-spa-elevated z-dropdown">
                <div className="flex items-center justify-between px-3 pt-2.5 pb-1">
                  <span className="text-xs font-semibold text-text-secondary uppercase tracking-wider">Practitioners</span>
                  {filterCount > 0 && <button onClick={() => { setSelectedDentistIds([]); setSelectedPositions([]); }} className="text-xs text-text-primary underline">Clear all</button>}
                </div>
                <div className="max-h-[220px] overflow-y-auto px-1.5 pb-1.5 space-y-0.5">
                  {practitioners.map(p => (
                    <label key={p.id} className="flex items-center gap-2 px-2 py-1.5 rounded-sm cursor-pointer hover:bg-background">
                      <input type="checkbox" checked={selectedDentistIds.includes(p.id)} onChange={() => toggleId(p.id)} className="w-3.5 h-3.5 rounded-sm" />
                      <span className="text-[13px] text-text-primary truncate">{p.name}</span>
                    </label>
                  ))}
                </div>
                <div className="border-t border-border px-3 pt-2 pb-1 text-xs font-semibold text-text-secondary uppercase tracking-wider">Position</div>
                <label className="flex items-center gap-2 px-3.5 py-1.5 cursor-pointer hover:bg-background">
                  <input type="checkbox" checked={showTreatmentOnly} onChange={(e) => setShowTreatmentOnly(e.target.checked)} className="w-3.5 h-3.5 rounded-sm" />
                  <span className="text-[13px] text-text-primary">Treatment staff only</span>
                </label>
                <div className="max-h-[140px] overflow-y-auto px-1.5 pb-1.5 space-y-0.5">
                  {calendarPositionOptions.map(pos => (
                    <label key={pos} className="flex items-center gap-2 px-2 py-1.5 rounded-sm cursor-pointer hover:bg-background">
                      <input type="checkbox" checked={selectedPositions.includes(pos)}
                        onChange={(e) => setSelectedPositions(prev => (e.target.checked ? [...prev, pos] : prev.filter(p => p !== pos)))} className="w-3.5 h-3.5 rounded-sm" />
                      <span className="text-[13px] text-text-primary">{pos}</span>
                    </label>
                  ))}
                </div>
              </div>
            )}
          </div>
        )}

        {/* View segment */}
        <div role="group" aria-label="View" className="shrink-0 flex items-center p-0.5 gap-0.5 rounded-[10px]" style={{ background: 'rgba(0,0,0,0.06)' }}>
          {views.map(v => {
            const live = v.key === 'day' || v.key === '4day';
            const on = live && viewMode === v.key;
            return (
              <button
                key={v.key}
                onClick={() => (live ? setViewMode(v.key) : onFutureView?.(v.label))}
                aria-pressed={on}
                title={v.key === 'day' ? 'Day view (D)' : v.key === '4day' ? '4-Day view (F)' : `${v.label} view: coming soon`}
                aria-keyshortcuts={v.key === 'day' ? 'd' : v.key === '4day' ? 'f' : undefined}
                className={`h-8 px-3 rounded-[8px] text-[14px] font-medium whitespace-nowrap spa-transition-fast ${FOCUS_RING}`}
                style={{ background: on ? '#fff' : 'transparent', boxShadow: on ? '0 1px 2px rgba(0,0,0,0.12)' : 'none', color: on ? '#000' : '#474747' }}
              >
                {v.label}
              </button>
            );
          })}
        </div>

        {/* ⋯ : who is away + shortcuts */}
        <div className="relative shrink-0" ref={tipRef}>
          <button type="button" onClick={() => setTipOpen(prev => !prev)} className={`${ctl} w-9 shrink-0 flex items-center justify-center text-[#474747] hover:bg-black/5`}
            aria-label="Calendar options: shortcuts and drag-and-drop tips" title="Shortcuts (?)" aria-keyshortcuts="?" aria-expanded={tipOpen}>
            <Icon name="MoreHorizontal" size={18} />
          </button>
          {tipOpen && (
            <div role="dialog" aria-label="Keyboard shortcuts" className="absolute right-0 top-full mt-1 w-72 bg-surface border border-border rounded-spa-lg shadow-spa-elevated z-dropdown p-4 text-[13px] text-text-secondary leading-relaxed text-left">
              {awayList.length > 0 && (
                <div className="mb-3 pb-3 border-b border-border">
                  <p className="font-medium text-xs uppercase tracking-wider text-text-tertiary mb-2">{awayList.length} away today</p>
                  <div className="space-y-1">
                    {awayList.map(a => (
                      <div key={a.id} className="flex items-center gap-1.5">
                        <span className={`w-1.5 h-1.5 rounded-full shrink-0 ${a.status === 'Absent' ? 'bg-error' : 'bg-warning'}`} />
                        <span className="truncate text-text-primary">{a.name}</span>
                        <span className="ml-auto text-text-tertiary">{a.status === 'Absent' ? 'Absent' : 'On leave'}</span>
                      </div>
                    ))}
                  </div>
                </div>
              )}
              <p className="font-medium text-xs uppercase tracking-wider text-text-tertiary mb-2">Keyboard shortcuts</p>
              <dl className="space-y-1.5">
                {[
                  ['T', 'Today'],
                  ['J / ←', viewMode === '4day' ? 'Previous 4 days' : 'Previous day'],
                  ['K / →', viewMode === '4day' ? 'Next 4 days' : 'Next day'],
                  ['D', 'Day view'],
                  ['F', '4-Day view'],
                  ...(onNewBooking ? [['N', 'New booking']] : []),
                  ['Esc', 'Close popover, menu or panel'],
                  ['?', 'Show / hide this list'],
                ].map(([key, label]) => (
                  <div key={key} className="flex items-center justify-between gap-3">
                    <dt>{label}</dt>
                    <dd><kbd className="px-1.5 py-0.5 rounded-[4px] border border-border bg-background text-[11px] text-text-primary">{key}</kbd></dd>
                  </div>
                ))}
              </dl>
              <p className="mt-3 pt-3 border-t border-border text-xs text-text-tertiary">
                Drag a booking to reschedule it (Pending, or before its start time; not paid, in progress or closed). Drag on an empty column to start a new booking.
              </p>
            </div>
          )}
        </div>

        {onNewBooking ? (
          <button type="button" onClick={onNewBooking} title="New booking (N)" aria-keyshortcuts="n"
            className={`${ctl} inline-flex shrink-0 items-center gap-1.5 px-3 text-white whitespace-nowrap hover:opacity-90`} style={{ background: '#1b1b1b' }}>
            <Icon name="Plus" size={16} />
            New booking
          </button>
        ) : (
          <span className="h-9 inline-flex items-center px-3 rounded-full text-[13px] font-medium text-text-primary whitespace-nowrap" style={{ background: '#e2e2e2' }}>View only</span>
        )}
      </div>
    </div>
  );
};

export default CalendarToolbar;
