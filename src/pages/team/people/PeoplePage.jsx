import React, { useMemo, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Heading } from '@astryxdesign/core/Heading';
import { Selector } from '@astryxdesign/core/Selector';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Switch } from '@astryxdesign/core/Switch';
import { Text } from '@astryxdesign/core/Text';
import { TextInput } from '@astryxdesign/core/TextInput';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { Theme } from '@astryxdesign/core/theme';
import { ToastViewport } from '@astryxdesign/core/Toast';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../../contexts/AuthContext';
import { useBranch } from '../../../contexts/BranchContext';
import TeamTabs from '../TeamTabs';
import { EmptyCard, useAfter } from '../../home/components/SectionState';
import { useLeaveSection } from '../leave/useLeaveData';
import AddPersonDrawer from './AddPersonDrawer';
import { getTeamPeople } from '../../../services/teamApi';
import { ACCESS_OPTIONS, TODAY_OPTIONS, accessLabel, filterPeople, initials, loginChip, personKey, subLine, tiles, todayChip, toCsv } from './peopleCopy';
import '../../home/home.css';

// Team > People (CMD-195; boards TeamPeopleManager, TeamPeopleOwnerAll, TeamPeopleReadOnly, TeamPeopleEmpty, TeamPeopleLoading, TeamPeopleError, TeamFrontDeskLink).
// Cut on purpose (lead): invites and "Invited" states, the branch column's several branches (the home branch shows), the Message button.
// The branch filter is the app's own branch switcher (useBranch), like Schedule and Leave.
const dot = { width: 32, height: 32, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600, flex: 'none' };
const th = { textAlign: 'left', padding: '8px 12px', fontSize: 12, fontWeight: 500, color: 'var(--color-text-secondary)', whiteSpace: 'nowrap' };
const td = { padding: '10px 12px', borderTop: '1px solid var(--color-border)', verticalAlign: 'middle' };

function Tile({ label, value, sub }) {
  return (
    <Card padding={4} style={{ flex: '1 1 0', minWidth: 160 }}>
      <VStack gap={0}>
        <Text type="caption" color="secondary">{label}</Text>
        <span style={{ fontSize: 24, fontWeight: 600, lineHeight: '32px', fontVariantNumeric: 'tabular-nums' }}>{value}</span>
        <Text type="caption" color="secondary">{sub}</Text>
      </VStack>
    </Card>
  );
}

function Chip({ chip }) {
  return chip.tone ? <Badge variant={chip.tone} label={chip.text} /> : <Text color="secondary">{chip.text}</Text>;
}

function Row({ r, orgSlug }) {
  return (
    <tr>
      <td style={td}>
        <HStack gap={3} align="center">
          <span style={dot} aria-hidden>{initials(r.name)}</span>
          <VStack gap={0}>
            <Link to={`/${orgSlug}/team/people/${personKey(r)}`} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'none' }}>{r.name}</Link>
            <Text type="caption" color="secondary">{subLine(r)}</Text>
          </VStack>
        </HStack>
      </td>
      <td style={td} className="hidden sm:table-cell">{r.access ? <Badge variant="neutral" label={accessLabel(r)} /> : <Text color="secondary">—</Text>}</td>
      <td style={td} className="hidden sm:table-cell"><Text color="secondary">{r.branch_name || 'All branches'}</Text></td>
      <td style={td}><Chip chip={todayChip(r)} /></td>
      <td style={td} className="hidden sm:table-cell"><Chip chip={loginChip(r)} /></td>
    </tr>
  );
}

function SkeletonRows() {
  return (
    <VStack gap={0} aria-busy="true" aria-label="Loading people">
      {Array.from({ length: 8 }, (_, i) => <div key={i} style={{ padding: '12px 12px', borderTop: '1px solid var(--color-border)' }}><Skeleton height={32} index={i} /></div>)}
    </VStack>
  );
}

function download(name, text) {
  const url = URL.createObjectURL(new Blob([text], { type: 'text/csv;charset=utf-8' }));
  const a = document.createElement('a');
  a.href = url; a.download = name; a.click();
  URL.revokeObjectURL(url);
}

export function FrontDeskLink() {
  const { orgSlug } = useParams();
  const navigate = useNavigate();
  return (
    <Theme theme={clinicTheme} mode="light">
      <div className="home-bleed">
        <EmptyCard icon="Lock" tone="gray" title="Team is for managers and the owner" text="Your schedule, leave and payslips are under your name, at the bottom of the sidebar."
          actions={<Button label="Open my work" variant="secondary" onClick={() => navigate(`/${orgSlug}/team/me`)} />} />
      </div>
    </Theme>
  );
}

