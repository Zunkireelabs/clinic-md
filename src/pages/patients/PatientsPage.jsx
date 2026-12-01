import React, { useCallback, useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Heading } from '@astryxdesign/core/Heading';
import { Selector } from '@astryxdesign/core/Selector';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Text } from '@astryxdesign/core/Text';
import { TextInput } from '@astryxdesign/core/TextInput';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { Theme } from '@astryxdesign/core/theme';
import { ToastViewport } from '@astryxdesign/core/Toast';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { EmptyCard, useAfter } from '../home/components/SectionState';
import { usePatientsData, useDebounced } from './usePatientsData';
import AttentionList from './AttentionList';
import DuplicatesList from './DuplicatesList';
import PreviewPanel from './PreviewPanel';
import TodayCard from './TodayCard';
import { LAST_VISIT_OPTIONS, PAGE_SIZE, alertChips, defaultView, dueChip, emptyKind, fmtCount, headerSub, initials, nextVisit, rangeText, shortDate, showBalance, sortOptionsFor, subLine, viewsFor } from './patientsCopy';
import '../home/home.css';

// Patients list (CMD-101 step D; boards Patients list: Front desk Normal / Loading / Error / No results / Empty, Practitioner My patients, Read-only).
// Step E adds the preview panel, Needs attention rows, the practitioner's My patients today card and the phone cards. Not yet: Duplicates tab and merge (F), Practitioner and Treatment filters, columns chooser,
// New patient / Import / Export buttons, bulk notices (out of CMD-101).
const dot = { width: 32, height: 32, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600, flex: '0 0 auto' };
const th = { textAlign: 'left', padding: '8px 12px', fontSize: 12, fontWeight: 500, color: 'var(--color-text-secondary)', whiteSpace: 'nowrap' };
const td = { padding: '10px 12px', borderTop: '1px solid var(--color-border)', verticalAlign: 'middle' };

function Chip({ c }) {
  return c.tone ? <Badge variant={c.tone} label={c.text} /> : <Badge variant="neutral" label={c.text} />;
}

export function Row({ r, orgSlug, money, selected, onSelect }) {
  const nv = nextVisit(r);
  const due = money ? dueChip(r.balance) : null;
  const chips = alertChips(r);
  return (
    <tr aria-selected={selected || undefined} onClick={() => onSelect?.(r.id)} style={{ cursor: onSelect ? 'pointer' : undefined, background: selected ? 'var(--color-background-muted)' : undefined }}>
      <td style={td}>
        <HStack gap={3} align="center">
          <span style={dot} aria-hidden>{initials(r.full_name)}</span>
          <VStack gap={0}>
            <Link to={`/${orgSlug}/patients/${r.id}`} onClick={(e) => { if (onSelect && !(e.metaKey || e.ctrlKey || e.shiftKey)) e.preventDefault(); }} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'none' }}>{r.full_name}</Link>
            <Text type="caption" color="secondary">{subLine(r)}</Text>
          </VStack>
        </HStack>
      </td>
      <td style={td} className="hidden sm:table-cell"><Text color="secondary">{r.phone || '—'}</Text></td>
      <td style={{ ...td, whiteSpace: 'nowrap' }}>{nv ? <HStack gap={2} align="center">{nv.today ? <Badge variant="green" label="Today" /> : null}<span>{nv.text}</span></HStack> : <Text color="secondary">—</Text>}</td>
      <td style={td} className="hidden sm:table-cell"><Text color="secondary">{shortDate(r.last_visit)}</Text></td>
      <td style={td} className="hidden md:table-cell"><Text color="secondary">{r.practitioner_name || '—'}</Text></td>
      {money ? <td style={td} className="hidden md:table-cell">{due ? <Badge variant="yellow" label={due} /> : <Text color="secondary">—</Text>}</td> : null}
      <td style={td}>{chips.length ? <HStack gap={1} wrap="wrap">{chips.map((c, i) => <Chip key={i} c={c} />)}</HStack> : <Text color="secondary">—</Text>}</td>
    </tr>
  );
}

