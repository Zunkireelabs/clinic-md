// What the booking panel lets this login do (CMD-224, absorbs CMD-84). UI only: the server and RLS rules are unchanged.
// admin/manager/staff: everything. admin_viewer: read-only. practitioner: read-only on others' bookings; on their OWN they get
// the status flow and check in, but never money (discount, payment) and never reschedule/edit/extend/add/assign.
// Unknown roles get the read-only panel (fail closed).
const FULL = ['admin', 'manager', 'staff'];

export function isOwnBooking(booking, myDentistId) {
  return !!myDentistId && (booking?.dentists || []).some((d) => d.id === myDentistId);
}

export function panelPermissions(role, booking, myDentistId) {
  const full = FULL.includes(role);
  const ownStatus = role === 'practitioner' && isOwnBooking(booking, myDentistId);
  return {
    canEdit: full,                  // reschedule, book again, extend, add treatment, edit details, change practitioner
    canStatus: full || ownStatus,   // confirm/start/complete, cancel, no-show, history undo
    canCheckIn: full || ownStatus,  // check in and undo check in
    canDiscount: full,
    canCollect: full,
    canSeeMoney: role !== 'practitioner', // Payment and Discount tabs (CMD-84)
  };
}
