import { describe, it, expect, vi } from 'vitest';
import { isPastSlot } from './panelLogic';
import { placeRebook, whenLabel, placeBarText, isSameSlot, ALREADY_THERE, TIME_PASSED } from './rebookPlacement';

const TODAY = '2031-03-01';
const booking = { bookingId: 'b1', customerName: 'Suman Khadka', customerPhone: '+9779841000006', treatmentId: 't1', treatment: 'Extraction', duration: '45 min' };
const src = (mode) => ({ mode, booking, customerName: booking.customerName, customerPhone: booking.customerPhone, treatmentId: 't1', treatmentName: 'Extraction', duration: '45 min' });
const slot = (o = {}) => ({ day: TODAY, colId: 'd1', colType: 'dentist', hour: 16, minute: 0, ...o });
const mkApi = () => ({ createBooking: vi.fn().mockResolvedValue({ data: { id: 'new1' }, error: null }), rescheduleBooking: vi.fn().mockResolvedValue({ data: { success: true }, error: null }) });

describe('placeRebook: Reschedule moves, Book again creates', () => {
  it('reschedule calls rescheduleBooking on the SAME booking and never createBooking', async () => {
    const api = mkApi();
    const r = await placeRebook({ source: src('reschedule'), slot: slot(), branchId: 'br', api, today: TODAY });
    expect(api.rescheduleBooking).toHaveBeenCalledWith({ bookingId: 'b1', newDate: TODAY, newStartTime: '16:00', newDentistId: 'd1' });
    expect(api.createBooking).not.toHaveBeenCalled();
    expect(r).toMatchObject({ ok: true, message: 'Moved to today 4:00 pm.', bookingId: 'b1' });
  });
  it('reschedule onto a chair column sets the chair, not the practitioner', async () => {
    const api = mkApi();
    await placeRebook({ source: src('reschedule'), slot: slot({ colType: 'chair', colId: 'c2' }), branchId: 'br', api, today: TODAY });
    expect(api.rescheduleBooking).toHaveBeenCalledWith({ bookingId: 'b1', newDate: TODAY, newStartTime: '16:00', newChairId: 'c2' });
  });
  it('book again calls createBooking (a new booking) and never rescheduleBooking', async () => {
    const api = mkApi();
    const r = await placeRebook({ source: src('again'), slot: slot({ minute: 30, day: '2031-03-08' }), branchId: 'br', api, today: TODAY });
    expect(api.createBooking).toHaveBeenCalledWith({ branchId: 'br', treatmentId: 't1', date: '2031-03-08', startTime: '16:30', customerName: 'Suman Khadka', customerPhone: '+9779841000006', dentistId: 'd1', chairId: null });
    expect(api.rescheduleBooking).not.toHaveBeenCalled();
    expect(r).toMatchObject({ ok: true, bookingId: 'new1' });
    expect(r.message).toMatch(/^Booked again: Sat 8 Mar 4:30 pm/);
  });
  it('a refusal comes back as ok:false with the server message (the mode stays on in the caller)', async () => {
    const api = mkApi();
    api.rescheduleBooking.mockResolvedValue({ data: null, error: { code: 'DENTIST_UNAVAILABLE', message: 'Dr. Anil Sharma is not working then.' } });
    expect(await placeRebook({ source: src('reschedule'), slot: slot(), branchId: 'br', api, today: TODAY })).toMatchObject({ ok: false, message: 'Dr. Anil Sharma is not working then.' });
    api.createBooking.mockResolvedValue({ data: null, error: { message: 'Slot taken.' } });
    expect(await placeRebook({ source: src('again'), slot: slot(), branchId: 'br', api, today: TODAY })).toMatchObject({ ok: false, message: 'Slot taken.' });
  });
});

describe('same time', () => {
  const at = { ...booking, date: TODAY, startTime: '16:00:00', chairId: 'c1', dentists: [{ id: 'd1' }] };
  it('moving to the time it is already at does not call the move', async () => {
    const api = mkApi();
    const r = await placeRebook({ source: { ...src('reschedule'), booking: at }, slot: slot(), branchId: 'br', api, today: TODAY });
    expect(r).toEqual({ ok: false, message: ALREADY_THERE });
    expect(api.rescheduleBooking).not.toHaveBeenCalled();
  });
  it('same time but another practitioner or chair is a real move', () => {
    expect(isSameSlot(at, { date: TODAY, startTime: '16:00', dentistId: 'd2' })).toBe(false);
    expect(isSameSlot(at, { date: TODAY, startTime: '16:00', chairId: 'c2' })).toBe(false);
    expect(isSameSlot(at, { date: TODAY, startTime: '16:10' })).toBe(false);
    expect(isSameSlot(at, { date: TODAY, startTime: '16:00' })).toBe(true);
  });
});

describe('past times', () => {
  const now = new Date(2031, 2, 1, 15, 0); // 1 Mar 2031, 3:00 pm
  it('isPastSlot: earlier today and earlier days are past, later today and later days are not', () => {
    expect(isPastSlot('2031-03-01', '14:59', now)).toBe(true);
    expect(isPastSlot('2031-03-01', '15:00', now)).toBe(false);
    expect(isPastSlot('2031-02-28', '23:00', now)).toBe(true);
    expect(isPastSlot('2031-03-02', '08:00', now)).toBe(false);
  });
  it('pick mode refuses a past time for both modes and calls nothing', async () => {
    for (const mode of ['reschedule', 'again']) {
      const api = mkApi();
      const r = await placeRebook({ source: src(mode), slot: slot({ hour: 9 }), branchId: 'br', api, today: TODAY, now });
      expect(r).toEqual({ ok: false, message: TIME_PASSED });
      expect(api.rescheduleBooking).not.toHaveBeenCalled();
      expect(api.createBooking).not.toHaveBeenCalled();
    }
  });
});

describe('labels', () => {
  it('today / tomorrow / weekday date', () => {
    expect(whenLabel(TODAY, '10:00', TODAY)).toBe('today 10:00 am');
    expect(whenLabel('2031-03-02', '10:00', TODAY)).toBe('tomorrow 10:00 am');
    expect(whenLabel('2031-03-06', '13:15', TODAY)).toBe('Thu 6 Mar 1:15 pm');
  });
  it('bar text names the mode', () => {
    expect(placeBarText(src('again')).lead).toBe('Book again');
    expect(placeBarText(src('reschedule')).lead).toBe('Reschedule');
    expect(placeBarText(src('again')).text).toBe('Suman Khadka, extraction (45 min). Click a free time on the calendar. Esc opens the form instead.');
  });
});
