import React from 'react';
import Icon from '../../../../components/AppIcon';
import { time12 } from './calendarChrome';

const Item = ({ icon, children, action, onAction }) => (
  <div className="flex-1 min-w-[260px] flex items-center gap-2.5 px-2.5 py-2 rounded-spa bg-surface border border-border">
    <span className="shrink-0 w-6 h-6 rounded-full flex items-center justify-center" style={{ background: '#fae19e', color: '#4b3900' }}><Icon name={icon} size={13} /></span>
    <span className="flex-1 min-w-0 text-[13px] leading-snug text-text-primary">{children}</span>
    <button type="button" onClick={onAction} className="shrink-0 h-7 px-2.5 rounded-spa bg-background hover:bg-border/60 text-xs font-semibold text-text-primary spa-transition-fast">{action}</button>
  </div>
);

// "Needs attention" under the toolbar. `counts` = attentionCounts() for today. Running late and agent items have no data yet, so they are not here.
const AttentionStrip = ({ counts, dayLabel = 'today', checking = false, onAssign, onSeeWho }) => {
  const { unassigned, pending } = counts;
  if (checking || (unassigned.count === 0 && pending.count === 0)) {
    return (
      <div role="status" className="flex items-center gap-2 px-3 sm:px-4 py-2 border-b border-border bg-surface shrink-0 text-[13px] text-text-secondary">
        <span className="w-5 h-5 rounded-full flex items-center justify-center" style={{ background: '#bce0bb', color: '#00490b' }}><Icon name="Check" size={12} /></span>
        {checking ? 'Checking what needs attention…' : `Nothing needs attention on the calendar ${dayLabel}.`}
      </div>
    );
  }
  return (
    <div role="region" aria-label="Needs attention" className="flex flex-wrap items-center gap-2 px-3 sm:px-4 py-2 border-b border-border bg-surface shrink-0">
      <span className="text-[13px] font-semibold text-text-primary">Needs attention</span>
      {unassigned.count > 0 && (
        <Item icon="User" action="Assign" onAction={() => onAssign(unassigned.first.id)}>
          <strong>{unassigned.count} booking{unassigned.count === 1 ? '' : 's'}</strong> {unassigned.count === 1 ? 'has' : 'have'} no practitioner yet: {unassigned.first.name}, {time12(unassigned.first.time)}.
        </Item>
      )}
      {pending.count > 0 && (
        <Item icon="Phone" action="See who" onAction={() => onSeeWho(pending.first.id)}>
          <strong>{pending.count} not confirmed</strong> {dayLabel === 'today' ? 'for today' : 'on this day'}.
        </Item>
      )}
    </div>
  );
};

export default AttentionStrip;
