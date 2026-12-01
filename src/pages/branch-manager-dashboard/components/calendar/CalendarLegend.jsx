import React from 'react';

const chip = { display: 'inline-flex', alignItems: 'center', height: 18, padding: '0 6px', borderRadius: 9999, fontSize: 11, fontWeight: 600 };

// Only marks the calendar can show today (no agent mark: no data yet).
const CalendarLegend = ({ canCreate }) => (
  <div className="flex flex-wrap items-center gap-x-4 gap-y-1 px-3 sm:px-4 pt-2 text-xs text-text-secondary shrink-0">
    <span className="inline-flex items-center gap-1.5"><span style={{ ...chip, background: '#ffc4be', color: '#76000c' }}>Penicillin</span>Alert on the patient’s record</span>
    <span className="inline-flex items-center gap-1.5"><span style={{ ...chip, background: '#e2e2e2', color: '#1b1b1b' }}>New</span>First visit</span>
    <span className="inline-flex items-center gap-1.5"><span aria-hidden="true" style={{ width: 16, height: 10, border: '1px dashed #8a5a00', background: 'repeating-linear-gradient(135deg, rgba(138,90,0,0.10) 0 3px, transparent 3px 6px)' }} />Running over</span>
    <span className="ml-auto">Faded = done · {canCreate ? 'Press N for a new booking, T for today' : 'Press T for today'}</span>
  </div>
);

export default CalendarLegend;
