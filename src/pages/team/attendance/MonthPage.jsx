import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { Theme } from '@astryxdesign/core/theme';
import { ToastViewport } from '@astryxdesign/core/Toast';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../../contexts/AuthContext';
import { useBranch } from '../../../contexts/BranchContext';
import { OVERALL_BRANCH_ID } from '../../../services/api';
import { getTeamMonth } from '../../../services/teamApi';
import SectionState from '../../home/components/SectionState';
import TeamTabs from '../TeamTabs';
import { useLeaveSection } from '../leave/useLeaveData';
import { WEEKDAYS, initials, weekdayOf } from '../teamCopy';
import ViewToggle from './ViewToggle';
import { monthCell, monthDays, monthRange, monthTitle, shiftMonth, todayKathmandu, workingDaysSoFar } from './attendanceCopy';
import '../../home/home.css';

// Team > Attendance, Month (CMD-196; board TeamAttMonth). One letter per person per day, read-only, from team_month (the same state team_day gives for that day).
// The Gregorian calendar month for now: the Nepali month on the board waits for a converter (CMD-193).
const TONES = {
  present: { background: '#bce0bb', color: '#00490b' }, late: { background: '#fae19e', color: '#4b3900' }, leave: { background: '#e2e2e2', color: '#1b1b1b' },
  sick: { background: '#cfe0f7', color: '#0b3566' }, absent: { background: '#f5c6c6', color: '#6b0b0b' }, off: { background: 'transparent', color: 'var(--color-text-secondary)' },
};
const COL = 30;
const cellBox = { width: COL, height: 26, display: 'inline-flex', alignItems: 'center', justifyContent: 'center', borderRadius: 6, fontSize: 12, fontWeight: 600, position: 'relative' };

function Cell({ c, today }) {
  const v = monthCell(c, today);
  if (!v) return <span style={{ ...cellBox }} aria-hidden />;
  return (
    <span style={{ ...cellBox, ...TONES[v.tone] }} role="img" aria-label={v.late ? 'Present, late' : { P: 'Present', L: 'Leave', S: 'Sick leave', A: 'Absent', '·': 'Day off' }[v.text]}>
      {v.text}{v.late ? <span aria-hidden style={{ position: 'absolute', top: 2, right: 3, width: 5, height: 5, borderRadius: 999, background: '#4b3900' }} /> : null}
    </span>
  );
}

// Person column stays put while the days scroll; opaque so the day cells slide under it.
const sticky = { position: 'sticky', left: 0, zIndex: 2, background: '#fff' };

