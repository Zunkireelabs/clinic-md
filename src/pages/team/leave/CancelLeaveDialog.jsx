import React, { useState } from 'react';
import { AlertDialog } from '@astryxdesign/core/AlertDialog';
import { useToast } from '@astryxdesign/core/Toast';
import { runAction } from '../../../services/actions';
import { dateRange, errText, kindLabel } from './leaveCopy';

/** "Cancel leave" confirm (no board: the lead's placement; the existing confirm-dialog pattern). `row` = a leave_list row, or null to keep it closed. */
export default function CancelLeaveDialog({ row, onClose, onDone, own = false }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  if (!row) return null;
  const go = async () => {
    setBusy(true);
    const r = await runAction('leave.cancel', { leaveId: row.leave_id });
    setBusy(false);
    if (r.ok) { toast({ body: own ? 'Request taken back' : 'Leave cancelled' }); onDone?.(); onClose?.(); } else toast({ body: errText(r.error, 'Could not cancel. Nothing was changed.'), type: 'error' });
  };
  const what = `${own ? '' : `${row.name} · `}${kindLabel(row.kind)} · ${dateRange(row.from_date, row.to_date)}`;
  return (
    <AlertDialog isOpen onOpenChange={(o) => { if (!o) onClose?.(); }} title={own ? 'Take back this request?' : 'Cancel this leave?'}
      description={row.status === 'approved' ? `${what} is approved. Cancelling frees those days; it cannot be undone from here.` : `${what}. This cannot be undone from here.`}
      actionLabel={own ? 'Take back' : 'Cancel leave'} cancelLabel="Keep it" actionVariant="primary" onAction={go} isActionLoading={busy} />
  );
}
