import { isAfterCheckout } from '../../../../services/dentistBranchWindow';

// Whether a (day, hour, minute) slot for a dentist falls at/after their recorded
// check-out for that specific day. `checkedOutByDentistAndDate` is the
// "<dentistId>_<date>" -> raw check_out_time map from getCalendarBookings.
export function isCheckedOutBlockedSlot(checkedOutByDentistAndDate, dentistId, day, hour, minute) {
  const checkOutTime = checkedOutByDentistAndDate?.[`${dentistId}_${day}`];
  if (!checkOutTime) return false;
  const slotTime = `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`;
  return isAfterCheckout(checkOutTime, day, slotTime);
}

// Default interval (minutes) used to pre-check an empty-slot click before a treatment is chosen.
export const DEFAULT_SLOT_MINUTES = 30;

// The slot a pointer is over inside a calendar column, snapped like a click (see CalendarGrid.handleColumnClick): used to draw the pick-a-time ghost.
// `columnTop` = the column element's top on screen; null when above the first hour or below the last.
export function slotFromPointer({ clientY, columnTop, hourHeight, topPad, openHour, closeHour, snapMin }) {
  const minutesFromTop = ((clientY - columnTop - topPad) / hourHeight) * 60;
  if (!(minutesFromTop >= 0)) return null;
  const hour = Math.floor(minutesFromTop / 60) + openHour;
  const minute = Math.floor((minutesFromTop % 60) / snapMin) * snapMin;
  if (hour < openHour || hour >= closeHour) return null;
  return { hour, minute };
}