function People() {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const { branchId, branchName } = useBranch();
  const section = useLeaveSection(() => getTeamPeople(branchId), [branchId]);
  const [q, setQ] = useState('');
  const [access, setAccess] = useState('all');
  const [today, setToday] = useState('all');
  const [showInactive, setShowInactive] = useState(false);
  const readOnly = profile?.role === 'admin_viewer';
  const [adding, setAdding] = useState(false);
  const rows = section.data || [];
  const shown = useMemo(() => filterPeople(rows, { q, access, today, showInactive }), [rows, q, access, today, showInactive]);
  const t = useMemo(() => tiles(rows), [rows]);
  const active = rows.filter((r) => r.is_active);
  const where = branchName || 'All branches';
  const skeletonLate = useAfter(300, section.loading);
  const filtered = Boolean(q.trim()) || access !== 'all' || today !== 'all';
  const sub = section.data ? `${where} · ${active.length} ${active.length === 1 ? 'person' : 'people'} · ${t.working} working now${readOnly ? ' · you can view, not change' : ''}` : where;

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <HStack justify="between" align="center" wrap="wrap" gap={3} style={{ width: '100%' }}>
              <VStack gap={0}>
                <Heading level={1}>Team</Heading>
                <Text color="secondary">{sub}</Text>
              </VStack>
              {!readOnly ? (
                <HStack gap={2}>
                  <Button label="Export" variant="secondary" isDisabled={!shown.length} onClick={() => download(`team-${where.toLowerCase().replace(/\W+/g, '-')}.csv`, toCsv(shown))} />
                  <Button label="Add person" variant="primary" onClick={() => setAdding(true)} />
                </HStack>
              ) : null}
            </HStack>
            <TeamTabs canManage />

            {section.data ? (
              <HStack gap={3} wrap="wrap" style={{ width: '100%' }}>
                <Tile label="Working now" value={t.working} sub={`of ${t.due} due in today`} />
                <Tile label="Late" value={t.late.n} sub={t.late.names || 'No one'} />
                <Tile label="On leave" value={t.leave.n} sub={t.leave.names || 'No one'} />
                <Tile label="Practitioners free after 2 pm" value={t.free.n} sub={t.free.names || 'No one'} />
              </HStack>
            ) : null}

            <Card padding={4}>
              <VStack gap={3}>
                <HStack gap={3} align="end" wrap="wrap">
                  <div style={{ flex: '0 1 300px', minWidth: 200 }}><TextInput label="Search people" isLabelHidden placeholder="Search name, phone or email" value={q} onChange={setQ} /></div>
                  <div style={{ width: 170 }}><Selector label="Access" isLabelHidden options={ACCESS_OPTIONS} value={access} onChange={(v) => v && setAccess(v)} /></div>
                  <div style={{ width: 170 }}><Selector label="Today" isLabelHidden options={TODAY_OPTIONS} value={today} onChange={(v) => v && setToday(v)} /></div>
                  <span style={{ flex: '1 1 auto' }} />
                  <Switch label="Show deactivated" value={showInactive} onChange={setShowInactive} />
                </HStack>
                {section.loading && !section.data ? (skeletonLate ? <SkeletonRows /> : null) : section.error ? (
                  <EmptyCard icon="CircleAlert" tone="error" title="The team list did not load" text="Nothing has changed. Bookings and the calendar still work. Try again in a moment." actions={<Button label="Try again" variant="secondary" size="sm" onClick={section.retry} />} />
                ) : (
                  <>
                    {shown.length > 0 ? (
                      <div style={{ overflowX: 'auto' }}>
                        <table style={{ width: '100%', borderCollapse: 'collapse' }}>
                          <thead><tr><th style={th}>Person</th><th style={th} className="hidden sm:table-cell">Access</th><th style={th} className="hidden sm:table-cell">Branch</th><th style={th}>Today</th><th style={th} className="hidden sm:table-cell">Login</th></tr></thead>
                          <tbody>{shown.map((r) => <Row key={personKey(r)} r={r} orgSlug={orgSlug} />)}</tbody>
                        </table>
                      </div>
                    ) : null}
                    {shown.length === 0 && filtered ? <EmptyCard icon="Search" tone="gray" title="No one matches" text="Clear the search or the filters to see everyone." actions={<Button label="Clear filters" variant="secondary" size="sm" onClick={() => { setQ(''); setAccess('all'); setToday('all'); }} />} /> : null}
                    {active.length <= 1 && !filtered ? <EmptyCard icon="User" tone="gray" title={active.length ? 'Only you so far' : 'No one here yet'} text={`The people who work at ${where} will show here.`} actions={!readOnly ? <Button label="Add person" variant="primary" size="sm" onClick={() => setAdding(true)} /> : null} /> : null}
                    {shown.length > 0 ? <Text type="caption" color="secondary">{shown.length} {shown.length === 1 ? 'person' : 'people'} at {where}{showInactive ? '' : ' · deactivated people are hidden'}</Text> : null}
                  </>
                )}
              </VStack>
            </Card>
          </VStack>
        </div>
        {!readOnly ? <AddPersonDrawer isOpen={adding} onClose={() => setAdding(false)} onDone={section.retry} /> : null}
      </ToastViewport>
    </Theme>
  );
}

export default function PeoplePage() {
  const { profile } = useAuth();
  if (!profile) return null;
  return ['manager', 'admin', 'admin_viewer'].includes(profile.role) ? <People /> : <FrontDeskLink />;
}
