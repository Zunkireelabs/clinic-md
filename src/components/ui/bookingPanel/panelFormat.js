// Display helpers moved verbatim out of BookingActionModal.jsx (CMD-216 split).

// Convert "HH:MM" or "HH:MM:SS" to 12h format
export function to12h(timeStr) {
  if (!timeStr) return '';
  const [h, m] = timeStr.split(':').map(Number);
  const period = h >= 12 ? 'pm' : 'am';
  const h12 = h === 0 ? 12 : h > 12 ? h - 12 : h;
  return `${h12}:${String(m).padStart(2, '0')} ${period}`;
}

// Format an ISO timestamp as "5 Jun 2026, 2:14 pm"
export function formatCreatedAt(iso) {
  if (!iso) return '';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  return d.toLocaleString('en-GB', {
    day: 'numeric', month: 'short', year: 'numeric',
    hour: 'numeric', minute: '2-digit', hour12: true,
  });
}

// Status badge styles
// Booking details panel width: 560 on wide screens, shrinking (never below 420) so the calendar isn't starved.
export const BOOKING_PANEL_WIDTH = 'min(560px, max(420px, 100vw - 720px))';

export const STATUS_STYLES = {
  pending: 'bg-warning/10 text-warning',
  confirmed: 'bg-success/10 text-success',
  'in-progress': 'bg-primary/10 text-primary',
  completed: 'bg-gray-100 text-gray-500',
  cancelled: 'bg-error/10 text-error',
  'no show': 'bg-gray-100 text-gray-500',
};


// "1 Dec, 12:02 pm" in Kathmandu time ('' when unparseable).
export function formatWhen(iso) {
  const d = iso ? new Date(iso) : null;
  if (!d || Number.isNaN(d.getTime())) return '';
  const day = d.toLocaleDateString('en-GB', { timeZone: 'Asia/Kathmandu', day: 'numeric', month: 'short' });
  const time = d.toLocaleTimeString('en-US', { timeZone: 'Asia/Kathmandu', hour: 'numeric', minute: '2-digit' }).toLowerCase().replace(/(\d)(am|pm)/, '$1 $2');
  return `${day}, ${time}`;
}

// "12:15–1:00pm" / "11:30am–12:15pm" / "12:15pm" from a start "HH:MM[:SS]" and a duration in minutes (0 or unknown = start only).
export function formatTimeRange(startTime, minutes) {
  if (!startTime) return '';
  const [sh, sm] = String(startTime).slice(0, 5).split(':').map(Number);
  if (!Number.isFinite(sh)) return '';
  const startM = sh * 60 + (sm || 0);
  const fmt = (m) => `${(Math.floor(m / 60) % 12) || 12}:${String(m % 60).padStart(2, '0')}`;
  const ap = (m) => (Math.floor(m / 60) % 24 >= 12 ? 'pm' : 'am');
  if (!minutes) return `${fmt(startM)}${ap(startM)}`;
  const endM = startM + minutes;
  return ap(startM) === ap(endM) ? `${fmt(startM)}–${fmt(endM)}${ap(endM)}` : `${fmt(startM)}${ap(startM)}–${fmt(endM)}${ap(endM)}`;
}

// "Tue 24 Nov" from "2026-11-24" ('' when unparseable).
export function formatDayLabel(dateStr) {
  const d = dateStr ? new Date(`${dateStr}T00:00:00`) : null;
  return d && !Number.isNaN(d.getTime()) ? d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' }).replace(',', '') : (dateStr || '');
}

// The panel header's second line: "Tue 24 Nov · 12:15–1:00pm · Dr. Ritu Joshi · Chair 2" (parts that are missing are left out).
export function getPanelSubline(booking) {
  const mins = parseInt(booking?.duration, 10) || 0;
  const dentists = (booking?.dentists?.length > 0 ? booking.dentists : [booking?.dentist]).filter(Boolean).map((t) => t.name).join(', ');
  return [formatDayLabel(booking?.date), formatTimeRange(booking?.time || booking?.startTime, mins), dentists, booking?.chairName].filter(Boolean).join(' · ');
}

// "1:15 pm": a start "HH:MM[:SS]" plus minutes, in 12-hour time ('' when there is no start).
export function formatClockAfter(startTime, addMinutes = 0) {
  if (!startTime) return '';
  const [h, m] = String(startTime).slice(0, 5).split(':').map(Number);
  if (!Number.isFinite(h)) return '';
  const t = (h * 60 + (m || 0) + addMinutes) % (24 * 60);
  return to12h(`${String(Math.floor(t / 60)).padStart(2, '0')}:${String(t % 60).padStart(2, '0')}`);
}