export default function MonthPage() {
  const { orgSlug } = useParams();
  const navigate = useNavigate();
  const { profile } = useAuth();
  const { branchId, branchName, branches, isOverall } = useBranch();
  const role = profile?.role;
  const canSee = role === 'manager' || role === 'admin' || role === 'admin_viewer';
  const today = todayKathmandu();
  const [from, setFrom] = useState(monthRange(today).from);
  const { to } = monthRange(from);
  const sec = useLeaveSection(() => getTeamMonth(branchId, from, to), [branchId, from]);
  useEffect(() => { if (profile && !canSee) navigate(`/${orgSlug}/team/me`, { replace: true }); }, [profile, canSee, navigate, orgSlug]);

  const days = useMemo(() => monthDays(from, to), [from, to]);
  const nameOf = useMemo(() => { const m = new Map((branches || []).filter((b) => b.id && b.id !== OVERALL_BRANCH_ID).map((b) => [b.id, b.name])); return (id) => m.get(id) || ''; }, [branches]);
  const people = useMemo(() => {
    const by = new Map();
    for (const r of sec.data || []) {
      const key = `${r.user_id || r.dentist_id}|${r.branch_id}`;
      if (!by.has(key)) by.set(key, { key, name: r.name, branchId: r.branch_id, cells: new Map() });
      by.get(key).cells.set(r.day, r);
    }
    return [...by.values()];
  }, [sec.data]);
  // Open with today's column in view (sticky Person column is min(220px, 40vw)); other months start at day 1.
  const scroller = useRef(null);
  useEffect(() => {
    const el = scroller.current; if (!el) return;
    const i = days.indexOf(today);
    el.scrollLeft = i < 0 ? 0 : Math.max(0, i * (COL + 2) - (el.clientWidth - Math.min(220, window.innerWidth * 0.4) - COL) / 2);
  }, [days, today, sec.data]);
  const scope = isOverall ? 'All branches' : branchName || 'this branch';
  const grid = { display: 'grid', gridTemplateColumns: `min(220px, 40vw) repeat(${days.length}, ${COL}px)`, columnGap: 2, alignItems: 'center' };

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <VStack gap={0}>
              <Heading level={1}>Team</Heading>
              <Text color="secondary">{scope} · attendance by month</Text>
            </VStack>
            <TeamTabs canManage={canSee} />
            <Card padding={4}>
              <VStack gap={3}>
                <HStack gap={2} align="center" wrap="wrap">
                  <Button size="sm" variant="ghost" label="Previous month" onClick={() => setFrom(shiftMonth(from, -1))} />
                  <Button size="sm" variant="ghost" label="Next month" isDisabled={from >= monthRange(today).from} onClick={() => setFrom(shiftMonth(from, 1))} />
                  <Text weight="semibold">{monthTitle(from)}</Text>
                  {from !== monthRange(today).from ? <Button size="sm" variant="ghost" label="This month" onClick={() => setFrom(monthRange(today).from)} /> : null}
                  <span style={{ flex: 1 }} />
                  <ViewToggle />
                </HStack>
                <SectionState section={sec} isEmpty={people.length === 0} errorTitle="Attendance did not load" errorText="Nothing was lost. This is a connection problem on our side." emptyTitle="Nothing to show for this month"
                  emptyText="People show here when they have a shift, a check-in or leave in the month." emptyIcon="Users" emptyTone="gray" skeletonRows={4}>
                  <div ref={scroller} style={{ overflowX: 'auto' }}>
                    <div role="table" aria-label={`Attendance, ${monthTitle(from)}`} style={{ minWidth: 'max-content' }}>
                      <div role="row" style={grid}>
                        <div role="columnheader" style={{ ...sticky, fontSize: 12, fontWeight: 600, color: 'var(--color-text-secondary)', padding: '6px 8px' }}>Person</div>
                        {days.map((d) => (
                          <div key={d} role="columnheader" style={{ textAlign: 'center', fontSize: 11, lineHeight: 1.2, color: 'var(--color-text-secondary)', fontWeight: d === today ? 700 : 400 }}>
                            <div>{WEEKDAYS[weekdayOf(d)][0]}</div><div>{Number(d.slice(8))}</div>
                          </div>
                        ))}
                      </div>
                      {people.map((p) => (
                        <div role="row" key={p.key} style={{ ...grid, borderTop: '1px solid var(--color-border)', padding: '4px 0' }}>
                          <div role="rowheader" style={{ ...sticky, display: 'flex', gap: 8, alignItems: 'center', minWidth: 0, padding: '0 8px' }}>
                            <span aria-hidden style={{ flex: '0 0 28px', height: 28, borderRadius: 999, background: 'var(--color-border)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600, fontSize: 12 }}>{initials(p.name)}</span>
                            <span style={{ minWidth: 0 }}>
                              <span style={{ display: 'block', fontWeight: 600, fontSize: 13, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{p.name}</span>
                              {isOverall && nameOf(p.branchId) ? <span style={{ display: 'block', fontSize: 11, color: 'var(--color-text-secondary)' }}>{nameOf(p.branchId)}</span> : null}
                            </span>
                          </div>
                          {days.map((d) => <div key={d} role="cell" style={{ display: 'flex', justifyContent: 'center' }}><Cell c={p.cells.get(d)} today={today} /></div>)}
                        </div>
                      ))}
                    </div>
                  </div>
                  <Text type="caption" color="secondary">P present (a dot: late) · L leave · S sick · A absent · · day off. {monthTitle(from)}{from === monthRange(today).from ? ' so far' : ''}: {workingDaysSoFar(sec.data, today > to ? to : today)} working days.</Text>
                </SectionState>
              </VStack>
            </Card>
          </VStack>
        </div>
      </ToastViewport>
    </Theme>
  );
}
