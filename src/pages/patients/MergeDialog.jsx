import React, { useEffect, useMemo, useState } from 'react';
import { Dialog, DialogHeader } from '@astryxdesign/core/Dialog';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { fetchPatientMergePreview } from '../../services/api';
import { runAction } from '../../services/actions';
import { mergeRows, movesText, picksOf, refusalText } from './patientsCopy';

// Merge (board "Merge"): pick a value where the two records differ; everything else moves to the record that is kept. The database re-checks everything
// (manager / owner, same organisation, the pair is inside the manager's clinics, a field whitelist) and writes an audit row with the field names, not the values.
// `keep` and `drop` are pairSide() objects. `onSwap` flips which record is kept (the preview is then read again).
export default function MergeDialog({ pair, keep, drop, today, onClose, onSwap, onDone }) {
  const toast = useToast();
  const [s, setS] = useState({ loading: true, error: null, preview: null });
  const [choice, setChoice] = useState({});
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  const isOpen = Boolean(pair);
  useEffect(() => {
    if (!isOpen) return undefined;
    let live = true; setS({ loading: true, error: null, preview: null }); setChoice({}); setError(null);
    fetchPatientMergePreview(keep.id, drop.id).then(({ data, error: e }) => { if (live) setS({ loading: false, error: e, preview: data }); });
    return () => { live = false; };
  }, [isOpen, keep?.id, drop?.id]); // eslint-disable-line react-hooks/exhaustive-deps
  const rows = useMemo(() => mergeRows(s.preview), [s.preview]);
  if (!isOpen) return null;
  const go = async () => {
    setBusy(true); setError(null);
    const r = await runAction('duplicates.merge', { keepId: keep.id, dropId: drop.id, picks: picksOf(rows, choice) });
    setBusy(false);
    if (!r.ok) { setError(refusalText(r.error, 'Could not merge. Nothing was changed.')); return; }
    toast({ body: `${drop.name} merged into ${keep.name}` });
    onDone?.(); onClose?.();
  };
  const radio = (field, which, value, on) => (
    <label style={{ flex: '1 1 0', minWidth: 0, display: 'flex', alignItems: 'center', gap: 8, padding: '8px 10px', borderRadius: 8, border: on ? '2px solid currentColor' : '1px solid var(--color-border)', cursor: 'pointer' }}>
      <input type="radio" name={`pick-${field}`} checked={on} onChange={() => setChoice((c) => ({ ...c, [field]: which }))} />
      <span style={{ overflowWrap: 'anywhere' }}>{value}</span>
    </label>
  );
  return (
    <Dialog isOpen onOpenChange={(o) => { if (!o) onClose?.(); }} width={680}>
      <DialogHeader title={`Merge ${drop.name} into ${keep.name}`} onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={3} style={{ padding: '8px 0' }}>
        <Text color="secondary">Pick the value to keep where the records differ. Everything else moves to the record you keep.</Text>
        <HStack gap={2}><span style={{ flex: '0 0 110px' }} /><span style={{ flex: '1 1 0', fontWeight: 600 }}>{keep.pno} (keep)</span><span style={{ flex: '1 1 0', fontWeight: 600 }}>{drop.pno}</span></HStack>
        {s.loading ? <Text color="secondary">Loading…</Text> : s.error ? <Text color="critical" role="alert">{refusalText(s.error, 'The comparison could not load.')}</Text> : (
          <>
            {rows.length ? rows.map((r) => (
              <HStack key={r.field} gap={2} align="center">
                <span style={{ flex: '0 0 110px', opacity: 0.7 }}>{r.label}</span>
                {radio(r.field, 'keep', r.keep, (choice[r.field] || r.pick) === 'keep')}
                {radio(r.field, 'drop', r.drop, (choice[r.field] || r.pick) === 'drop')}
              </HStack>
            )) : <Text color="secondary">The two records have the same details.</Text>}
            <VStack gap={1} style={{ padding: '12px 14px', borderRadius: 10, background: 'var(--color-background-muted)' }}>
              <span style={{ fontWeight: 600 }}>Moves to {keep.pno}</span>
              <Text color="secondary">{movesText(s.preview?.moves, today)}</Text>
            </VStack>
          </>
        )}
        <Text type="caption" color="secondary">{drop.pno} stops working; links to it open {keep.pno}. Merging cannot be undone. It is logged with your name.</Text>
        {error ? <Text color="critical" role="alert">{error}</Text> : null}
        <HStack gap={2} justify="between">
          <Button variant="secondary" size="sm" label="Keep the other record instead" onClick={onSwap} isDisabled={busy} />
          <HStack gap={2}>
            <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
            <Button variant="primary" label="Merge records" onClick={go} isLoading={busy} isDisabled={s.loading || Boolean(s.error)} />
          </HStack>
        </HStack>
      </VStack>
    </Dialog>
  );
}
