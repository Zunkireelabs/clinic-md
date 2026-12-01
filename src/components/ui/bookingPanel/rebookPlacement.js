import { to12h, formatDayLabel } from './panelFormat';
import { nepalToday, isPastSlot } from './panelLogic';

// Pick-a-time placement for the panel's two calendar modes (CMD-216 commit 5):
//   'reschedule' MOVES the same booking (act_booking_reschedule, via api.rescheduleBooking): footer "Reschedule".
//   'again'      CREATES a new booking for the same patient and treatment (api.createBooking): ⋯ "Book again".
// `api` is injected ({ createBooking, rescheduleBooking }) so the two paths can be unit-tested without a database.

export const REBOOK_MODES = ['again', 'reschedule'];

// "today 4:00 pm", "tomorrow 10:00 am", "Thu 3 Dec 10:00 am"
export function whenLabel(date, hhmm, today = nepalToday()) {
  const t = to12h(hhmm);
  const next = new Date(`${today}T00:00:00`); next.setDate(next.getDate() + 1);
  const tomorrow = `${next.getFullYear()}-${String(next.getMonth() + 1).padStart(2, '0')}-${String(next.getDate()).padStart(2, '0')}`;
  const day = date === today ? 'today' : date === tomorrow ? 'tomorrow' : formatDayLabel(date);
  return `${day} ${t}`;
}

// The dark bar's text (board CalBookAgainPlace).
export function placeBarText(source) {
  const what = [source.customerName, source.treatmentName && source.treatmentName.toLowerCase()].filter(Boolean).join(', ');
  const mins = parseInt(source.duration, 10);
  const lead = source.mode === 'reschedule' ? 'Reschedule' : 'Book again';
  return { lead, text: `${what}${mins ? ` (${mins} min)` : ''}. Click a free time on the calendar. Esc opens the form instead.` };
}

// True when a move would change nothing: same day and time, and no different practitioner or chair asked for.
export function isSameSlot(booking, { date, startTime, dentistId, chairId }) {
  const cur = (booking.startTime || booking.time || '').slice(0, 5);
  return booking.date === date && cur === startTime.slice(0, 5)
    && (!dentistId || (booking.dentists || []).some((d) => d.id === dentistId))
    && (!chairId || booking.chairId === chairId);
}

export const ALREADY_THERE = 'It’s already at that time.';
export const TIME_PASSED = 'That time has passed.';

// Place `source` at `slot` ({ day, colId, colType, hour, minute }). Never throws: `{ ok, message, bookingId?, error? }`.
export async function placeRebook({ source, slot, branchId, api, today, now }) {
  const startTime = `${String(slot.hour).padStart(2, '0')}:${String(slot.minute).padStart(2, '0')}`;
  const when = whenLabel(slot.day, startTime, today);
  const dentistId = slot.colType === 'dentist' ? slot.colId : null;
  const chairId = slot.colType === 'chair' ? slot.colId : null;

  if (source.mode === 'reschedule' && isSameSlot(source.booking, { date: slot.day, startTime, dentistId, chairId })) return { ok: false, message: ALREADY_THERE };
  if (isPastSlot(slot.day, startTime, now)) return { ok: false, message: TIME_PASSED };

  if (source.mode === 'reschedule') {
    // Dropping on a practitioner or chair column also moves the booking to it (same as drag and drop); other columns leave them alone.
    const result = await api.rescheduleBooking({
      bookingId: source.booking.bookingId, newDate: slot.day, newStartTime: startTime,
      ...(dentistId ? { newDentistId: dentistId } : {}), ...(chairId ? { newChairId: chairId } : {}),
    });
    if (result.error) return { ok: false, message: result.error.message || 'Could not move the booking.', error: result.error };
    return { ok: true, message: `Moved to ${when}.`, bookingId: source.booking.bookingId };
  }

  const result = await api.createBooking({
    branchId, treatmentId: source.treatmentId, date: slot.day, startTime,
    customerName: source.customerName, customerPhone: source.customerPhone, dentistId, chairId,
  });
  if (result.error) return { ok: false, message: result.error.message || 'Could not book again.', error: result.error };
  return { ok: true, message: `Booked again: ${when}. Payment is collected at that visit.`, bookingId: result.data?.id };
}
