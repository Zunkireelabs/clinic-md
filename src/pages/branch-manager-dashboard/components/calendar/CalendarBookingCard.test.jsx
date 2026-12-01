import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';

vi.mock('lib/supabase', () => ({ supabase: {}, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('@dnd-kit/core', () => ({ useDraggable: () => ({ attributes: {}, listeners: {}, setNodeRef() {}, transform: null, isDragging: false }) }));
vi.mock('./BookingHoverCard', () => ({ HOVER_CARD_ID: 'h', useBookingHover: () => ({ ref: { current: null }, handlers: {}, open: false, hideNow() {} }) }));
const { default: Card, canDragBooking } = await import('./CalendarBookingCard');

const b = (o) => ({ id: 'b1', bookingId: 'b1', dentistId: 'd1', customerName: 'Suman Khadka', status: 'Confirmed', paymentStatus: 'unpaid', date: '2099-01-01', startTime: '12:15:00', endTime: '13:00:00', treatmentName: 'Extraction', ...o });
const html = (booking, h = 90) => renderToStaticMarkup(<Card booking={booking} style={{ top: 0, height: h }} onClick={() => {}} />);

describe('CalendarBookingCard', () => {
  it('tall card: range · treatment and a status line', () => {
    const out = html(b());
    expect(out).toContain('12:15–1:00 pm · Extraction');
    expect(out).toContain('>Confirmed<');
  });
  it('Arrived replaces Confirmed once checked in; Pending reads Not confirmed', () => {
    expect(html(b({ arrivedAt: '2099-01-01T01:00:00Z' }))).toContain('>Arrived<');
    expect(html(b({ status: 'Pending' }))).toContain('>Not confirmed<');
  });
  it('alert chip replaces the notes icon; notes alone keep the icon', () => {
    const withAlert = html(b({ patientNotes: 'x', patientAlerts: [{ text: 'Penicillin', severity: 'danger' }] }));
    expect(withAlert).toContain('Penicillin');
    expect(withAlert).not.toContain('Has notes');
    const notesOnly = html(b({ patientNotes: 'x', patientAlerts: [] }));
    expect(notesOnly).toContain('Has notes');
    expect(notesOnly).not.toContain('Alert:');
  });
  it('New chip from isNewCustomer; done is faded', () => {
    expect(html(b({ isNewCustomer: true }))).toContain('>New<');
    expect(html(b({ status: 'Completed' }))).toContain('opacity:0.55');
  });
  it('short card stays one line (no status line)', () => {
    const out = html(b(), 30);
    expect(out).not.toContain('>Confirmed<');
    expect(out).toContain('Suman Khadka');
  });
  it('no practitioner: the dashed yellow card that says what to do', () => {
    const out = html(b({ dentistId: null }));
    expect(out).toContain('dashed'); expect(out).toContain('Booked online · assign'); expect(out).toContain('12:15–1:00 pm');
    expect(html(b({ dentistId: null, createdByName: 'Anita' }))).toContain('No practitioner · assign');
  });
});

describe('canDragBooking', () => {
  it('admin_viewer can never drag; staff roles can drag a future pending/confirmed booking', () => {
    expect(canDragBooking(b(), 'admin_viewer')).toBe(false);
    expect(canDragBooking(b({ status: 'Pending' }), 'admin_viewer')).toBe(false);
    for (const role of ['staff', 'manager', 'admin', undefined]) expect(canDragBooking(b(), role)).toBe(true);
  });
  it('terminal and paid bookings stay locked for everyone', () => {
    expect(canDragBooking(b({ status: 'Completed' }), 'admin')).toBe(false);
    expect(canDragBooking(b({ paymentStatus: 'paid' }), 'admin')).toBe(false);
  });
});
