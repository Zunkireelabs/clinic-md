import { describe, it, expect } from 'vitest';
import { slotFromPointer } from './calendarSlots';

const base = { columnTop: 100, hourHeight: 72, topPad: 12, openHour: 9, closeHour: 21, snapMin: 10 };

describe('slotFromPointer', () => {
  it('snaps down to the slot grid like a click', () => {
    // 100 + 12 + 72 = 184 is the 10:00 line; 184 + 30 is 25 min in, so 10:20
    expect(slotFromPointer({ ...base, clientY: 184 + 30 })).toEqual({ hour: 10, minute: 20 });
    expect(slotFromPointer({ ...base, clientY: 112 })).toEqual({ hour: 9, minute: 0 });
  });
  it('null above the first hour and at or below the closing hour', () => {
    expect(slotFromPointer({ ...base, clientY: 105 })).toBeNull();
    expect(slotFromPointer({ ...base, clientY: 112 + 12 * 72 })).toBeNull();
  });
});

describe('slotFromPointer at the board scale (88 px per hour = 1.4667 px per minute)', () => {
  const b88 = { ...base, hourHeight: 88 };
  const line10 = 100 + 12 + 88; // the 10:00 line
  it('the pointer minute is floored to the snap grid (rule: floor, not round)', () => {
    expect(slotFromPointer({ ...b88, clientY: line10 })).toEqual({ hour: 10, minute: 0 });
    expect(slotFromPointer({ ...b88, clientY: line10 + 44 })).toEqual({ hour: 10, minute: 30 });      // 30 min
    expect(slotFromPointer({ ...b88, clientY: line10 + 22 })).toEqual({ hour: 10, minute: 10 });      // 15 min raw, snap 10 -> 10:10
    expect(slotFromPointer({ ...b88, clientY: line10 + 14.67 })).toEqual({ hour: 10, minute: 10 });   // 10 min raw
    expect(slotFromPointer({ ...b88, clientY: line10 + 13 })).toEqual({ hour: 10, minute: 0 });       // 8.9 min raw, still below the snap step
  });
  it('with a 5-minute snap, +22 px (15 min raw) is 10:15', () => {
    expect(slotFromPointer({ ...b88, snapMin: 5, clientY: line10 + 22 })).toEqual({ hour: 10, minute: 15 });
  });
  it('null at or below the closing hour', () => {
    expect(slotFromPointer({ ...b88, clientY: 112 + 12 * 88 })).toBeNull();
  });
});
