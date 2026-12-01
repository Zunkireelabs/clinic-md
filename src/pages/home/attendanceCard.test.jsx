import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { ToastViewport } from '@astryxdesign/core/Toast';

vi.mock('lib/supabase', () => ({ supabase: { rpc: vi.fn() }, supabaseCustomer: {}, supabasePlatform: {} }));
vi.mock('lib/analytics', () => ({ capture: vi.fn(), identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
const { default: AttendanceCard } = await import('./components/AttendanceCard');

// The card of the HomeManagerNormal board: "<name> has not checked in", the due time, Call (only with a phone number) and Mark as leave; no pronoun, no chair sentence, no Undo.
const html = (t) => renderToStaticMarkup(<ToastViewport><AttendanceCard t={t} onChanged={() => {}} /></ToastViewport>);
const base = { person_kind: 'user', user_id: 'u1', name: 'Sanjay Rai', shift_start: '08:30:00', state: 'not_checked_in' };

describe('AttendanceCard', () => {
  it('says who has not checked in, when they were due, and offers Call and Mark as leave', () => {
    const out = html({ ...base, phone: '+977 9800000003' });
    expect(out).toContain('Sanjay Rai has not checked in');
    expect(out).toContain('Sanjay was due at 8:30 and has no leave recorded.');
    expect(out).toContain('Call Sanjay'); expect(out).toContain('tel:+977 9800000003'); expect(out).toContain('Mark as leave');
    expect(out).toContain('Attendance'); expect(out).toContain('Team');
  });
  it('hides Call when the person has no phone number, and never offers Undo or the chair sentence', () => {
    const out = html({ ...base, phone: null });
    expect(out).not.toContain('Call Sanjay'); expect(out).toContain('Mark as leave');
    expect(out).not.toContain('Undo'); expect(out).not.toContain('chair');
  });
  it('uses "Dr. Surname" for a doctor and no he or she', () => {
    const out = html({ ...base, person_kind: 'dentist', dentist_id: 'd1', name: 'Dr. Nabin Pandey', phone: '+977 9800000001' });
    expect(out).toContain('Dr. Nabin Pandey has not checked in'); expect(out).toContain('Dr. Pandey was due at 8:30'); expect(out).not.toMatch(/\b(He|She|he|she)\b/);
  });
});
