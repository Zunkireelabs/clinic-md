import { describe, it, expect } from 'vitest';
import { describeHistoryEvent, historyActor, undoActionFor, undoRowId } from './historyLogic';

describe('History rows', () => {
  it('words each logged action from what it stored', () => {
    expect(describeHistoryEvent({ action: 'booking.check_in' })).toBe('Checked in.');
    expect(describeHistoryEvent({ action: 'booking.check_in_undo' })).toBe('Undid the check in.');
    expect(describeHistoryEvent({ action: 'booking.set_status', data: { from_status: 'Confirmed', status: 'In-Progress' } })).toBe('Status changed from Confirmed to In Progress.');
    expect(describeHistoryEvent({ action: 'booking.set_status', data: { status: 'Cancelled', reason: 'Patient called' } })).toBe('Status changed to Cancelled. Reason: Patient called');
    expect(describeHistoryEvent({ action: 'booking.reschedule', data: { date: '2026-12-01', start_time: '13:00:00' } })).toBe('Moved to Tue 1 Dec, 1:00 pm.');
    expect(describeHistoryEvent({ action: 'booking.flag_not_confirmed' })).toBe('Flagged as not confirmed.');
    expect(describeHistoryEvent({ action: 'booking.something_new' })).toBe('Something new.');
  });
  it('names the actor: person, agent chip, or system', () => {
    expect(historyActor({ actor_name: 'Anita Karki', actor_kind: 'person' })).toEqual({ text: 'Anita Karki', agent: false });
    expect(historyActor({ actor_agent: 'follow_up', actor_kind: 'agent' })).toEqual({ text: 'Follow up', agent: true });
    expect(historyActor({ actor_kind: 'system' })).toEqual({ text: 'System', agent: false });
  });
  it('check in is undone by its own action, everything else by undo with the action id', () => {
    expect(undoActionFor({ id: 'a1', action: 'booking.check_in', bookingId: 'b1' })).toEqual({ name: 'booking.check_in_undo', inputs: { bookingId: 'b1' } });
    expect(undoActionFor({ id: 'a2', action: 'booking.reschedule' })).toEqual({ name: 'undo', inputs: { actionId: 'a2' } });
  });
  it('one Undo: the newest undoable row only, and none for a read-only role', () => {
    const rows = [{ id: 'a', undoable: false }, { id: 'b', undoable: true, action: 'booking.check_in' }, { id: 'c', undoable: true, action: 'booking.check_in' }];
    expect(undoRowId(rows, 'staff')).toBe('b');
    expect(undoRowId(rows, 'admin_viewer')).toBeNull();
    expect(undoRowId([], 'staff')).toBeNull();
  });
  it('a practitioner may only undo a status change', () => {
    expect(undoRowId([{ id: 'a', undoable: true, action: 'booking.reschedule' }], 'practitioner')).toBeNull();
    expect(undoRowId([{ id: 'a', undoable: true, action: 'booking.set_status' }], 'practitioner')).toBe('a');
  });
});
