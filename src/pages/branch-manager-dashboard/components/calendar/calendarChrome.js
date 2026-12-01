// Pure helpers for the calendar chrome (CMD-222): attention counts, card status line, running over, alert chip.

const hhmm = (t) => (t ? t.slice(0, 5) : '');
const mins = (t) => { const [h, m] = hhmm(t).split(':').map(Number); return h * 60 + m; };
const isUnassignedRow = (b) => !b.dentist_id && !(b.booking_dentists || []).length;

// Raw calendarData.bookings rows for `today` -> what the Needs attention strip shows. Cancelled/No Show are never loaded.
export function attentionCounts(bookings, today) {
  const day = (bookings || []).filter((b) => b.date === today).sort((a, b) => (a.start_time || '').localeCompare(b.start_time || ''));
  const pick = (rows) => ({ count: rows.length, first: rows[0] ? { id: rows[0].id, name: rows[0].customer_name, time: hhmm(rows[0].start_time) } : null });
  return {
    unassigned: pick(day.filter((b) => isUnassignedRow(b) && b.status !== 'Completed')),
    pending: pick(day.filter((b) => b.status === 'Pending')),
  };
}

// Whole minutes an In-Progress booking has run past its end, else 0. `now` is a Date already in Kathmandu wall time.
export function minutesOver(booking, now) {
  if (booking.status !== 'In-Progress' || !booking.date || !booking.endTime) return 0;
  const [y, mo, d] = booking.date.split('-').map(Number);
  const sameDay = now.getFullYear() === y && now.getMonth() + 1 === mo && now.getDate() === d;
  if (!sameDay) return 0;
  return Math.max(0, now.getHours() * 60 + now.getMinutes() - mins(booking.endTime));
}

// The text line on a card: { label, tone: 'green'|'yellow'|'gray'|'plain' }. Arrived = Confirmed + arrivedAt (migration 041).
export function statusLine(booking, now) {
  const over = minutesOver(booking, now);
  switch (booking.status) {
    case 'Pending': return { label: 'Not confirmed', tone: 'yellow' };
    case 'Confirmed': return booking.arrivedAt ? { label: 'Arrived', tone: 'green' } : { label: 'Confirmed', tone: 'green' };
    case 'In-Progress': return { label: over > 0 ? `In chair · ${over} min over` : 'In chair', tone: 'plain' };
    case 'Completed': return { label: 'Done', tone: 'gray' };
    default: return { label: booking.status || '', tone: 'gray' };
  }
}

// patient_alerts rows ({ text, severity }) -> the chip on a card. Danger first, then caution, then note; red for danger/caution.
const RANK = { danger: 0, caution: 1, note: 2 };
export function alertChip(alerts, max = 18) {
  if (!alerts?.length) return null;
  const top = [...alerts].sort((a, b) => (RANK[a.severity] ?? 3) - (RANK[b.severity] ?? 3))[0];
  const text = String(top.text).trim();
  return { label: text.length > max ? `${text.slice(0, max - 1)}…` : text, full: text, tone: top.severity === 'note' ? 'neutral' : 'red', more: alerts.length - 1 };
}

// Which screen the calendar shows. 'empty' still renders the grid (drag-to-create must keep working) with a slim note above it.
export function calendarViewState({ error, calendarData }) {
  if (error && !calendarData) return 'error';
  if (!calendarData) return 'loading';
  return (calendarData.bookings || []).length === 0 ? 'empty' : 'ready';
}

// "13:00:00" -> "1:00 pm"
export function time12(t) {
  if (!t) return '';
  const [h, m] = t.split(':').map(Number);
  return `${h % 12 === 0 ? 12 : h % 12}:${String(m).padStart(2, '0')} ${h >= 12 ? 'pm' : 'am'}`;
}
