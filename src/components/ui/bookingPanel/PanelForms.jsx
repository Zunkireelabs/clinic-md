import React from 'react';
import CustomSelect from '../CustomSelect';
import Icon from '../../AppIcon';
import { to12h, formatDayLabel, formatClockAfter, formatTimeRange } from './panelFormat';

// Full-sheet forms of the booking panel (CMD-216 commit 5): Extend (boards CalPanelExtend) and the booking form behind
// Add a treatment (CalPanelAddTreatment / …Blocked / …Error), Book again (CalBookAgainForm) and Reschedule (the same form, it MOVES the booking).
// Display only: the handlers (handleExtendTreatment, handleNewBookingSubmit) and the block check (useBlockOverlap) are the modal's own.
const npr = (n) => `NPR ${Number(n || 0).toLocaleString('en-IN')}`;
const TONES = { yellow: ['#fff8e1', '#fae19e', '#4b3900'], red: ['#fff1ef', '#ffc4be', '#76000c'] };

function Note({ tone, title, children }) {
  const [bg, bd, ink] = TONES[tone];
  return (
    <div role={tone === 'red' ? 'alert' : 'status'} className="flex gap-2.5 p-3 rounded-[10px] text-[13px]" style={{ background: bg, border: `1px solid ${bd}` }}>
      <Icon name="AlertTriangle" size={16} className="shrink-0 mt-px" style={{ color: ink }} />
      <div className="flex flex-col gap-1 min-w-0"><span className="font-semibold" style={{ color: ink }}>{title}</span>{children}</div>
    </div>
  );
}
const Field = ({ label, hint, children }) => (
  <div className="min-w-0"><p className="text-[13px] font-medium text-text-primary mb-1.5">{label}</p>{children}{hint && <p className="text-[12px] text-text-secondary mt-1">{hint}</p>}</div>
);
const initials = (n) => String(n || '').split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase();

export function ExtendBody({ ctx }) {
  const { booking, extendError, extendOptions, extendChoice, setExtendChoiceId, setShowExtendPanel } = ctx;
  const mins = parseInt(booking.duration, 10) || 0;
  const start = booking.startTime || booking.time;
  return (
    <div className="space-y-4">
      <button type="button" onClick={() => setShowExtendPanel(false)} className="inline-flex items-center gap-1 text-[13px] hover:underline"><Icon name="ChevronLeft" size={16} />Details</button>
      <h3 className="text-[17px] font-semibold">Make this visit longer</h3>
      <p className="text-[13px] text-text-secondary">Now {mins} min, {formatTimeRange(start, mins)}, {npr(booking.baseAmount)}. Pick a longer version of the same treatment; the price changes to that version’s price.</p>
      {extendError && <Note tone="red" title={extendError} />}
      <div role="radiogroup" aria-label="Longer version" className="space-y-2">
        {extendOptions.map((o) => {
          const on = extendChoice?.id === o.id;
          return (
            <button key={o.id} type="button" role="radio" aria-checked={on} onClick={() => setExtendChoiceId(o.id)}
              className="w-full flex items-center gap-3 px-3.5 py-3 rounded-xl text-left" style={{ border: on ? '2px solid #1b1b1b' : '1px solid var(--color-border)' }}>
              <span className="relative shrink-0 w-[18px] h-[18px] rounded-full box-border" style={{ border: `2px solid ${on ? '#1b1b1b' : '#6a6a6a'}` }}>
                {on && <span className="absolute inset-[3px] rounded-full" style={{ background: '#1b1b1b' }} />}
              </span>
              <span className="flex-1 min-w-0">
                <span className="block text-[13px] font-semibold">{o.duration_minutes} min · ends {formatClockAfter(start, o.duration_minutes)}</span>
                <span className="block text-[12px] text-text-secondary">{o.name.replace(/\s*-\s*\d+\s*min$/i, '')} ({o.duration_minutes} min)</span>
              </span>
              <span className="text-right tabular-nums">
                <span className="block text-[13px] font-semibold">{npr(o.price_npr)}</span>
                <span className="block text-[12px] text-text-secondary">{Number(o.price_npr) - Number(booking.baseAmount || 0) >= 0 ? '+' : '−'} {npr(Math.abs(Number(o.price_npr) - Number(booking.baseAmount || 0)))}</span>
              </span>
            </button>
          );
        })}
      </div>
      <Note tone="yellow" title="Check the calendar after"><span>Extending does not move the next booking, lunch or blocked time. A longer visit can overlap them.</span></Note>
      <p className="text-[12px] text-text-secondary">Only longer versions set up in Settings › Prices are offered. When there are none, Extend is not in the menu.</p>
    </div>
  );
}

