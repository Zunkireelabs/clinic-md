import React, { useCallback, useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { EmptyCard, useAfter } from '../home/components/SectionState';
import { fetchPatientDuplicatePairs } from '../../services/api';
import { runAction } from '../../services/actions';
import { defaultKeep, pairSide, refusalText } from './patientsCopy';
import MergeDialog from './MergeDialog';

function Side({ p, orgSlug }) {
  return (
    <VStack gap={0} style={{ flex: '1 1 0', minWidth: 0, padding: '12px 14px', borderRadius: 10, background: 'var(--color-background-muted)' }}>
      <Link to={`/${orgSlug}/patients/${p.id}`} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'none' }}>{p.name}</Link>
      <Text type="caption" color="secondary">{p.pno}</Text>
      <span style={{ overflowWrap: 'anywhere' }}>{p.meta || '—'}</span>
      <Text type="caption" color="secondary">{p.visits}</Text>
    </VStack>
  );
}

// Duplicates tab (board "Possible duplicates"): manager and owner only. Each pair shows the reason from the database, both records, and the actions for its kind:
// same person -> Review and merge / Not the same person; family -> Link as family / Merge / Not related. Every action is an audited act_* call.
export default function DuplicatesList({ today, onChanged }) {
  const { orgSlug } = useParams();
  const toast = useToast();
  const [s, setS] = useState({ loading: true, error: null, pairs: [] });
  const [tick, setTick] = useState(0);
  const [merging, setMerging] = useState(null); // { pair, keepSide: 'a' | 'b' }
  const [busyKey, setBusyKey] = useState(null);
  useEffect(() => {
    let live = true; setS((x) => ({ ...x, loading: true, error: null }));
    fetchPatientDuplicatePairs().then(({ data, error }) => { if (live) setS({ loading: false, error, pairs: data || [] }); });
    return () => { live = false; };
  }, [tick]);
  const late = useAfter(300, s.loading);
  const reload = useCallback(() => { setTick((t) => t + 1); onChanged?.(); }, [onChanged]);

  const act = async (pair, name, done) => {
    const key = `${pair.customer_id_a}:${pair.customer_id_b}`;
    setBusyKey(key);
    const r = await runAction(name, { aId: pair.customer_id_a, bId: pair.customer_id_b });
    setBusyKey(null);
    if (!r.ok) { toast({ body: refusalText(r.error, 'That did not work. Nothing was changed.') }); return; }
    toast({ body: done }); reload();
  };

  if (s.loading) return late ? <VStack gap={2} aria-busy="true" aria-label="Loading">{[0, 1, 2].map((i) => <Skeleton key={i} height={120} index={i} />)}</VStack> : null;
  if (s.error) return <EmptyCard icon="CircleAlert" tone="error" title="The duplicates list did not load" text={refusalText(s.error, 'Nothing has changed. Try again in a moment.')} actions={<Button label="Try again" variant="secondary" size="sm" onClick={() => setTick((t) => t + 1)} />} />;
  if (!s.pairs.length) return <EmptyCard icon="Check" tone="green" title="No possible duplicates" text="Patients who share a phone, or a name and email, show here." />;
  const keepSide = merging?.keepSide;
  const dropSide = keepSide === 'a' ? 'b' : 'a';
  return (
    <>
      <Text type="caption" color="secondary">Family members who share a phone are linked, not merged. A merge moves every visit, note, payment and message to one record and is logged; it cannot be undone.</Text>
      <VStack gap={3}>
        {s.pairs.map((p) => {
          const key = `${p.customer_id_a}:${p.customer_id_b}`;
          const busy = busyKey === key;
          const keep = defaultKeep(p);
          return (
            <Card key={key} padding={4}>
              <VStack gap={3}>
                <span style={{ fontWeight: 600 }}>{p.reason_text}</span>
                <HStack gap={3} align="stretch" wrap="wrap"><Side p={pairSide(p, 'a', undefined)} orgSlug={orgSlug} /><Side p={pairSide(p, 'b', undefined)} orgSlug={orgSlug} /></HStack>
                <HStack gap={2} wrap="wrap">
                  {p.kind === 'family' ? (
                    <>
                      <Button label="Link as family" variant="primary" size="sm" isLoading={busy} onClick={() => act(p, 'duplicates.link_family', 'Linked as family')} />
                      <Button label="Merge" variant="secondary" size="sm" isDisabled={busy} onClick={() => setMerging({ pair: p, keepSide: keep })} />
                      <Button label="Not related" variant="tertiary" size="sm" isDisabled={busy} onClick={() => act(p, 'duplicates.dismiss', 'Marked as not related')} />
                    </>
                  ) : (
                    <>
                      <Button label="Review and merge" variant="primary" size="sm" isDisabled={busy} onClick={() => setMerging({ pair: p, keepSide: keep })} />
                      <Button label="Not the same person" variant="tertiary" size="sm" isLoading={busy} onClick={() => act(p, 'duplicates.dismiss', 'Marked as not the same person')} />
                    </>
                  )}
                </HStack>
              </VStack>
            </Card>
          );
        })}
      </VStack>
      {merging ? (
        <MergeDialog pair={merging.pair} keep={pairSide(merging.pair, keepSide, undefined)} drop={pairSide(merging.pair, dropSide, undefined)} today={today}
          onClose={() => setMerging(null)} onSwap={() => setMerging((m) => ({ ...m, keepSide: m.keepSide === 'a' ? 'b' : 'a' }))} onDone={reload} />
      ) : null}
    </>
  );
}
