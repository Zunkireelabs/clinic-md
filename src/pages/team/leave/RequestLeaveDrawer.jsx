import React, { useEffect, useMemo, useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Selector } from '@astryxdesign/core/Selector';
import { DateInput } from '@astryxdesign/core/DateInput';
import { TextArea } from '@astryxdesign/core/TextArea';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { useAuth } from '../../../contexts/AuthContext';
import { runAction } from '../../../services/actions';
import { leaveBalances, leaveBookedCount } from './leaveApi';
import { PART_LABEL, errText, leaveDays, liveLine } from './leaveCopy';

// Request leave (board TeamLeaveRequest) and, with `forSomeone`, Add leave for someone (same form + a Person select, approved at once).
// The live line is the board's, without the "{manager} moves them" clause (nothing moves bookings).
const KINDS = [{ value: 'annual', label: 'Annual' }, { value: 'sick', label: 'Sick' }, { value: 'unpaid', label: 'Unpaid' }, { value: 'other', label: 'Other' }];
const PARTS = Object.entries(PART_LABEL).map(([value, label]) => ({ value, label }));
const todayISO = (back = 0) => { const d = new Date(Date.now() - back * 86400000); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const personKey = (r) => (r.user_id ? `u:${r.user_id}` : `d:${r.dentist_id}`);

export default function RequestLeaveDrawer({ isOpen, onClose, onDone, forSomeone = false }) {
  const { profile } = useAuth();
  const toast = useToast();
  const [kind, setKind] = useState('annual');
  const [part, setPart] = useState('full');
  const [from, setFrom] = useState(undefined);
  const [to, setTo] = useState(undefined);
  const [note, setNote] = useState('');
  const [person, setPerson] = useState(null);
  const [people, setPeople] = useState([]);
  const [booked, setBooked] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);

  // balances: the caller's own row (request) or everyone in scope (add)
  useEffect(() => {
    if (!isOpen) return undefined;
    setKind('annual'); setPart('full'); setFrom(undefined); setTo(undefined); setNote(''); setPerson(null); setError(null); setBooked(0);
    let live = true;
    leaveBalances({}).then((r) => { if (live) setPeople(r.data || []); });
    return () => { live = false; };
  }, [isOpen]);

  const me = useMemo(() => people.find((r) => r.user_id === profile?.id || (profile?.dentist_id && r.dentist_id === profile.dentist_id)), [people, profile]);
  const who = forSomeone ? people.find((r) => personKey(r) === person) : me;
  const options = useMemo(() => people.map((r) => ({ value: personKey(r), label: r.name, description: r.role })), [people]);

  const isHalf = part !== 'full';
  const last = isHalf ? from : to;
  const days = leaveDays(from, last, part);
  const targetDentist = forSomeone ? who?.dentist_id || null : null;
  useEffect(() => {
    if (!from || !last || last < from || (forSomeone && !targetDentist)) { setBooked(0); return undefined; }
    let live = true;
    leaveBookedCount({ from, to: last, dentistId: targetDentist }).then((n) => { if (live) setBooked(n); });
    return () => { live = false; };
  }, [from, last, targetDentist, forSomeone]);

  const left = who ? (kind === 'annual' ? who.annual_left : kind === 'sick' ? who.sick_left : null) : null;
  const allowance = who ? (kind === 'annual' ? who.annual_total : kind === 'sick' ? who.sick_total : null) : null;
  const ready = Boolean(from && last && last >= from && (!forSomeone || who));

  const submit = async () => {
    setBusy(true); setError(null);
    const base = { kind, from, to: last, part, note: note.trim() || null };
    const r = forSomeone
      ? await runAction('leave.add', { ...base, userId: who.user_id || null, dentistId: who.dentist_id || null })
      : await runAction('leave.request', base);
    setBusy(false);
    if (!r.ok) { setError(errText(r.error, 'Could not save. Nothing was changed.')); return; }
    toast({ body: forSomeone ? `Leave added for ${who.name}` : 'Request sent' });
    onDone?.(r); onClose?.();
  };

  const title = forSomeone ? 'Add leave for someone' : 'Request leave';
  return (
    <Drawer isOpen={isOpen} onOpenChange={(o) => { if (!o) onClose?.(); }} label={title} width={420}>
      <DrawerHeader title={title} onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={4} style={{ padding: '8px 0' }}>
        {forSomeone ? <Selector label="Person" options={options} value={person} onChange={setPerson} hasSearch placeholder="Choose a person" /> : null}
        <Selector label="Kind" options={KINDS} value={kind} onChange={(v) => v && setKind(v)} />
        <Selector label="Part of a day" options={PARTS} value={part} onChange={(v) => v && setPart(v)} />
        <HStack gap={3} wrap="wrap">
          <DateInput label={isHalf ? 'Day' : 'From'} value={from} onChange={setFrom} min={forSomeone ? todayISO(31) : todayISO()} />
          {isHalf ? null : <DateInput label="To" value={to} onChange={setTo} min={from || (forSomeone ? todayISO(31) : todayISO())} />}
        </HStack>
        <TextArea label={forSomeone ? 'Note' : 'Note for your manager'} value={note} onChange={setNote} rows={3} maxLength={500} isOptional />
        <Text type="caption" color="secondary">{liveLine({ days, kind, left, allowance, booked: forSomeone ? 0 : booked })}</Text>
        {error ? <Text role="alert" weight="bold">{error}</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button label={forSomeone ? 'Add leave' : 'Send request'} variant="primary" onClick={submit} isDisabled={!ready} isLoading={busy} />
        </HStack>
      </VStack>
    </Drawer>
  );
}
