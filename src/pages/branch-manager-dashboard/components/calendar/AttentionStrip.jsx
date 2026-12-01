import React from 'react';
import Icon from '../../../../components/AppIcon';
import { time12 } from './calendarChrome';

const LINE = 'rgba(0,0,0,0.08)';

// One card, as attn_item() on the board.
const Item = ({ icon, children, action, onAction, agent = false }) => (
  <div className="flex-1 min-w-[260px] flex items-center gap-2.5 px-2.5 py-2 rounded-[10px] bg-surface" style={{ border: `1px solid ${LINE}` }}>
    <span className="shrink-0 w-6 h-6 rounded-full flex items-center justify-center" style={{ background: '#fae19e', color: '#4b3900' }}><Icon name={icon} size={13} /></span>
    <span className="flex-1 min-w-0 text-[13px] leading-[1.3] text-text-primary">{children}</span>
    <button type="button" onClick={onAction} className="shrink-0 inline-flex items-center gap-1 h-7 px-2.5 rounded-[8px] text-[12px] font-semibold"
      style={agent ? { background: '#F1EAFF', color: '#5A1FCF' } : { background: 'rgba(0,0,0,0.06)', color: '#000' }}>
      {agent && <Icon name="Sparkle" size={12} />}{action}
    </button>
  </div>
);

// "Needs attention" under the toolbar. `counts` = attentionCounts() for the day on screen. `late` / `askedTwice` / `agentsPaused` have no
// real source yet and only arrive through calendarDemo.js (VITE_CALENDAR_DEMO_DATA).
const AttentionStrip = ({ counts, late = null, askedTwice = false, agentsPaused = false, dayLabel = 'today', checking = false, onAssign, onSeeWho, onLateAction }) => {
  const { unassigned, pending } = counts;
  if (checking || (!late && unassigned.count === 0 && pending.count === 0)) {
    return (
      <div role="status" className="flex items-center gap-2 px-3 py-2 rounded-[10px] bg-surface text-[13px] text-text-secondary shrink-0" style={{ border: `1px solid ${LINE}` }}>
        <span className="w-5 h-5 rounded-full flex items-center justify-center" style={{ background: '#bce0bb', color: '#00490b' }}><Icon name="Check" size={12} /></span>
        {checking ? 'Checking what needs attention…' : `Nothing needs attention on the calendar ${dayLabel}.`}
      </div>
    );
  }
  return (
    <div role="region" aria-label="Needs attention" className="flex flex-wrap items-center gap-2 shrink-0">
      <span className="shrink-0 text-[13px] font-semibold text-text-primary">Needs attention</span>
      {late && (
        <Item icon="Clock" agent={!agentsPaused} action={agentsPaused ? 'Write to them' : 'Tell them'} onAction={onLateAction}>
          <strong>{late.name} is running {late.minutes} min late.</strong> {agentsPaused ? `Agents are paused: message the next ${late.next} patients yourself.` : `${late.next} patients are next.`}
        </Item>
      )}
      {unassigned.count > 0 && (
        <Item icon="User" action="Assign" onAction={() => onAssign(unassigned.first.id)}>
          <strong>{unassigned.count} online booking{unassigned.count === 1 ? '' : 's'}</strong> {unassigned.count === 1 ? 'has' : 'have'} no practitioner yet: {unassigned.first.name}, {time12(unassigned.first.time)}.
        </Item>
      )}
      {pending.count > 0 && (
        <Item icon="Phone" action="See who" onAction={() => onSeeWho(pending.first.id)}>
          <strong>{pending.count} not confirmed</strong> {dayLabel === 'today' ? 'for today' : 'on this day'}.{askedTwice ? ' The agent asked twice; call them.' : ''}
        </Item>
      )}
    </div>
  );
};

export default AttentionStrip;
