import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Dialog, DialogHeader } from '@astryxdesign/core/Dialog';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { runAction } from '../../../services/actions';
import { actionError } from './peopleCopy';
import { getPersonBookings } from '../../../services/teamApi';
import { dateRange } from '../leave/leaveCopy';
import { to12h } from '../../../services/bookingTransformers';

// Deactivate (board TeamDeactivate), cut down by the lead: OWNER only; it takes effect now (no last working day); no "tell the patients"; and it is BLOCKED while the person has
// bookings from today on: the list links to each booking and the button stays off until none is left. Nothing moves bookings from here.
const when = (b) => `${dateRange(b.booking_date, b.booking_date)}, ${to12h(String(b.start_time).slice(0, 5))}`;

export default function DeactivateDialog({ person, orgSlug, isOpen, onClose, onDone }) {
  const toast = useToast();
  const [bk, setBk] = useState({ loading: true, data: [], error: null });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  const ids = person ? { dentistId: person.dentist_id, userId: person.dentist_id ? null : person.user_id } : null;
  useEffect(() => {
    if (!isOpen || !person) return undefined;
    let live = true; setBk({ loading: true, data: [], error: null }); setError(null);
    if (!person.dentist_id) { setBk({ loading: false, data: [], error: null }); return undefined; } // a login with no profile has no bookings
    getPersonBookings(ids).then((r) => { if (live) setBk({ loading: false, data: r.data || [], error: r.error }); });
    return () => { live = false; };
  }, [isOpen, person]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!person) return null;
  const blocked = bk.data.length > 0;
  const go = async () => {
    setBusy(true); setError(null);
    const r = await runAction('team.deactivate', ids);
    setBusy(false);
    if (!r.ok) { setError(actionError(r.error, 'Could not deactivate. Nothing was changed.')); return; }
    toast({ body: `${person.name} deactivated` });
    onDone?.(r); onClose?.();
  };
  return (
    <Dialog isOpen={isOpen} onOpenChange={(o) => { if (!o) onClose?.(); }} width={560}>
      <DialogHeader title={`Deactivate ${person.name}`} onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={3} style={{ padding: '8px 0' }}>
        <Text>{person.has_login ? 'They can’t sign in after this. ' : ''}Their records, notes and pay history stay. You can turn them back on later.</Text>
        {bk.error ? <Text color="critical" role="alert">Their bookings could not load, so they can’t be deactivated right now.</Text>
          : bk.loading ? <Text color="secondary">Checking bookings…</Text>
          : blocked ? (
            <VStack gap={2}>
              <Text weight="bold">{bk.data.length} future {bk.data.length === 1 ? 'booking needs' : 'bookings need'} another practitioner first</Text>
              {bk.data.map((b) => (
                <VStack key={b.booking_id} gap={0}>
                  <Link to={`/${orgSlug}/bookings/${b.booking_id}`} style={{ color: 'inherit' }}>{when(b)}</Link>
                  <Text type="caption" color="secondary">{b.patient}{b.treatment ? ` · ${b.treatment}` : ''}</Text>
                </VStack>
              ))}
              <Text type="caption" color="secondary">Move or cancel these from the calendar, then come back. Deactivate stays off until none is left.</Text>
            </VStack>
          ) : <Text color="secondary">No bookings from today on.</Text>}
        {error ? <Text color="critical" role="alert">{error}</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button variant="primary" label="Deactivate" onClick={go} isLoading={busy} isDisabled={bk.loading || Boolean(bk.error) || blocked} />
        </HStack>
      </VStack>
    </Dialog>
  );
}
