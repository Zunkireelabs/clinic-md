import React, { useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { Banner } from '@astryxdesign/core/Banner';
import { SegmentedControl, SegmentedControlItem } from '@astryxdesign/core/SegmentedControl';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { runAction } from '../../../services/actions';
import { hhmm, longDay, scheduleError } from '../teamCopy';

const field = { height: 32, borderRadius: 10, border: '1px solid var(--color-border)', background: 'var(--color-background)', padding: '0 8px', font: 'inherit', fontSize: 13 };
const KINDS = [['hours', 'Different hours'], ['off', 'Day off'], ['extra', 'Extra day'], ['other_branch', 'Other branch']];

/** "Change one day" (TeamSchedOneOff board): the weekly pattern stays as it is. Reason is for managers and the owner only. Booked patients outside the new hours are NOT moved here (follow-up). */
export default function DayDrawer({ person, day, cell, branchName, onClose, onSaved }) {
  const [kind, setKind] = useState(cell?.kind === 'off' || (!cell?.start && cell?.kind !== 'other_branch') ? (cell?.start ? 'hours' : 'extra') : (cell?.kind || 'hours'));
  const [start, setStart] = useState(hhmm(cell?.start) || '09:00');
  const [end, setEnd] = useState(hhmm(cell?.end) || '17:00');
  const [reason, setReason] = useState(cell?.reason || '');
  const [busy, setBusy] = useState(false); const [err, setErr] = useState(null);
  const ids = { userId: person.userId, dentistId: person.dentistId, branchId: person.branchId, date: day };
  const finish = async (name, inputs, done) => { setBusy(true); setErr(null); const r = await runAction(name, inputs); setBusy(false); if (r.ok) onSaved(done); else setErr(scheduleError(r.error)); };
  const timesBad = kind !== 'off' && (!start || !end || end <= start);
  return (
    <Drawer isOpen onOpenChange={(o) => { if (!o) onClose(); }} label={`Change ${longDay(day)}, ${person.name}`} width={420}>
      <DrawerHeader title="Change one day" subtitle={`${branchName}. The weekly pattern stays as it is.`} onOpenChange={(o) => { if (!o) onClose(); }} />
      <VStack gap={4} style={{ padding: 16 }}>
        <VStack gap={1}><Text type="caption" color="secondary">Who</Text><Text weight="medium">{person.name}</Text></VStack>
        <VStack gap={1}><Text type="caption" color="secondary">Day</Text><Text weight="medium">{longDay(day)}</Text></VStack>
        <VStack gap={1}>
          <Text type="caption" color="secondary">Change</Text>
          <SegmentedControl label="Change" value={kind} onChange={setKind}>{KINDS.map(([value, label]) => <SegmentedControlItem key={value} value={value} label={label} />)}</SegmentedControl>
        </VStack>
        {kind !== 'off' ? (
          <HStack gap={2} align="center"><input type="time" aria-label="Start" value={start} onChange={(e) => setStart(e.target.value)} style={field} /><Text color="secondary">to</Text>
            <input type="time" aria-label="End" value={end} onChange={(e) => setEnd(e.target.value)} style={field} /></HStack>) : null}
        <label><Text type="caption" color="secondary">Reason</Text><br />
          <input type="text" value={reason} onChange={(e) => setReason(e.target.value)} style={{ ...field, width: '100%', boxSizing: 'border-box' }} /></label>
        <Text type="caption" color="secondary">Only managers and the owner see this.</Text>
        {err ? <Banner status="error" description={err} /> : null}
        <HStack gap={2} wrap="wrap">
          <Button variant="secondary" label="Cancel" onClick={onClose} />
          <Button variant="primary" label="Save" isLoading={busy} isDisabled={timesBad}
            onClick={() => finish('team.set_day', { ...ids, kind, start: kind === 'off' ? null : start, end: kind === 'off' ? null : end, reason }, `${person.name}'s ${longDay(day)} is changed`)} />
          {cell?.source === 'override' ? <Button variant="secondary" label="Back to weekly pattern" isDisabled={busy} onClick={() => finish('team.clear_day', ids, `${person.name}'s ${longDay(day)} is back to the weekly pattern`)} /> : null}
        </HStack>
      </VStack>
    </Drawer>
  );
}
