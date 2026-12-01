import React, { useCallback, useEffect, useState } from 'react';
import { fetchBookingHistory, undoBookingEvent } from '../../../services/api';
import { describeHistoryEvent, historyActor, historyWhen, undoRowId } from './historyLogic';

// History tab (board CalFrontDeskHistory): who did what and when, newest first, with Undo where the database says it can still be undone.
// `ctx` is the modal's scope.
const HistoryTab = ({ ctx }) => {
  const { booking, canStatus, onRefreshBooking, setHistoryMissing, userRole } = ctx;
  const bookingId = booking?.bookingId;
  const [rows, setRows] = useState(null);   // null = loading
  const [error, setError] = useState(null);
  const [busyId, setBusyId] = useState(null);
  const [noUndo, setNoUndo] = useState(false); // the database refused an undo as stale / expired / not possible: stop offering it

  const load = useCallback(async () => {
    const res = await fetchBookingHistory(bookingId);
    if (res.missing) { setHistoryMissing?.(true); return; }
    if (res.error) { setError('Couldn’t load the history.'); setRows([]); return; }
    setError(null); setRows(res.data);
  }, [bookingId, setHistoryMissing]);

  useEffect(() => { setRows(null); setError(null); setNoUndo(false); if (bookingId) load(); }, [bookingId, load]);

  const undo = async (row) => {
    setBusyId(row.id); setError(null);
    const { error: err } = await undoBookingEvent({ row, bookingId });
    setBusyId(null);
    if (err && /^(UNDO_STALE|UNDO_EXPIRED|UNDO_NOT_POSSIBLE|UNDO_ALREADY|FORBIDDEN|DAY_LOCKED)$/.test(err.code)) { setNoUndo(true); await load(); return; }
    if (err) { setError(err.message || 'Couldn’t undo that.'); return; }
    await Promise.all([load(), onRefreshBooking?.(bookingId)]);
  };

  const undoId = noUndo || !canStatus ? null : undoRowId(rows, userRole);
  if (rows === null) return <p className="text-[13px] text-text-secondary">Loading…</p>;
  return (
    <div>
      {error && <p role="alert" className="mb-3 text-[13px] text-error">{error}</p>}
      {rows.length === 0 && !error && <p className="text-[13px] text-text-secondary">Nothing has been done to this booking yet.</p>}
      {rows.map((row) => {
        const who = historyActor(row);
        return (
          <div key={row.id} className="flex gap-3 py-2.5 border-t border-border first:border-t-0">
            <span className="shrink-0 w-24 text-[13px] text-text-secondary">{historyWhen(row)}</span>
            <span className="flex-1 min-w-0 flex flex-col gap-1">
              <span className={who.agent ? 'self-start px-2 rounded-full bg-[var(--agent-muted,#efe9ff)] text-[12px]' : 'text-[13px] font-medium'}>{who.text}</span>
              <span className={`text-[14px] ${row.undone ? 'line-through text-text-secondary' : ''}`}>{describeHistoryEvent(row)}{row.undone && <span className="no-underline ml-2 text-[12px]">Undone</span>}</span>
            </span>
            {row.id === undoId && (
              <button type="button" disabled={busyId === row.id} onClick={() => undo(row)} className="self-start text-[13px] font-medium underline disabled:opacity-50">Undo</button>
            )}
          </div>
        );
      })}
      <p className="mt-3 text-[12px] text-text-secondary">Everything here is also in the audit log.</p>
    </div>
  );
};

export default HistoryTab;
