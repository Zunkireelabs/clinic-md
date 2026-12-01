import React, { useEffect, useMemo, useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Selector } from '@astryxdesign/core/Selector';
import { TextArea } from '@astryxdesign/core/TextArea';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { runAction } from '../../../services/actions';
import { leaveBalances } from '../leave/leaveApi';
import { PART_LABEL } from '../leave/leaveCopy';
import { attErr } from './attendanceCopy';
import { longDay } from '../teamCopy';

// Mark someone (board TeamAttToday): check a person in, or mark them on leave, for the day on screen. Both go through the action layer (audit row, undo).
const WHAT = [{ value: 'present', label: 'Checked in' }, { value: 'leave', label: 'On leave' }];
const KINDS = [{ value: 'annual', label: 'Annual' }, { value: 'sick', label: 'Sick' }, { value: 'unpaid', label: 'Unpaid' }, { value: 'other', label: 'Other' }];
const PARTS = Object.entries(PART_LABEL).map(([value, label]) => ({ value, label }));
const key = (r) => (r.user_id ? `u:${r.user_id}` : `d:${r.dentist_id}`);
const inputStyle = { height: 36, borderRadius: 10, border: '1px solid var(--color-border)', background: 'var(--color-background)', padding: '0 10px', font: 'inherit' };

/** `isOpen`, the `date` on screen and `today`. onSaved gets the action result (for Undo). */
export default function MarkSomeoneDrawer({ isOpen, date, today, onClose, onSaved }) {
  const [people, setPeople] = useState([]);
  const [person, setPerson] = useState(null);
  const [what, setWhat] = useState('present');
  const [time, setTime] = useState('');
  const [kind, setKind] = useState('other');
  const [part, setPart] = useState('full');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  useEffect(() => {
    if (!isOpen) return undefined;
    setPerson(null); setWhat('present'); setTime(''); setKind('other'); setPart('full'); setNote(''); setError(null);
    let live = true;
    leaveBalances({}).then((r) => { if (live) setPeople(r.data || []); });
    return () => { live = false; };
  }, [isOpen]);
  const who = people.find((r) => key(r) === person);
  const options = useMemo(() => people.map((r) => ({ value: key(r), label: r.name, description: r.role })), [people]);
  const needsTime = what === 'present' && date !== today;
  const ready = Boolean(who) && (!needsTime || time);
  const submit = async () => {
    setBusy(true); setError(null);
    const target = { userId: who.user_id || null, dentistId: who.dentist_id || null, date };
    const r = what === 'present'
      ? await runAction('attendance.mark_present', { ...target, time: time || null })
      : await runAction('attendance.mark_leave', { ...target, kind, part, note: note.trim() || null });
    setBusy(false);
    if (r.ok) onSaved?.(r, who, what); else setError(attErr(r.error));
  };
  return (
    <Drawer isOpen={isOpen} onOpenChange={(o) => { if (!o) onClose?.(); }} label="Mark someone" width={420}>
      <DrawerHeader title="Mark someone" onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={4} style={{ padding: '8px 0' }}>
        <Text color="secondary">{longDay(date)}</Text>
        <Selector label="Person" options={options} value={person} onChange={setPerson} hasSearch placeholder="Choose a person" />
        <Selector label="What happened" options={WHAT} value={what} onChange={(v) => v && setWhat(v)} />
        {what === 'present' ? (
          <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 14 }}>
            <span style={{ fontWeight: 500 }}>Arrived at {needsTime ? '' : '(blank = now)'}</span>
            <input type="time" value={time} onChange={(e) => setTime(e.target.value)} style={inputStyle} />
          </label>
        ) : (
          <>
            <Selector label="Kind" options={KINDS} value={kind} onChange={(v) => v && setKind(v)} />
            <Selector label="Part of a day" options={PARTS} value={part} onChange={(v) => v && setPart(v)} />
            <TextArea label="Note" value={note} onChange={setNote} rows={3} maxLength={500} isOptional />
          </>
        )}
        {error ? <Text role="alert" weight="bold">{error}</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button variant="primary" label={what === 'present' ? 'Mark checked in' : 'Mark on leave'} onClick={submit} isDisabled={!ready} isLoading={busy} />
        </HStack>
      </VStack>
    </Drawer>
  );
}
