// CMD-101: the balance "owes" ported to SQL (migration 040) must equal the browser's. Same fixture file as supabase/tests/tenant-isolation.sql.
import { describe, it, expect } from 'vitest';
import fixture from '../../supabase/tests/fixtures/patient-balance.json';
import { summarizeMoney } from './bookingMoney';

const TODAY = '2026-12-01';
const addDays = (iso, n) => { const d = new Date(`${iso}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };

describe('patient balance fixture (shared with test:rls)', () => {
  it.each(fixture.patients.map((p) => [p.key, p]))('%s: summarizeMoney().due equals expected_due', (_k, p) => {
    const bookings = p.bookings.map((b, i) => ({
      id: `${p.key}-${i}`, status: b.status, date: addDays(TODAY, b.day_offset), final_amount: b.final_amount,
      payments: (b.payments || []).map((amount) => ({ amount })), payment_refunds: (b.payment_refunds || []).map((amount) => ({ amount })),
    }));
    expect(summarizeMoney(bookings, { today: TODAY }).due).toBe(p.expected_due);
  });
});
