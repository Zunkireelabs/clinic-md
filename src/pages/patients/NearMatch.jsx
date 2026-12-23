import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { fetchPatientList } from '../../services/api';
import { initials, nearMatchLine } from './patientsCopy';
import { DEMO, demoNearMatch } from './demoData';

// No result at this branch (board "No results (other branch)"): the same search over every branch, and the first match as a card with Open record.
export default function NearMatch({ q, onFound }) {
  const { orgSlug } = useParams();
  const [row, setRow] = useState(null);
  useEffect(() => {
    let live = true; setRow(null);
    fetchPatientList({ branchId: null, view: 'all', q, limit: 1 }).then(({ data }) => { const r = data?.rows?.[0] || (DEMO ? demoNearMatch() : null); if (live) { setRow(r); onFound?.(r); } });
    return () => { live = false; };
  }, [q]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!row) return null;
  return (
    <HStack gap={3} align="center" style={{ padding: '12px 14px', borderRadius: 10, border: '1px solid var(--color-border)' }}>
      <span aria-hidden style={{ width: 32, height: 32, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600 }}>{initials(row.full_name)}</span>
      <VStack gap={0} style={{ flex: '1 1 auto', minWidth: 0 }}>
        <span style={{ fontWeight: 600 }}>{row.full_name}</span>
        <Text type="caption" color="secondary">{nearMatchLine(row)}</Text>
      </VStack>
      <Link to={`/${orgSlug}/patients/${row.id}`}><Button label="Open record" variant="secondary" size="sm" /></Link>
    </HStack>
  );
}
