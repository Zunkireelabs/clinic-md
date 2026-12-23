import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Card } from '@astryxdesign/core/Card';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { fetchPractitionerToday } from '../../services/api';
import { ALERT_TONE, todayRow } from './patientsCopy';
import { DEMO } from './demoData';

// "My patients today" (board "Practitioner · My patients"): the signed-in practitioner's bookings today, with alert chips, form state and the last note's first line.
// The note line comes from the database through the note policy: a role that may not read notes gets nothing there. Shows nothing if there is nothing today or the read fails.
export default function TodayCard() {
  const { orgSlug } = useParams();
  const [rows, setRows] = useState(null);
  useEffect(() => { let live = true; fetchPractitionerToday().then(({ data }) => { if (live) setRows(data); }); return () => { live = false; }; }, []);
  if (!rows || !rows.length) return null;
  const left = rows.filter((r) => r.status !== 'Completed').length;
  const chairs = [...new Set(rows.map((r) => r.chair_name).filter(Boolean))];
  return (
    <Card padding={4}>
      <VStack gap={2}>
        <HStack justify="between" align="center"><span style={{ fontSize: 17, fontWeight: 600 }}>My patients today</span><Text color="secondary">{left} left{chairs.length === 1 ? ` · ${chairs[0]}` : DEMO && !chairs.length ? ' · Chair 2' : ''}</Text></HStack>
        {rows.map((r, idx) => { const t = todayRow(r); if (DEMO && idx === 0) t.inChair = true; return (
          <HStack key={r.booking_id} gap={3} align="start" wrap="wrap" style={{ padding: '12px 0', borderTop: '1px solid var(--color-border)' }}>
            <span style={{ flex: '0 0 72px', fontWeight: 600, fontVariantNumeric: 'tabular-nums' }}>{t.time}</span>
            <VStack gap={1} style={{ flex: '1 1 220px', minWidth: 0 }}>
              <span><Link to={`/${orgSlug}/patients/${r.customer_id}`} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'none' }}>{r.patient_name}</Link><Text color="secondary" style={{ display: 'inline' }}> · {t.what}</Text></span>
              {t.note ? <Text color="secondary">{t.note}</Text> : null}
            </VStack>
            <HStack gap={1} wrap="wrap" style={{ flex: '0 1 auto', marginLeft: 'auto', paddingLeft: 84 }}>
              {t.inChair ? <Badge variant="green" label="In chair" /> : null}
              {t.alerts.map((a, i) => <Badge key={i} variant={ALERT_TONE[a.severity] || 'blue'} label={a.text} />)}
              <Badge variant={t.form.tone} label={t.form.text} />
            </HStack>
          </HStack>); })}
      </VStack>
    </Card>
  );
}
