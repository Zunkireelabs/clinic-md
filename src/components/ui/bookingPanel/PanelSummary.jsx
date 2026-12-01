import React from 'react';
import { Badge } from '@astryxdesign/core/Badge';
import Icon from '../../AppIcon';
import { AlertsBlock } from '../../../pages/branch-manager-dashboard/components/calendar/BookingHoverCard';
import { formatCreatedAt } from './panelFormat';

// Details tab body of the booking panel (CMD-216 commit 3b, board CalFrontDeskPanel): status chips, alerts, then key-value rows.
// Display only: every action (check in, edit, assign, pay) stays where it was.
const STATUS_BADGE = { pending: 'yellow', confirmed: 'green', 'in-progress': 'blue', completed: 'neutral', cancelled: 'red', 'no show': 'neutral' };
const PAY_BADGE = { paid: ['green', 'Paid'], partial: ['yellow', 'Partially paid'] };
const npr = (n) => `NPR ${Number(n || 0).toLocaleString('en-IN')}`;

function Row({ label, children }) {
  return (
    <div className="grid grid-cols-[110px_minmax(0,1fr)] gap-3 py-2 border-t border-border text-[13px]">
      <span className="text-text-secondary">{label}</span>
      <span className="text-text-primary min-w-0 wrap-break-word">{children}</span>
    </div>
  );
}

const linkBtn = 'text-text-primary underline underline-offset-2 hover:no-underline';

export default function PanelSummary({ booking, extras, creator, checkInState, onUndoCheckIn, undoDisabled, canChangePractitioner, onChangePractitioner, onOpenChart, onStartEdit, canEdit }) {
  const dlist = (booking.dentists?.length > 0 ? booking.dentists : [booking.dentist]).filter(Boolean);
  const mins = parseInt(booking.duration, 10) || 0;
  const [payVariant, payLabel] = PAY_BADGE[booking.paymentStatus] || ['yellow', 'Unpaid'];
  const phone = booking.customerPhone ? String(booking.customerPhone).replace(/^(\+?977)?[-\s]?(\d{10})$/, '+977 $2') : '';
  const arrivedAt = checkInState === 'arrived' && booking.arrivedAt
    ? new Date(booking.arrivedAt).toLocaleTimeString('en-US', { timeZone: 'Asia/Kathmandu', hour: 'numeric', minute: '2-digit' }).toLowerCase()
    : null;

  return (
    <div className="space-y-4" data-booking-summary>
      <div className="flex items-center flex-wrap gap-1.5">
        <Badge variant={STATUS_BADGE[booking.status] || 'neutral'} label={booking.status.replace('-', ' ').replace(/^./, (c) => c.toUpperCase())} />
        <Badge variant={payVariant} label={payLabel} />
      </div>

      {arrivedAt && (
        <p className="flex items-center gap-2 text-[13px] text-text-primary" data-arrived>
          <Icon name="CheckCircle" size={14} className="text-success shrink-0" />
          <span>Arrived at {arrivedAt}</span>
          {onUndoCheckIn && !undoDisabled && <button type="button" onClick={onUndoCheckIn} className={linkBtn}>Undo</button>}
        </p>
      )}

      {/* Patient notes only: the visit's own note has its row below. */}
      <AlertsBlock patientNotes={extras?.patientNotes} />

      <div>
        <Row label="Treatment">{booking.treatment}{mins ? ` · ${mins} min` : ''}</Row>
        <Row label="Practitioner">
          {dlist.length > 0 ? dlist.map((t) => t.name).join(', ') : <span className="text-text-secondary">Not assigned</span>}
          {canChangePractitioner && <> · <button type="button" onClick={onChangePractitioner} className={linkBtn}>change</button></>}
        </Row>
        {booking.chairName && <Row label="Chair">{booking.chairName}</Row>}
        <Row label="Patient">
          {onOpenChart ? <button type="button" onClick={onOpenChart} className={linkBtn}>{booking.customerName}</button> : booking.customerName}
          {booking.isNewCustomer && <> · <span className="text-text-secondary">New</span></>}
          {phone && <> · <a href={`tel:${String(booking.customerPhone).replace(/\s/g, '')}`} className="tabular-nums hover:underline">{phone}</a></>}
          {canEdit && <> · <button type="button" onClick={onStartEdit} className={linkBtn} aria-label="Edit booking details">edit</button></>}
          {booking.customerEmail && <span className="block text-text-secondary break-all">{booking.customerEmail}</span>}
        </Row>
        <Row label="Amount">
          <span className="tabular-nums">{npr(booking.finalAmount ?? booking.baseAmount)}</span>
          {booking.discountAmount > 0 && <span className="text-text-secondary tabular-nums"> · −{npr(booking.discountAmount)} discount</span>}
          {extras?.previousDue?.amount > 0 && <span className="tabular-nums" style={{ color: '#7A5408' }}> · Prev. due {npr(extras.previousDue.amount)}</span>}
        </Row>
        {booking.specialRequests && <Row label="Note">{booking.specialRequests}</Row>}
        {booking.referredBy && <Row label="Referred by">{booking.referredBy}</Row>}
        <Row label="Booking">
          {booking.id}
          {creator?.createdByName ? ` · booked by ${creator.createdByName}${creator.createdAt ? `, ${formatCreatedAt(creator.createdAt)}` : ''}` : ''}
        </Row>
      </div>
    </div>
  );
}
