import React from 'react';
import Icon from '../../../../components/AppIcon';

const chip = { display: 'inline-flex', alignItems: 'center', height: 18, padding: '0 6px', borderRadius: 9999, fontSize: 11, fontWeight: 600 };

// Marks the calendar can show. The agent entry only appears when agent marks exist (demo data for now).
const CalendarLegend = ({ canCreate, agentEntry = false }) => (
  <div className="flex flex-wrap items-center gap-x-3.5 gap-y-1 text-[12px] text-text-secondary shrink-0">
    {agentEntry && (
      <span className="inline-flex items-center gap-1.5">
        <span className="w-4 h-4 rounded-full inline-flex items-center justify-center" style={{ background: '#F1EAFF', color: '#5A1FCF' }}><Icon name="Sparkle" size={10} /></span>Confirmed or booked by an agent
      </span>
    )}
    <span className="inline-flex items-center gap-1.5"><span style={{ ...chip, background: '#ffc4be', color: '#76000c' }}>Penicillin</span>Alert on the patient’s record</span>
    <span className="inline-flex items-center gap-1.5"><span style={{ ...chip, background: '#e2e2e2', color: '#1b1b1b' }}>New</span>First visit</span>
    <span className="inline-flex items-center gap-1.5"><span aria-hidden="true" style={{ width: 16, height: 10, border: '1px dashed #8a5a00', background: 'repeating-linear-gradient(135deg, rgba(138,90,0,0.10) 0 3px, transparent 3px 6px)' }} />Running over</span>
    <span className="ml-auto">Faded = done · {canCreate ? 'Press N for a new booking, T for today' : 'Press T for today'}</span>
  </div>
);

export default CalendarLegend;