// Under 640 px the table gives way to cards (board phone list): name and sub-line, next visit, alerts. Tapping opens the preview.
function PhoneRow({ r, orgSlug, selected, onSelect }) {
  const nv = nextVisit(r);
  const chips = alertChips(r);
  return (
    <a href={`/${orgSlug}/patients/${r.id}`} onClick={(e) => { if (!(e.metaKey || e.ctrlKey || e.shiftKey)) { e.preventDefault(); onSelect(r.id); } }}
      style={{ display: 'flex', gap: 12, padding: '14px 4px', borderTop: '1px solid var(--color-border)', color: 'inherit', textDecoration: 'none', background: selected ? 'var(--color-background-muted)' : undefined }}>
      <span style={dot} aria-hidden>{initials(r.full_name)}</span>
      <VStack gap={1} style={{ flex: '1 1 auto', minWidth: 0 }}>
        <span style={{ fontWeight: 600 }}>{r.full_name}</span>
        <Text type="caption" color="secondary">{subLine(r)}</Text>
        {nv ? <HStack gap={2} align="center">{nv.today ? <Badge variant="green" label="Today" /> : null}<span>{nv.text}</span></HStack> : null}
        {chips.length ? <HStack gap={1} wrap="wrap">{chips.map((c, i) => <Chip key={i} c={c} />)}</HStack> : null}
      </VStack>
    </a>
  );
}

function SkeletonRows() {
  return (
    <VStack gap={0} aria-busy="true" aria-label="Loading patients">
      {Array.from({ length: 10 }, (_, i) => <div key={i} style={{ padding: '12px 12px', borderTop: '1px solid var(--color-border)' }}><Skeleton height={32} index={i} /></div>)}
    </VStack>
  );
}

function Tabs({ views, view, onChange }) {
  return (
    <nav role="tablist" aria-label="Patient views" style={{ display: 'flex', gap: 24, borderBottom: '1px solid var(--color-border)', overflowX: 'auto' }}>
      {views.map((v) => {
        const on = v.key === view;
        return (
          <button key={v.key} type="button" role="tab" aria-selected={on} onClick={() => onChange(v.key)}
            style={{ flex: '0 0 auto', height: 40, display: 'inline-flex', alignItems: 'center', gap: 6, background: 'none', border: 0, borderBottom: `2px solid ${on ? 'currentColor' : 'transparent'}`,
              font: 'inherit', fontWeight: on ? 600 : 500, opacity: on ? 1 : 0.7, cursor: 'pointer', whiteSpace: 'nowrap', color: 'inherit' }}>
            {v.label}{v.count != null ? <span style={{ fontWeight: 500, opacity: 0.7, fontVariantNumeric: 'tabular-nums' }}>{fmtCount(v.count)}</span> : null}
          </button>
        );
      })}
    </nav>
  );
}

