import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Drawer } from '@astryxdesign/core/Drawer';
import { IconButton } from '@astryxdesign/core/IconButton';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useAuth } from '../../contexts/AuthContext';
import { useCollectPayment } from '../../hooks/useCollectPayment';
import { fetchPatientPreview } from '../../services/api';
import { PATIENTS_DEMO_DATA } from '../../lib/featureFlags';
import { ALERT_TONE, ageOn, dueChip, formStates, formatPhone, initials, pno, previewNext, previewVisit, showBalance } from './patientsCopy';

const H = ({ children, extra }) => <h3 style={{ margin: 0, fontSize: 14, fontWeight: 600 }}>{children}{extra ? <span style={{ fontWeight: 500, opacity: 0.7 }}> · {extra}</span> : null}</h3>;
const Icon = ({ d }) => <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d={d} /></svg>;
const SEX = { male: 'Male', female: 'Female', other: 'Other' };

// The list's preview panel (board "Preview panel"): header with ↑ ↓ and close, Collect, alerts, next visit, forms, recent visits, Open record.
// ↑ / ↓ move through the list while it is open (onStep) and Enter opens the record (onOpen); Esc and the close button close it. No notes (clinical text) are read here.
// New booking opens the calendar's quick-booking panel (it cannot take a patient yet, so the patient is picked there). Message and Sign at the desk are shown as on the
// board but disabled: there is no Inbox page and no tablet signing screen yet (only the database action).
export default function PreviewPanel({ row, today, onClose, onStep, onOpen }) {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const [s, setS] = useState({ loading: true, error: null, data: null });
  const [tick, setTick] = useState(0);
  const id = row?.id;
  useEffect(() => {
    if (!id) return undefined;
    let live = true;
    setS((x) => ({ loading: true, error: null, data: tick ? x.data : null }));
    fetchPatientPreview(id, today).then(({ data, error }) => { if (live) setS({ loading: false, error, data }); });
    return () => { live = false; };
  }, [id, today, tick]);
  useEffect(() => {
    if (!id) return undefined;
    const onKey = (e) => {
      if (e.target.closest?.('input, textarea, select, [role=combobox]')) return;
      if (e.key === 'ArrowDown') { e.preventDefault(); onStep(1); } else if (e.key === 'ArrowUp') { e.preventDefault(); onStep(-1); }
      else if (e.key === 'Enter' && !e.target.closest?.('button, a')) { e.preventDefault(); onOpen?.(id); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [id, onStep, onOpen]);
  const { startCollect, modal, error: collectError } = useCollectPayment({ branchId: row?.home_branch_id, customerId: id, onPaid: () => setTick((t) => t + 1) });

  const d = s.data;
  const nx = d ? previewNext(d.next, today) : null;
  const forms = d ? formStates(d.templates, d.submissions) : [];
  const due = row && showBalance(profile?.role) ? dueChip(row.balance) : null;
  const confirmed = d ? d.alerts.filter((a) => a.confirmed_at) : [];
  const open = d ? d.alerts.filter((a) => !a.confirmed_at) : [];
  const sub = row ? [pno(row.patient_no), ageOn(row.date_of_birth), SEX[(row.gender || '').toLowerCase()], formatPhone(row.phone), row.family_label].filter((v) => v != null && v !== '').join(' · ') : '';
  return (
    <>
      <Drawer isOpen={Boolean(row)} onOpenChange={(o) => { if (!o) onClose(); }} label="Patient preview" width={400}>
        {row ? (
          <VStack gap={0} style={{ height: '100%' }}>
            <HStack gap={2} align="center" style={{ padding: '20px 24px 12px' }}>
              <span aria-hidden style={{ width: 44, height: 44, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600, flex: '0 0 auto' }}>{initials(row.full_name)}</span>
              <VStack gap={0} style={{ flex: '1 1 auto', minWidth: 0 }}>
                <span style={{ fontSize: 17, fontWeight: 700, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{row.full_name}</span>
                <Text type="caption" color="secondary">{sub}</Text>
              </VStack>
              <IconButton label="Previous patient" variant="ghost" icon={<Icon d="M6 15l6-6 6 6" />} onClick={() => onStep(-1)} />
              <IconButton label="Next patient" variant="ghost" icon={<Icon d="M6 9l6 6 6-6" />} onClick={() => onStep(1)} />
              <IconButton label="Close" variant="ghost" icon={<Icon d="M6 6l12 12M18 6L6 18" />} onClick={onClose} />
            </HStack>
            <HStack gap={2} wrap="wrap" style={{ padding: '0 24px 16px' }}>
              {profile?.role !== 'admin_viewer' ? <Link to={`/${orgSlug}/dashboard?view=calendar&newBooking=1`} title="Opens a new booking (the patient is picked there)"><Button label="New booking" variant="primary" size="sm" icon={<Icon d="M12 5v14M5 12h14" />} /></Link> : null}
              <span title="Coming with the Inbox"><Button label="Message" variant="secondary" size="sm" isDisabled /></span>
              {due ? <Button label={`Collect NPR ${Number(row.balance).toLocaleString('en-US')}`} variant="secondary" size="sm" onClick={() => startCollect(null, id)} /> : null}
            </HStack>
            {collectError ? <Text color="critical" role="alert" style={{ padding: '0 24px 12px' }}>{collectError}</Text> : null}
            <VStack gap={5} style={{ flex: '1 1 auto', overflow: 'auto', padding: '16px 24px', borderTop: '1px solid var(--color-border)' }}>
              {s.loading ? <VStack gap={3} aria-busy="true" aria-label="Loading"><Skeleton height={20} index={0} /><Skeleton height={20} index={1} /><Skeleton height={20} index={2} /></VStack> : s.error ? (
                <Text color="secondary">This patient could not be loaded. Close the panel and try again.</Text>
              ) : (
                <>
                  <VStack gap={2}><H>Medical alerts</H>
                    {d.alerts.length ? (
                      <>
                        {confirmed.length ? <HStack gap={2} wrap="wrap">{confirmed.map((a) => <Badge key={a.id} variant={ALERT_TONE[a.severity] || 'blue'} label={a.text} />)}</HStack> : null}
                        {open.map((a) => <HStack key={a.id} gap={2} align="center" wrap="wrap"><Badge variant="neutral" label="Not confirmed" /><span>{a.text}</span></HStack>)}
                      </>
                    ) : <Text color="secondary">None recorded</Text>}
                  </VStack>
                  <VStack gap={1}><H>Next visit</H>
                    {nx ? (
                      <>
                        <HStack gap={2} align="center">{nx.today ? <Badge variant="green" label="Today" /> : null}<span style={{ fontWeight: 600 }}>{nx.when} · {nx.what}</span></HStack>
                        <Text color="secondary">{nx.who}</Text>
                        {PATIENTS_DEMO_DATA ? <HStack gap={2} align="center"><span style={{ flex: '0 0 auto', whiteSpace: 'nowrap' }}><Badge variant="purple" label="Follow-up agent" /></span><Text type="caption" color="secondary">Confirmed by WhatsApp reply, yesterday 9:15 am</Text></HStack> : null}
                      </>
                    ) : <Text color="secondary">Nothing booked</Text>}
                  </VStack>
                  <VStack gap={2}><H>{nx?.today ? 'Forms for today' : 'Forms'}</H>
                    {forms.length ? forms.map((f) => <HStack key={f.id} gap={2} align="center"><span style={{ flex: '1 1 auto' }}>{f.title}</span><Badge variant={f.tone} label={f.text} /></HStack>) : <Text color="secondary">No required forms</Text>}
                    {forms.some((f) => f.state !== 'done') ? <span title="Coming with desk signing" style={{ alignSelf: 'flex-start' }}><Button label="Sign at the desk" variant="secondary" size="sm" icon={<Icon d="M8 3h8a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM11 18h2" />} isDisabled /></span> : null}
                  </VStack>
                  <VStack gap={2}><H extra={d.visitCount ? `${d.visitCount} in all` : null}>Recent visits</H>
                    {d.visits.length ? d.visits.map((b) => { const v = previewVisit(b); return (
                      <HStack key={v.id} gap={3} align="start"><span style={{ flex: '0 0 52px', opacity: 0.7, fontVariantNumeric: 'tabular-nums' }}>{v.date}</span><span>{v.what}<Text type="caption" color="secondary" style={{ display: 'block', fontSize: 12 }}>{v.where}</Text></span></HStack>); }) : <Text color="secondary">No completed visits</Text>}
                  </VStack>
                </>
              )}
            </VStack>
            <HStack gap={3} align="center" style={{ padding: '14px 24px', borderTop: '1px solid var(--color-border)' }}>
              <Link to={`/${orgSlug}/patients/${row.id}`} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'underline' }}>Open record</Link>
              <Text type="caption" color="secondary" style={{ marginLeft: 'auto' }}>Enter opens it · Esc closes</Text>
            </HStack>
          </VStack>
        ) : null}
      </Drawer>
      {modal}
    </>
  );
}
