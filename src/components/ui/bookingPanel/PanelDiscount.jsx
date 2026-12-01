import React, { useState } from 'react';
import Icon from '../../AppIcon';
import CustomSelect from '../CustomSelect';
import { getDiscountView } from './panelLogic';
import { to12h, formatWhen } from './panelFormat';

// Discount tab of the booking panel (CMD-216 commit 4, boards CalPanelDiscount / …Approval / …Waiting / …Applied / …Closed).
// Display only: the money rules stay in panelLogic (resolveDiscountRows / getDiscountSummary / getDiscountLimits) and every write is the
// modal's own handleApplyDiscount / onApplyDiscount. The footer (Apply / Send for approval / Collect / Close) is the modal's panel footer.
const npr = (n) => `NPR ${Number(n || 0).toLocaleString('en-IN')}`;
const TONES = {
  yellow: { bg: '#fff8e1', bd: '#fae19e', ink: '#4b3900', icon: 'AlertTriangle' },
  red: { bg: '#fff1ef', bd: '#ffc4be', ink: '#76000c', icon: 'AlertTriangle' },
  gray: { bg: '#f7f7f7', bd: 'var(--color-border)', ink: 'var(--color-text-primary)', icon: 'Lock' },
  green: { bg: '#eef8ee', bd: '#bce0bb', ink: '#00490b', icon: 'CheckCircle' },
};
const input = 'h-8 px-2.5 rounded-lg border border-black/15 bg-surface text-[13px] text-text-primary tabular-nums focus:outline-none focus:border-[#1b1b1b]';

function Note({ tone, title, children, role }) {
  const t = TONES[tone];
  return (
    <div role={role || (tone === 'red' ? 'alert' : 'status')} className="flex gap-2.5 p-3 rounded-[10px] text-[13px]" style={{ background: t.bg, border: `1px solid ${t.bd}` }}>
      <Icon name={t.icon} size={16} className="shrink-0 mt-px" style={{ color: t.ink }} />
      <div className="flex flex-col gap-1 min-w-0">
        <span className="font-semibold" style={{ color: t.ink }}>{title}</span>
        {children}
      </div>
    </div>
  );
}

function Money({ rows }) {
  return (
    <div className="flex flex-col text-[13px]">
      {rows.map(([k, v, strong]) => (
        <div key={k} className={`flex justify-between py-1.5 tabular-nums ${strong ? 'border-t border-border font-semibold' : ''}`}><span>{k}</span><span>{v}</span></div>
      ))}
    </div>
  );
}

const Small = ({ children }) => <p className="text-[12px] text-text-secondary">{children}</p>;
const Label = ({ children }) => <p className="text-[13px] font-medium text-text-primary mb-1.5">{children}</p>;

