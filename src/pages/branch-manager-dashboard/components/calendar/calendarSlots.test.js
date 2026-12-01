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
