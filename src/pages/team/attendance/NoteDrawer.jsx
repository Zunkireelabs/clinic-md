import React, { useEffect, useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { TextArea } from '@astryxdesign/core/TextArea';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { runAction } from '../../../services/actions';
import { attErr } from './attendanceCopy';
import { longDay } from '../teamCopy';

/** Add / edit the note on one person's day (migration 038). `row` = a team_day row, or null to stay closed. onSaved gets the action result (for Undo). */
export default function NoteDrawer({ row, date, onClose, onSaved }) {
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  useEffect(() => { setNote(row?.note || ''); setError(null); }, [row]);
  const save = async () => {
    setBusy(true); setError(null);
    const r = await runAction('attendance.add_note', { userId: row.user_id || null, dentistId: row.dentist_id || null, date, note: note.trim(), branchId: row.branch_id });
    setBusy(false);
    if (r.ok) onSaved?.(r); else setError(attErr(r.error));
  };
  const title = row?.note ? 'Edit note' : 'Add note';
  return (
    <Drawer isOpen={Boolean(row)} onOpenChange={(o) => { if (!o) onClose?.(); }} label={title} width={420}>
      <DrawerHeader title={title} onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={4} style={{ padding: '8px 0' }}>
        <Text color="secondary">{row ? `${row.name} · ${longDay(date)}` : ''}</Text>
        <TextArea label="Note" value={note} onChange={setNote} rows={4} maxLength={500} />
        {error ? <Text role="alert" weight="bold">{error}</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button variant="primary" label="Save note" onClick={save} isDisabled={!note.trim()} isLoading={busy} />
        </HStack>
      </VStack>
    </Drawer>
  );
}