export default function PatientsPage() {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const { branchId, branchName, isOverall } = useBranch();
  const role = profile?.role;
  const [view, setView] = useState(() => defaultView(role));
  const [text, setText] = useState('');
  const [sort, setSort] = useState('next_visit:asc');
  const [lastVisit, setLastVisit] = useState('any');
  const [page, setPage] = useState(0);
  const q = useDebounced(text);
  const [selectedId, setSelectedId] = useState(null);
  const today = new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kathmandu' });
  useEffect(() => { setPage(0); }, [view, q, sort, lastVisit, branchId]);
  useEffect(() => { if (role) setView(defaultView(role)); }, [role]);

  const d = usePatientsData({ branchId, view, q, sort, lastVisit: lastVisit === 'any' ? '' : lastVisit, page });
  const money = showBalance(role);
  const where = branchName || 'All branches';
  const late = useAfter(300, d.loading && !d.rows.length);
  const filtered = lastVisit !== 'any';
  const kind = d.loading || d.error ? null : emptyKind({ total: d.total, q: q.trim(), view, filtered });
  const views = viewsFor(role, d.counts);
  const sub = headerSub({ role, counts: d.counts, where, q });
  const selectedIdx = d.rows.findIndex((r) => r.id === selectedId);
  const step = useCallback((delta) => setSelectedId((cur) => {
    const i = d.rows.findIndex((r) => r.id === cur);
    const n = Math.min(Math.max(i + delta, 0), d.rows.length - 1);
    return d.rows[n]?.id ?? cur;
  }), [d.rows]);
  const attention = view === 'attention' && role !== 'practitioner';
  const duplicates = view === 'duplicates' && d.counts?.duplicates != null;
  const clear = () => { setText(''); setLastVisit('any'); };

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
      <div className="home-bleed">
        <VStack gap={6}>
          <VStack gap={0}>
            <Heading level={1}>Patients</Heading>
            <Text color="secondary">{sub}</Text>
          </VStack>
          {role === 'practitioner' && view === 'mine' ? <TodayCard /> : null}
          <Card padding={4}>
            <VStack gap={3}>
              <HStack gap={3} align="end" wrap="wrap">
                <div style={{ flex: '0 1 360px', minWidth: 220 }}><TextInput label="Search patients" isLabelHidden placeholder="Search name, phone, P-number or old file number" value={text} onChange={setText} /></div>
                <div style={{ width: 190 }}><Selector label="Last visit" isLabelHidden options={LAST_VISIT_OPTIONS} value={lastVisit} onChange={(v) => setLastVisit(v ?? 'any')} /></div>
                <span style={{ flex: '1 1 auto' }} />
                <Text type="caption" color="secondary">Sort</Text>
                <div style={{ width: 190 }}><Selector label="Sort" isLabelHidden options={sortOptionsFor(role)} value={sort} onChange={(v) => v && setSort(v)} /></div>
              </HStack>
              <Tabs views={views} view={view} onChange={setView} />
              {duplicates ? <DuplicatesList today={today} onChanged={d.retry} /> : attention ? <AttentionList branchId={branchId} today={today} /> : d.loading && !d.rows.length ? (late ? <SkeletonRows /> : null) : d.error ? (
                <EmptyCard icon="CircleAlert" tone="error" title="The patient list did not load"
                  text="Nothing has changed. You can still open a patient from the calendar or the inbox. Try again in a moment." actions={<Button label="Try again" variant="secondary" onClick={d.retry} />} />
              ) : kind === 'no-match' ? (
                <EmptyCard icon="Search" tone="gray" title={q.trim() ? `No patient called “${q.trim()}” at ${where}` : 'No patient matches'}
                  text={isOverall ? 'Check the spelling, or clear the search and filters.' : 'Search every branch, or check the spelling.'}
                  actions={<Button label="Clear search and filters" variant="secondary" onClick={clear} />} />
              ) : kind === 'new-clinic' ? (
                <EmptyCard icon="Users" tone="gray" title="No patients yet" text="Patients are added when someone books, online or at the desk." />
              ) : kind === 'empty-view' ? (
                <EmptyCard icon="Check" tone="green" title="No one here" text="Nobody is in this view right now." />
              ) : (
                <>
                  <div className="hidden sm:block" style={{ overflowX: 'auto', opacity: d.loading ? 0.6 : 1 }}>
                    <table style={{ width: '100%', borderCollapse: 'collapse' }}>
                      <thead><tr>
                        <th style={th}>Patient</th><th style={th} className="hidden sm:table-cell">Phone</th><th style={th}>Next visit</th><th style={th} className="hidden sm:table-cell">Last visit</th>
                        <th style={th} className="hidden md:table-cell">Practitioner</th>{money ? <th style={th} className="hidden md:table-cell">Balance</th> : null}<th style={th}>Medical alerts</th>
                      </tr></thead>
                      <tbody>{d.rows.map((r) => <Row key={r.id} r={r} orgSlug={orgSlug} money={money} selected={r.id === selectedId} onSelect={setSelectedId} />)}</tbody>
                    </table>
                  </div>
                  <div className="sm:hidden" style={{ opacity: d.loading ? 0.6 : 1 }}>{d.rows.map((r) => <PhoneRow key={r.id} r={r} orgSlug={orgSlug} selected={r.id === selectedId} onSelect={setSelectedId} />)}</div>
                  <HStack gap={2} align="center" style={{ width: '100%' }}>
                    <Text type="caption" color="secondary" style={{ flex: '1 1 auto' }}>{rangeText(page * PAGE_SIZE, d.rows.length, d.total)} at {where}</Text>
                    <Button label="Previous" variant="secondary" size="sm" isDisabled={page === 0} onClick={() => setPage((p) => p - 1)} />
                    <Button label="Next" variant="secondary" size="sm" isDisabled={(page + 1) * PAGE_SIZE >= d.total} onClick={() => setPage((p) => p + 1)} />
                  </HStack>
                </>
              )}
            </VStack>
          </Card>
        </VStack>
      </div>
      <PreviewPanel row={selectedIdx >= 0 ? d.rows[selectedIdx] : null} today={today} onClose={() => setSelectedId(null)} onStep={step} />
      </ToastViewport>
    </Theme>
  );
}
