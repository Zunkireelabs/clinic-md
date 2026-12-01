// DEMO DATA for calendar board items that have no real source yet (CMD-222): running late, agent marks, chair · hours, lunch,
// not-working shading, agent line on the hover card, "agent asked twice", Agents paused, Week/Month tabs.
// OFF unless VITE_CALENDAR_DEMO_DATA=true is set at build/dev time; the prod deploy workflow never sets it. Nothing here touches the
// database: it only decorates the data the calendar already loaded. When the real data exists, delete this file and its call sites.
export const isDemoOn = (env = import.meta.env) => env?.VITE_CALENDAR_DEMO_DATA === 'true';

// "9:00–1:00" style span from "HH:MM" strings
const span = (a, b) => { const h = (t) => { const n = parseInt(t, 10); return n % 12 === 0 ? 12 : n % 12; }; return `${h(a)}:${a.slice(3, 5)}–${h(b)}:${b.slice(3, 5)}`; };

// Returns the same object when the flag is off (identity, so nothing re-renders or changes).
export function withDemo(calendarData, enabled = isDemoOn(), { agentsPaused = false } = {}) {
  if (!enabled || !calendarData) return calendarData;
  const open = (calendarData.branchHours?.openTime || '10:00:00').slice(0, 5);
  const close = (calendarData.branchHours?.closeTime || '18:00:00').slice(0, 5);
  const chairs = calendarData.chairs || [];
  const dentists = (calendarData.dentists || []).map((d, i) => {
    const chair = chairs[i]?.name || `Chair ${i + 1}`;
    const demo = [
      { notWorking: { after: '13:00' }, hours: [open, '13:00'] },
      { notWorking: { before: open }, lunch: { from: '13:00', to: '13:30' }, lateMinutes: 20, hours: [open, close] },
      { lunch: { from: '13:00', to: '13:30' }, hours: [open, close] },
    ][i % 3];
    return { ...d, chairHours: `${chair} · ${span(...demo.hours)}`, notWorking: demo.notWorking, lunch: demo.lunch, lateMinutes: demo.lateMinutes };
  });
  // every other confirmed / done booking was "confirmed by the Follow-up agent"
  let n = 0;
  const bookings = (calendarData.bookings || []).map((b) => (['Confirmed', 'In-Progress', 'Completed'].includes(b.status) && n++ % 2 === 0 ? { ...b, demoAgent: true } : b));
  const late = dentists.find((d) => d.lateMinutes);
  return {
    ...calendarData, dentists, bookings,
    demo: { agentsPaused, askedTwice: true, late: late ? { name: late.name, minutes: late.lateMinutes, next: 2 } : null },
  };
}

// ?agents=paused on the URL shows the Agents paused variant (demo only)
export const demoAgentsPaused = (search = typeof window !== 'undefined' ? window.location.search : '') => new URLSearchParams(search).get('agents') === 'paused';
