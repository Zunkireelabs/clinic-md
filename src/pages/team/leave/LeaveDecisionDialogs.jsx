import React, { useEffect, useState } from 'react';
import { Dialog, DialogHeader } from '@astryxdesign/core/Dialog';
import { TextArea } from '@astryxdesign/core/TextArea';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { runAction } from '../../../services/actions';
import { leaveBookings } from './leaveApi';
import { dateRange, daysText, errText, kindLabel, leftAfter } from './leaveCopy';
import { to12h } from '../../../services/bookingTransformers';

const when = (b) => `${dateRange(b.booking_date, b.booking_date)}, ${to12h(String(b.start_time).slice(0, 5))}`;

/** Board TeamLeaveApprove, cut down by the lead: the read-only list of booked patients and a plain Approve (no move plan, no agent message, no calendar-block promise). */
export function ApproveDialog({ row, onClose, onDone }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [bk, setBk] = useState({ loading: true, data: [], error: null });
  useEffect(() => {
    if (!row) return undefined;
    let live = true;
    setBk({ loading: true, data: [], error: null });
    if (!row.dentist_id) { setBk({ loading: false, data: [], error: null }); return undefined; }
    leaveBookings(row.leave_id).then((r) => { if (live) setBk({ loading: false, data: r.data || [], error: r.error }); });
    return () => { live = false; };
  }, [row]);
  if (!row) return null;
  const go = async () => {
    setBusy(true);
    const r = await runAction('leave.approve', { leaveId: row.leave_id });
    setBusy(false);
    if (r.ok) { toast({ body: `Leave approved for ${row.name}` }); onDone?.(); onClose?.(); } else toast({ body: errText(r.error, 'Could not approve. Nothing was changed.'), type: 'error' });
  };
  const after = leftAfter(row.left_after, row.allowance);
  return (
    <Dialog isOpen onOpenChange={(o) => { if (!o) onClose?.(); }} width={520}>
      <DialogHeader title={`Approve leave for ${row.name}`} onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={3} style={{ padding: '8px 0' }}>
        <Text>{kindLabel(row.kind)}, {dateRange(row.from_date, row.to_date)} ({daysText(Number(row.days))}).{after && row.left_after >= 0 ? ` ${row.name} will have ${row.left_after} of ${row.allowance} days left.` : ''}{row.note ? ` Note: “${row.note}”` : ''}</Text>
        {row.dentist_id ? (
          bk.error ? <Text color="secondary">The booked patients could not load. You can still approve.</Text>
          : bk.loading ? <Text color="secondary">Checking bookings…</Text>
          : bk.data.length === 0 ? <Text color="secondary">No patients are booked on those days.</Text>
          : (
            <VStack gap={2}>
              <Text weight="bold">{bk.data.length} {bk.data.length === 1 ? 'patient is' : 'patients are'} booked with {row.name}</Text>
              {bk.data.map((b) => (
                <VStack key={b.booking_id} gap={0}><Text>{when(b)}</Text><Text type="caption" color="secondary">{b.patient}{b.treatment ? ` · ${b.treatment}` : ''}</Text></VStack>
              ))}
              <Text type="caption" color="secondary">These bookings stay as they are. Move them from the calendar.</Text>
            </VStack>
          )
        ) : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button label="Approve" variant="primary" onClick={go} isLoading={busy} />
        </HStack>
      </VStack>
    </Dialog>
  );
}

/** Board TeamLeaveDecline: a reason is required; the person sees it on their phone. */
export function DeclineDialog({ row, onClose, onDone }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [reason, setReason] = useState('');
  useEffect(() => { setReason(''); }, [row]);
  if (!row) return null;
  const go = async () => {
    setBusy(true);
    const r = await runAction('leave.decline', { leaveId: row.leave_id, reason: reason.trim() });
    setBusy(false);
    if (r.ok) { toast({ body: `Request declined` }); onDone?.(); onClose?.(); } else toast({ body: errText(r.error, 'Could not decline. Nothing was changed.'), type: 'error' });
  };
  return (
    <Dialog isOpen onOpenChange={(o) => { if (!o) onClose?.(); }} width={480}>
      <DialogHeader title={`Decline ${row.name}'s request`} onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={3} style={{ padding: '8px 0' }}>
        <TextArea label={`Tell ${row.name.split(' ')[0]} why`} value={reason} onChange={setReason} rows={4} maxLength={500} hasAutoFocus />
        <Text type="caption" color="secondary">{row.name.split(' ')[0]} sees this on their phone.</Text>
        {row.kind === 'sick' ? <Text type="caption" color="secondary">Sick leave is usually approved. If they are unwell, think about closing new bookings instead.</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button label="Decline" variant="destructive" onClick={go} isLoading={busy} isDisabled={!reason.trim()} />
        </HStack>
      </VStack>
    </Dialog>
  );
}
