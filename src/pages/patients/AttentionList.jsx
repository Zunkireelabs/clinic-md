import React, { useEffect, useMemo, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Text } from '@astryxdesign/core/Text';
import { VStack } from '@astryxdesign/core/Stack';
import { EmptyCard, useAfter } from '../home/components/SectionState';
import { fetchPatientNeedsAttention, fetchOpenAlertsFor, fetchAttentionDetails } from '../../services/api';
import { attentionItem, attentionNext, sortAttention } from './patientsCopy';
import { DEMO, demoAttention } from './demoData';

const th = { textAlign: 'left', padding: '8px 12px', fontSize: 12, fontWeight: 500, color: 'var(--color-text-secondary)', whiteSpace: 'nowrap' };
const td = { padding: '10px 12px', borderTop: '1px solid var(--color-border)', verticalAlign: 'middle' };

// Needs attention (board "Patients list · Needs attention"): one row per reason, sorted by the next visit. Read-only: nothing here is sent to a patient.
// The alert text is read for the patients shown (the reason rows only say "an alert to confirm").
export default function AttentionList({ branchId, today }) {
  const { orgSlug } = useParams();
  const [state, setState] = useState({ loading: true, error: null, items: [] });
  const [tick, setTick] = useState(0);
  useEffect(() => {
    let live = true;
    setState((s) => ({ ...s, loading: true, error: null }));
    (async () => {
      const { data, error } = await fetchPatientNeedsAttention(branchId || null);
      if (error) return live && setState({ loading: false, error, items: [] });
      const ids = [...new Set(data.filter((r) => r.reason === 'unconfirmed_alert').map((r) => r.customer_id))];
      const all = [...new Set(data.map((r) => r.customer_id))];
      const [{ data: alerts }, det] = await Promise.all([fetchOpenAlertsFor(ids), fetchAttentionDetails(all, today)]); // a failed read only loses its extra words, not the row
      const text = {};
      (alerts || []).forEach((a) => { if (!text[a.customer_id]) text[a.customer_id] = a.text; });
      const now = new Date();
      if (live) setState({ loading: false, error: null, items: sortAttention(data.map((r) => attentionItem(r, text, { forms: det, now, sharedWith: det.sharedWith[r.customer_id], nextTime: det.next[r.customer_id]?.start_time }))) });
    })();
    return () => { live = false; };
  }, [branchId, tick, today]);
  const late = useAfter(300, state.loading);
  // dev demo: the boards' shared-phone, bounced-number and intake-form rows, only when the real data has no row of that kind
  const items = useMemo(() => (DEMO ? sortAttention([...state.items, ...demoAttention(today).filter((d) => !state.items.some((i) => i.what.startsWith(d.what.slice(0, 12))))]) : state.items), [state.items, today]);

  if (state.loading) return late ? <VStack gap={0} aria-busy="true" aria-label="Loading">{Array.from({ length: 6 }, (_, i) => <div key={i} style={{ padding: 12, borderTop: '1px solid var(--color-border)' }}><Skeleton height={32} index={i} /></div>)}</VStack> : null;
  if (state.error) return <EmptyCard icon="CircleAlert" tone="error" title="The list did not load" text="Nothing has changed. Try again in a moment." actions={<Button label="Try again" variant="secondary" size="sm" onClick={() => setTick((t) => t + 1)} />} />;
  if (!items.length) return <EmptyCard icon="Check" tone="green" title="Nothing needs attention" text="Alerts to confirm, forms due and number problems show here." />;
  return (
    <>
      <Text type="caption" color="secondary">Sorted by the next visit. An item leaves this list when it is done; nothing here is sent to the patient without a person.</Text>
      <div style={{ overflowX: 'auto' }}>
        <table style={{ width: '100%', borderCollapse: 'collapse' }}>
          <thead><tr><th style={th}>Patient</th><th style={th}>Next visit</th><th style={th}>What needs doing</th><th style={th}>State</th><th style={th} /></tr></thead>
          <tbody>
            {items.map((i) => (
              <tr key={i.key}>
                <td style={td}><Link to={`/${orgSlug}/patients/${i.customerId}`} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'none' }}>{i.name}</Link><div><Text type="caption" color="secondary">P-{String(i.patientNo).padStart(5, '0')}</Text></div></td>
                <td style={td}><Text color="secondary">{attentionNext(i.nextDate, today, i.nextTime)}</Text></td>
                <td style={td}>{i.what}<div><Text type="caption" color="secondary">{i.how}</Text></div></td>
                <td style={td}><Badge variant={i.chip.tone || 'neutral'} label={i.chip.text} /></td>
                <td style={{ ...td, textAlign: 'right' }}><Link to={`/${orgSlug}/patients/${i.customerId}`}><Button label="Open" variant="secondary" size="sm" /></Link></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  );
}
