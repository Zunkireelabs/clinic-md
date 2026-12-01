import { describe, it, expect } from 'vitest';
import { panelPermissions, isOwnBooking } from './panelPermissions';

const mine = { dentists: [{ id: 'd1' }] };
const other = { dentists: [{ id: 'd2' }] };
const ALL = { canEdit: true, canStatus: true, canCheckIn: true, canDiscount: true, canCollect: true, canSeeMoney: true };
const NONE = { canEdit: false, canStatus: false, canCheckIn: false, canDiscount: false, canCollect: false, canSeeMoney: true };

describe('panelPermissions', () => {
  it.each(['admin', 'manager', 'staff'])('%s: everything, own or not', (role) => {
    expect(panelPermissions(role, mine, 'd1')).toEqual(ALL);
    expect(panelPermissions(role, other, 'd1')).toEqual(ALL);
    expect(panelPermissions(role, other, null)).toEqual(ALL);
  });
  it('admin_viewer: read-only everywhere', () => {
    expect(panelPermissions('admin_viewer', mine, 'd1')).toEqual(NONE);
    expect(panelPermissions('admin_viewer', other, 'd1')).toEqual(NONE);
  });
  it('practitioner own booking: status + check in only', () => {
    expect(panelPermissions('practitioner', mine, 'd1')).toEqual({ ...NONE, canSeeMoney: false, canStatus: true, canCheckIn: true });
  });
  it("practitioner on someone else's booking: read-only", () => {
    expect(panelPermissions('practitioner', other, 'd1')).toEqual({ ...NONE, canSeeMoney: false });
  });
  it('practitioner with no linked dentist: read-only', () => {
    expect(panelPermissions('practitioner', mine, null)).toEqual({ ...NONE, canSeeMoney: false });
  });
  it('unknown role fails closed', () => {
    expect(panelPermissions('patient', mine, 'd1')).toEqual(NONE);
    expect(panelPermissions(undefined, mine, 'd1')).toEqual(NONE);
  });
  it('isOwnBooking handles missing dentists', () => {
    expect(isOwnBooking({}, 'd1')).toBe(false);
  });
});