export default function PanelDiscount({ ctx }) {
  const {
    DISCOUNT_HARD_CAP, approvers, booking, checkedRowIds, clearRowOverride, discountError, discountExceedsCap, discountExceedsLimit, discountLimitLabel, discountMaxPercent,
    discountReason, discountType, discountValue, isLoading, onApplyDiscount, relatedBookings, reloadRelated, resolveRowDiscount, rowDiscountOverrides,
    discountReadOnly, selectedApprover, selectedDiscountIds, setDiscountError, setDiscountReason, setDiscountSuccess, setDiscountType, setDiscountValue, setIsLoading, setRowOverride,
    setSelectedApprover, setSelectedDiscountIds, discountEffPercent,
  } = ctx;
  const [ownOpen, setOwnOpen] = useState(() => new Set());
  const { view, why, waiting, applied: hasApplied } = getDiscountView(booking, relatedBookings);
  const errorNote = discountError ? <Note tone="red" title={discountError} /> : null;

  // ---- Closed -------------------------------------------------------------------------------------------------------------------------------------------------
  if (view === 'closed') {
    const text = {
      paid: 'It is fully paid. A discount can’t change money already taken.',
      locked: 'This day has been closed, so nothing on it can change.',
      cancelled: 'This booking was cancelled.',
      'no-show': 'This booking was a no-show.',
      other: 'A discount can’t be changed in this state.',
    }[why];
    return <Note tone="gray" title="Discount is closed for this booking"><span>{text}</span></Note>;
  }

  // ---- Rows (this booking first, then the same-day siblings) -------------------------------------------------------------------------------------------------
  const siblings = relatedBookings || [];
  const rows = [
    { id: booking.bookingId, name: booking.treatment, base: Number(booking.baseAmount || 0), discount: Number(booking.discountAmount || 0), status: booking.discountStatus, reason: booking.discountReason,
      when: to12h(booking.startTime || booking.time), updatedAt: booking.updatedAt, requestedTo: booking.discountRequestedTo, who: booking.dentist?.name },
    ...siblings.map((r) => ({ id: r.id, name: r.treatment?.name || 'Treatment', base: Number(r.base_amount || 0), discount: Number(r.discount_amount || 0), status: r.discount_status, reason: r.discount_reason,
      when: to12h(r.start_time), updatedAt: r.updated_at, requestedTo: r.discount_requested_to, who: r.dentist?.name })),
  ];
  const rate = (r) => (r.base > 0 ? Math.round((r.discount / r.base) * 1000) / 10 : 0);

  // ---- Waiting section (above the form): who it was sent to, the amounts and the reason. No time: there is no requested-at column. ----------------------------------------
  let waitingSection = null;
  if (waiting) {
    const pend = rows.filter((r) => r.status === 'pending');
    const amount = pend.reduce((s, r) => s + r.discount, 0);
    const first = pend[0];
    const approver = approvers.find((a) => a.id === first?.requestedTo)?.fullName;
    waitingSection = (
      <Note tone="yellow" title={`Waiting for ${approver || 'an approver'} to approve`}>
        <span>{pend.map((r) => `${rate(r)}% on ${r.name}`).join(' and ')} ({npr(amount)} in all).{first?.reason ? ` Reason: “${first.reason}”.` : ''}</span>
      </Note>
    );
  }

  // ---- Applied section (above the form; the form below stays usable as before) -----------------------------------------------------------------------------------------
  let appliedSection = null;
  if (hasApplied) {
    const applied = rows.filter((r) => r.discount > 0 && r.status !== 'pending');
    const amount = applied.reduce((s, r) => s + r.discount, 0);
    const remove = async (r) => {
      if (!onApplyDiscount) return;
      setIsLoading(true);
      setDiscountError(null);
      const result = await onApplyDiscount(r.id, { discountType: 'fixed', discountValue: 0, discountReason: 'Discount cancelled' });
      if (result?.error) setDiscountError(result.error.message || 'Failed to cancel discount.');
      else { setDiscountSuccess('removed'); await reloadRelated?.(); }
      setIsLoading(false);
    };
    appliedSection = (
      <div className="space-y-2">
        <Note tone="green" title="Discount applied"><span>{npr(amount)} off across {applied.length} treatment{applied.length === 1 ? '' : 's'}.</span></Note>
        <div>
          {applied.map((r) => (
            <div key={r.id} className="flex items-center gap-2.5 py-2.5 border-t border-border">
              <div className="flex-1 min-w-0">
                <div className="text-[13px] font-semibold">{r.name}</div>
                <div className="text-[12px] text-text-secondary">{[`${rate(r)}%`, r.reason].filter(Boolean).join(' · ')}</div>
              </div>
              <span className="text-[13px] tabular-nums">− {npr(r.discount)}</span>
              {!discountReadOnly && <button type="button" disabled={isLoading} onClick={() => remove(r)} className="h-7 px-2.5 text-[13px] font-medium rounded-lg hover:bg-background disabled:opacity-50">Remove</button>}
            </div>
          ))}
        </div>
        {!discountReadOnly && <Small>Applying a new discount below replaces it. Removing one puts the full price back.</Small>}
      </div>
    );
  }

  // Read-only roles (CMD-224) see what was applied or is waiting, never the form.
  if (discountReadOnly) {
    return waitingSection || appliedSection
      ? <div className="space-y-4">{waitingSection}{appliedSection}</div>
      : <Note tone="gray" title="No discount on this booking" />;
  }

  // ---- Form (within the limit) and Approval (above it) ---------------------------------------------------------------------------------------------------------
  const multi = siblings.length > 0;
  const toggle = (id, on) => {
    setSelectedDiscountIds((prev) => { const next = new Set(prev); if (on) next.add(id); else next.delete(id); return next; });
    if (!on) clearRowOverride(id);
  };
  const plans = rows.filter((r) => selectedDiscountIds.has(r.id)).map((r) => ({ r, plan: resolveRowDiscount(r.id) }));
  const before = plans.reduce((s, { r }) => s + r.base, 0);
  const off = plans.reduce((s, { r, plan }) => s + (plan.value > 0 ? plan.amount : (r.status === 'pending' ? 0 : r.discount)), 0);
  const paid = booking.paymentStatus === 'partial' ? Number(booking.amountPaid || 0) : 0;
  const money = [['Before discount', npr(before), false], ['Discount', `− ${npr(off)}`, false]];
  if (paid > 0) money.push(['Already paid', `− ${npr(paid)}`, false]);
  money.push(['To pay', npr(Math.max(before - off - paid, 0)), true]);

  return (
    <div className="space-y-4">
      {waitingSection}
      {appliedSection}
      <div>
        <Label>Discount</Label>
        <div className="flex items-center gap-3 flex-wrap">
          <div role="group" aria-label="Discount type" className="inline-flex gap-0.5 p-0.5 rounded-[10px] bg-background">
            {[['percentage', 'Percent'], ['fixed', 'NPR']].map(([type, label]) => (
              <button key={type} type="button" aria-pressed={discountType === type} onClick={() => setDiscountType(type)}
                className={`h-8 px-3.5 rounded-lg text-[13px] font-medium ${discountType === type ? 'bg-surface shadow-[0_1px_2px_rgba(0,0,0,0.12)]' : ''}`}>{label}</button>
            ))}
          </div>
          <input
            type="number" min="0" aria-label="Discount value" className={`${input} w-24 ${discountExceedsCap ? 'border-error' : ''}`}
            max={discountType === 'percentage' ? Math.min(100, Math.floor(((booking.baseAmount - (booking.amountPaid || 0)) / booking.baseAmount) * 100)) : Math.floor((booking.baseAmount || 0) - (booking.amountPaid || 0))}
            step={discountType === 'percentage' ? 1 : 10} value={discountValue} onWheel={(e) => e.target.blur()}
            onChange={(e) => { setDiscountValue(e.target.value); setDiscountError(null); }}
            placeholder={discountType === 'percentage' ? `Max ${discountLimitLabel}` : 'NPR'}
          />
          <span className="text-[13px] text-text-secondary">{multi ? 'for every ticked treatment' : 'off this treatment'}</span>
        </div>
      </div>

      <div>
        <Label>Treatments</Label>
        <div>
          {rows.map((r) => {
            const on = selectedDiscountIds.has(r.id);
            const plan = resolveRowDiscount(r.id);
            const live = on && plan.value > 0;
            const showOwn = on && (ownOpen.has(r.id) || (rowDiscountOverrides[r.id] ?? '') !== '');
            return (
              <div key={r.id} className="grid grid-cols-[18px_minmax(0,1fr)_auto] gap-2.5 items-start py-2.5 border-t border-border">
                <button type="button" role="checkbox" aria-checked={on} aria-label={`Include ${r.name}`} disabled={!multi} onClick={() => toggle(r.id, !on)}
                  className="mt-0.5 w-[18px] h-[18px] rounded-[5px] border-2 inline-flex items-center justify-center text-white disabled:cursor-default"
                  style={{ borderColor: on ? '#1b1b1b' : '#6a6a6a', background: on ? '#1b1b1b' : 'transparent' }}>
                  {on && <Icon name="Check" size={12} strokeWidth={3} />}
                </button>
                <div className="min-w-0">
                  <div className="text-[13px] font-semibold">{r.name}</div>
                  <div className="text-[12px] text-text-secondary">{[r.when, r.who].filter(Boolean).join(' · ')} · {npr(r.base)}</div>
                  {on && (
                    <div className="mt-1.5 text-[12px]">
                      {showOwn ? (
                        <span className="inline-flex items-center gap-2">
                          <input type="number" min="0" aria-label={`Own rate for ${r.name}`} className={`${input} w-20`} value={rowDiscountOverrides[r.id] ?? ''} onWheel={(e) => e.target.blur()}
                            onChange={(e) => setRowOverride(r.id, e.target.value)} placeholder={discountType === 'percentage' ? '%' : 'NPR'} />
                          <button type="button" className="underline underline-offset-2" onClick={() => { clearRowOverride(r.id); setOwnOpen((s) => { const n = new Set(s); n.delete(r.id); return n; }); }}>Use shared rate</button>
                        </span>
                      ) : (
                        <button type="button" className="underline underline-offset-2" onClick={() => setOwnOpen((s) => new Set(s).add(r.id))}>Own rate</button>
                      )}
                    </div>
                  )}
                </div>
                <div className="text-right tabular-nums">
                  <div className="text-[13px] font-semibold">{npr(live ? Math.max(r.base - plan.amount, 0) : Math.max(r.base - (r.status === 'pending' ? 0 : r.discount), 0))}</div>
                  {live && <div className="text-[12px] text-text-secondary">{Math.round(plan.effPercent * 10) / 10}%{plan.hasOverride ? ' · own rate' : ''}</div>}
                </div>
              </div>
            );
          })}
          {multi && <p className="text-[12px] text-text-secondary pt-2 border-t border-border">Other unpaid treatments for {booking.customerName} today. Untick to leave one out.</p>}
        </div>
      </div>

      <div>
        <Label>{discountExceedsLimit ? 'Remarks' : 'Reason'} <span className="text-error">*</span></Label>
        <textarea rows={2} value={discountReason} onChange={(e) => setDiscountReason(e.target.value)} aria-label="Reason"
          placeholder={discountExceedsLimit ? 'Add remarks for the approver…' : 'Why? Shown on the receipt record and in Reports › Discounts'}
          className="w-full px-3 py-2.5 rounded-[10px] border border-black/15 bg-surface text-[13px] resize-none focus:outline-none focus:border-[#1b1b1b]" />
      </div>

      <Money rows={money} />

      {discountExceedsCap && <Note tone="red" title={`Discount cannot exceed ${DISCOUNT_HARD_CAP}%.`} />}
      {discountExceedsLimit && (
        <Note tone="yellow" title={`${Math.round(discountEffPercent)}% is above your limit of ${discountMaxPercent}%`}>
          <span>A manager or admin must approve it. The discount is not applied until they do.</span>
          <div className="flex items-center gap-2 mt-1">
            <span className="font-medium shrink-0">Send to</span>
            {approvers.length === 0 ? (
              <span className="text-text-secondary">No managers or admins available to approve.</span>
            ) : (
              <div className="flex-1 min-w-0">
                <CustomSelect value={selectedApprover} onChange={(val) => { setSelectedApprover(val); setDiscountError(null); }} size="md" placeholder="Select an approver…"
                  options={approvers.map((a) => ({ value: a.id, label: `${a.fullName} · ${a.role === 'admin' ? 'Admin' : 'Manager'}` }))} />
              </div>
            )}
          </div>
        </Note>
      )}
      {errorNote}
    </div>
  );
}
