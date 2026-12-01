import React from 'react';
import { describe, it, expect } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter, Routes, Route } from 'react-router-dom';
import { BookingHoverContent } from './BookingHoverCard';

const b = (o) => ({ bookingId: 'b1', customerName: 'Suman Khadka', status: 'Confirmed', paymentStatus: 'unpaid', startTime: '12:15:00', endTime: '13:00:00', treatmentName: 'Extraction', dentistName: 'Dr. Ritu Joshi', chairName: 'Chair 2', finalAmount: 3500, bookingNumber: 'BK-1', customerId: 'c1', ...o });
const html = (booking, path = '/acme') => renderToStaticMarkup(
  <MemoryRouter initialEntries={[path]}><Routes><Route path="/:orgSlug" element={<BookingHoverContent booking={booking} draggable />} /><Route path="*" element={<BookingHoverContent booking={booking} draggable />} /></Routes></MemoryRouter>,
);

describe('BookingHoverContent', () => {
  it('board content: status, range · treatment, dentist · chair, price + paid state, number, hint', () => {
    const out = html(b());
    for (const t of ['Suman Khadka', 'Confirmed', '12:15–1:00 pm · Extraction', 'Dr. Ritu Joshi · Chair 2', 'NPR 3,500', 'not paid', 'BK-1', 'Drag to move · Click for details']) expect(out).toContain(t);
  });
  it('alert chips show only when the patient has alerts', () => {
    expect(html(b())).not.toContain('Alerts on the patient');
    const out = html(b({ patientAlerts: [{ text: 'Allergy: penicillin', severity: 'danger' }, { text: 'Left handed', severity: 'note' }] }));
    expect(out).toContain('Allergy: penicillin'); expect(out).toContain('Left handed');
  });
  it('Open chart follows the panel rule: needs the patient and the org slug', () => {
    expect(html(b())).toContain('Open chart');
    expect(html(b({ customerId: null }))).not.toContain('Open chart');
    expect(html(b(), '/')).not.toContain('Open chart');
    // Board's plain link style, not the purple primary.
    expect(html(b())).not.toMatch(/(?<![-\w])text-primary(?![-\w])[^"]*">Open chart/);
  });
});
