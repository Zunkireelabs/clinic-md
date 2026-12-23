import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { fetchPractitionerToday, fetchPatientList } from '../../services/api';
import { ALERT_TONE, initials, shortDate, subLine, todayRow } from './patientsCopy';

const Chev = () => <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden style={{ opacity: 0.5, flex: '0 0 auto' }}><path d="M9 6l6 6-6 6" /></svg>;
const Section = ({ title, count, children }) => (
  <VStack gap={2}>
    <HStack justify="between" align="center"><span style={{ fontSize: 14, fontWeight: 600 }}>{title}</span>{count != null ? <Text color="secondary">{count}</Text> : null}</HStack>
    <div style={{ margin: '0 -16px', background: '#fff', borderTop: '1px solid var(--color-border)', borderBottom: '1px solid var(--color-border)' }}>{children}</div>
  </VStack>
);

// The practitioner's phone "Today" segment (board "Patients · Practitioner · Today · Phone"): "Still to see today" from practitioner_today, then "Recently seen".
// The last-note line comes from the database through the note policy. "Recently seen" shows the date only: the list has no last-treatment field.
export default function PractitionerPhone() {
  const { orgSlug } = useParams();
  const [today, setToday] = useState(null);
  const [seen, setSeen] = useState([]);
  useEffect(() => {
    let live = true;
    fetchPractitionerToday().then(({ data }) => { if (live) setToday(data || []); });
    fetchPatientList({ view: 'mine', sort: 'last_visit', dir: 'desc', limit: 3 }).then(({ data }) => { if (live) setSeen((data?.rows || []).filter((r) => r.last_visit)); });
    return () => { live = false; };
  }, []);
  const left = (today || []).filter((r) => r.status !== 'Completed');
  return (
    <VStack gap={5}>
      <Section title="Still to see today" count={today ? left.length : null}>
        {today && !left.length ? <div style={{ padding: 16 }}><Text color="secondary">Nobody else is booked with you today.</Text></div> : null}
        {left.map((r) => { const t = todayRow(r); return (
          <Link key={r.booking_id} to={`/${orgSlug}/patients/${r.customer_id}`} style={{ display: 'flex', gap: 12, padding: '14px 16px', color: 'inherit', textDecoration: 'none', borderTop: '1px solid var(--color-border)' }}>
            <span style={{ flex: '0 0 64px', fontWeight: 600, fontVariantNumeric: 'tabular-nums' }}>{t.time}</span>
            <VStack gap={1} style={{ flex: '1 1 auto', minWidth: 0 }}>
              <span style={{ fontWeight: 600 }}>{r.patient_name}</span>
              <Text color="secondary">{t.what}</Text>
              <HStack gap={1} wrap="wrap">
                {t.inChair ? <Badge variant="green" label="In chair" /> : null}
                {t.alerts.map((a, i) => <Badge key={i} variant={ALERT_TONE[a.severity] || 'blue'} label={a.text} />)}
                <Badge variant={t.form.tone} label={t.form.text} />
              </HStack>
              {t.note ? <Text color="secondary">{t.note}</Text> : null}
            </VStack>
            <Chev />
          </Link>); })}
      </Section>
      {seen.length ? (
        <Section title="Recently seen">
          {seen.map((r) => (
            <Link key={r.id} to={`/${orgSlug}/patients/${r.id}`} style={{ display: 'flex', alignItems: 'center', gap: 12, padding: '12px 16px', minHeight: 44, color: 'inherit', textDecoration: 'none', borderTop: '1px solid var(--color-border)' }}>
              <span aria-hidden style={{ width: 36, height: 36, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600 }}>{initials(r.full_name)}</span>
              <VStack gap={0} style={{ flex: '1 1 auto', minWidth: 0 }}><span style={{ fontWeight: 600 }}>{r.full_name}</span><Text color="secondary">Seen {shortDate(r.last_visit)} · {subLine({ ...r, family_label: null })}</Text></VStack>
              <Chev />
            </Link>
          ))}
        </Section>
      ) : null}
    </VStack>
  );
}