// `mode`: 'add-treatment' | 'rebook' (Book again) | 'reschedule'
export function BookingFormBody({ ctx }) {
  const { booking, chairs, dentists, format12h, inputClasses, newBookingBlockMsg, newBookingError, newBookingForm, newBookingMode: mode, setNewBookingForm, timeOptions, treatments } = ctx;
  const add = mode === 'add-treatment';
  const hint = add ? 'A separate booking, paid on its own. It shows on the calendar as soon as you add it.'
    : mode === 'reschedule' ? 'This moves the booking to the new time. Payments and notes stay with it.'
      : 'A new booking. This one stays as it is. Payment is collected at the new visit.';
  const same = mode === 'rebook' ? ' (same as before)' : '';
  return (
    <div className="space-y-4">
      <Field label="Patient">
        <div className="flex items-center gap-2.5 p-3 rounded-[10px] border border-border">
          <span className="shrink-0 w-8 h-8 rounded-full bg-gray-200 flex items-center justify-center text-[12px] font-semibold">{initials(booking.customerName)}</span>
          <span className="flex-1 min-w-0"><span className="block text-[13px] font-semibold">{booking.customerName}</span>
            <span className="block text-[12px] text-text-secondary">{[booking.customerPhone, 'same patient'].filter(Boolean).join(' · ')}</span></span>
        </div>
      </Field>

      <Field label="Treatment">
        {add ? (
          <CustomSelect value={newBookingForm.treatmentId} onChange={(val) => setNewBookingForm((f) => ({ ...f, treatmentId: val }))} searchable size="md" placeholder="Select treatment…"
            options={(treatments || []).map((s) => ({ value: s.id, label: `${s.name} · ${s.duration_minutes} min · ${npr(s.price_npr)}` }))} />
        ) : (
          <div className="h-10 px-3 flex items-center rounded-lg border border-border bg-background text-[13px]">{booking.treatment}{booking.duration ? ` · ${booking.duration}` : ''}</div>
        )}
      </Field>

      <div className="grid grid-cols-2 gap-3">
        <Field label="Date">
          <input type="date" value={newBookingForm.date} min={new Date().toISOString().slice(0, 10)} aria-label="Date" className={inputClasses}
            onChange={(e) => setNewBookingForm((f) => ({ ...f, date: e.target.value }))} />
        </Field>
        <Field label="Time">
          <CustomSelect value={newBookingForm.startTime} onChange={(val) => setNewBookingForm((f) => ({ ...f, startTime: val }))} searchable size="md" placeholder="Select time…"
            options={timeOptions.map((t) => ({ value: t, label: format12h(t) }))} />
        </Field>
      </div>

      <div className="grid grid-cols-2 gap-3">
        <Field label="Practitioner">
          <CustomSelect value={newBookingForm.dentistId} onChange={(val) => setNewBookingForm((f) => ({ ...f, dentistId: val }))} size="md" placeholder="Any available"
            options={[{ value: '', label: `Any available${same}` }, ...(dentists || []).map((t) => ({ value: t.id, label: t.name }))]} />
        </Field>
        <Field label="Chair">
          <CustomSelect value={newBookingForm.chairId} onChange={(val) => setNewBookingForm((f) => ({ ...f, chairId: val }))} size="md" placeholder="Any available"
            options={[{ value: '', label: `Any available${same}` }, ...(chairs || []).map((r) => ({ value: r.id, label: r.name }))]} />
        </Field>
      </div>

      {newBookingBlockMsg && <Note tone="yellow" title="That time is blocked"><span>{newBookingBlockMsg}</span></Note>}
      {newBookingError && <Note tone="red" title={add ? 'Couldn’t add the treatment' : mode === 'reschedule' ? 'Couldn’t move the booking' : 'Couldn’t book again'}><span>{/[.!?]$/.test(newBookingError) ? newBookingError : `${newBookingError}.`} Nothing was saved.</span></Note>}
      <p className="text-[12px] text-text-secondary">{hint}</p>
    </div>
  );
}

// Sheet title and subline for the booking form (the panel header while a form is open).
export function bookingFormHeader(booking, mode) {
  const from = `from the booking on ${formatDayLabel(booking.date)}, ${to12h((booking.startTime || booking.time || '').slice(0, 5))}`;
  return {
    title: mode === 'add-treatment' ? 'Add a treatment' : mode === 'reschedule' ? 'Reschedule' : 'Book again',
    sub: mode === 'reschedule' ? `${booking.customerName} · now ${formatDayLabel(booking.date)}, ${to12h((booking.startTime || booking.time || '').slice(0, 5))}` : `${booking.customerName} · ${from}`,
  };
}

// Footer button label: "Add treatment" / "Book Thu 3 Dec, 10:00 am" / "Move to Thu 3 Dec, 10:00 am"
export function bookingFormSubmitLabel(mode, form, format12h) {
  if (mode === 'add-treatment') return 'Add treatment';
  const when = form.date && form.startTime ? `${formatDayLabel(form.date)}, ${format12h ? format12h(form.startTime).replace(/(\d)(am|pm)/, '$1 $2') : form.startTime}` : '';
  if (mode === 'reschedule') return when ? `Move to ${when}` : 'Move booking';
  return when ? `Book ${when}` : 'Book again';
}
