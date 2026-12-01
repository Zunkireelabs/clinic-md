import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { fetchPatientPreview } from '../../services/api';
import { ALERT_TONE, formStates, initials, previewNext, previewVisit, subLine } from './patientsCopy';

const H = ({ children, extra }) => <div style={{ fontSize: 14, fontWeight: 600 }}>{children}{extra ? <span style={{ fontWeight: 500, opacity: 0.7 }}> · {extra}</span> : null}</div>;

// The list's preview panel (board "Preview panel"): alerts, next visit, forms for the required templates, recent visits. No clinical text (notes) is read here.
// ↑ / ↓ move through the list while it is open (onStep); Esc and the close button close it.
// Not here yet: New booking / Message / Collect buttons (they open other flows) and the "Sign at the desk" action.
export default function PreviewPanel({ row, today, onClose, onStep }) {
  const { orgSlug } = useParams();
  const [s, setS] = useState({ loading: true, error: null, data: null });
  const id = row?.id;
  useEffect(() => {
    if (!id) return undefined;
    let live = true;
    setS({ loading: true, error: null, data: null });
    fetchPatientPreview(id, today).then(({ data, error }) => { if (live) setS({ loading: false, error, data }); });
    return () => { live = false; };
  }, [id, today]);
  useEffect(() => {
    if (!id) return undefined;
    const onKey = (e) => {
      if (e.target.closest?.('input, textarea, select, [role=combobox]')) return;
      if (e.key === 'ArrowDown') { e.preventDefault(); onStep(1); } else if (e.key === 'ArrowUp') { e.preventDefault(); onStep(-1); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [id, onStep]);

  const d = s.data;
  const nx = d ? previewNext(d.next, today) : null;
  const forms = d ? formStates(d.templates, d.submissions) : [];
  return (
    <Drawer isOpen={Boolean(row)} onOpenChange={(o) => { if (!o) onClose(); }} label="Patient preview" width={400}>
      <DrawerHeader title={row?.full_name || ''} onOpenChange={(o) => { if (!o) onClose(); }} />
      {row ? (
        <VStack gap={5} style={{ padding: '0 24px 24px' }}>
          <HStack gap={3} align="center">
            <span aria-hidden style={{ width: 44, height: 44, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600 }}>{initials(row.full_name)}</span>
            <VStack gap={0}><Text type="caption" color="secondary">{[subLine(row), row.phone].filter(Boolean).join(' · ')}</Text></VStack>
          </HStack>
          <HStack gap={2}>
            <Button label="Previous" variant="secondary" size="sm" onClick={() => onStep(-1)} />
            <Button label="Next patient" variant="secondary" size="sm" onClick={() => onStep(1)} />
          </HStack>
          {s.loading ? <VStack gap={3} aria-busy="true" aria-label="Loading"><Skeleton height={20} index={0} /><Skeleton height={20} index={1} /><Skeleton height={20} index={2} /></VStack> : s.error ? (
            <Text color="secondary">This patient could not be loaded. Close the panel and try again.</Text>
          ) : (
            <>
              <VStack gap={2}><H>Medical alerts</H>
                {d.alerts.length ? d.alerts.map((a) => (
                  <HStack key={a.id} gap={2} align="center" wrap="wrap"><Badge variant={ALERT_TONE[a.severity] || 'blue'} label={a.text} />{a.confirmed_at ? null : <Badge variant="neutral" label="Not confirmed" />}</HStack>
                )) : <Text color="secondary">None recorded</Text>}
              </VStack>
              <VStack gap={1}><H>Next visit</H>
                {nx ? <><HStack gap={2} align="center">{nx.today ? <Badge variant="green" label="Today" /> : null}<span style={{ fontWeight: 600 }}>{nx.when} · {nx.what}</span></HStack><Text color="secondary">{nx.who}</Text></> : <Text color="secondary">Nothing booked</Text>}
              </VStack>
              <VStack gap={2}><H>Forms</H>
                {forms.length ? forms.map((f) => <HStack key={f.id} gap={2} align="center"><span style={{ flex: '1 1 auto' }}>{f.title}</span><Badge variant={f.tone} label={f.text} /></HStack>) : <Text color="secondary">No required forms</Text>}
              </VStack>
              <VStack gap={2}><H extra={d.visitCount ? `${d.visitCount} in all` : null}>Recent visits</H>
                {d.visits.length ? d.visits.map((b) => { const v = previewVisit(b); return (
                  <HStack key={v.id} gap={3}><span style={{ flex: '0 0 52px', opacity: 0.7 }}>{v.date}</span><span>{v.what}<Text type="caption" color="secondary" style={{ display: 'block' }}>{v.where}</Text></span></HStack>); }) : <Text color="secondary">No completed visits</Text>}
              </VStack>
            </>
          )}
          <HStack gap={3} align="center">
            <Link to={`/${orgSlug}/patients/${row.id}`} style={{ fontWeight: 600 }}>Open record</Link>
            <Text type="caption" color="secondary" style={{ marginLeft: 'auto' }}>↑ ↓ patients · Esc close</Text>
          </HStack>
        </VStack>
      ) : null}
    </Drawer>
  );
}
