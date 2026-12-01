import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast, ToastViewport } from '@astryxdesign/core/Toast';
import { Theme } from '@astryxdesign/core/theme';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../../contexts/AuthContext';
import { useBranch } from '../../../contexts/BranchContext';
import { runAction } from '../../../services/actions';
import { getTeamWeek } from '../../../services/teamApi';
import { OVERALL_BRANCH_ID } from '../../../services/api';
import { EmptyCard } from '../../home/components/SectionState';
import TeamTabs from '../TeamTabs';
import WeekScroller from '../WeekScroller';
import PatternDrawer from './PatternDrawer';
import DayDrawer from './DayDrawer';
import { addDays, cellView, dayLabel, groupWeek, initials, weekLabel, weekStart } from '../teamCopy';
import '../../home/home.css';

// Team -> Schedule (boards TeamSchedWeek / TeamSchedPattern / TeamSchedOneOff). Managers and the owner edit; admin_viewer reads.
// The "Needs a look" card (board) and the chairs row are NOT here: own tickets. Leave cells come with the Leave ticket (CMD-191).
const todayKathmandu = () => new Date(Date.now() + (5 * 60 + 45) * 60000).toISOString().slice(0, 10);
const TONES = {
  pattern: { background: 'var(--color-background-muted)', border: '1px solid var(--color-border)' },
  changed: { background: 'var(--color-border)', border: '1px solid var(--color-border)' },
  'off-changed': { background: 'transparent', border: '1px dashed var(--color-border)' },
  off: { background: 'transparent', border: '1px dashed var(--color-border)', color: 'var(--color-text-secondary)' },
};
const GRID = { display: 'grid', gridTemplateColumns: '200px repeat(7, minmax(104px, 1fr))', columnGap: 6, alignItems: 'center' };

export function PersonCell({ p, onClick }) {
  const inner = (
    <>
      <span aria-hidden style={{ width: 28, height: 28, borderRadius: 999, background: 'var(--color-border)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600, fontSize: 12, flex: '0 0 28px' }}>{initials(p.name)}</span>
      <span style={{ minWidth: 0, textAlign: 'left' }}><span style={{ display: 'block', fontWeight: 600, fontSize: 13, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{p.name}</span><span style={{ display: 'block', fontSize: 11, color: 'var(--color-text-secondary)' }}>{p.label}</span></span>
    </>
  );
  const base = { display: 'flex', gap: 8, alignItems: 'center', padding: '4px 0', minWidth: 0, position: 'sticky', left: 0, zIndex: 1, background: 'var(--color-surface, #fff)' };
  return onClick ? <button type="button" onClick={onClick} aria-label={`Weekly hours for ${p.name}`} style={{ ...base, border: 0, background: 'transparent', font: 'inherit', color: 'inherit', cursor: 'pointer' }}>{inner}</button> : <div style={base}>{inner}</div>;
}

export function Cell({ c, label, onClick, past }) {
  const v = cellView(c);
  const style = { ...TONES[v.tone], padding: '6px 8px', borderRadius: 8, fontSize: 12, fontWeight: 500, whiteSpace: 'nowrap', overflow: 'hidden', width: '100%', boxSizing: 'border-box', font: 'inherit', textAlign: 'left', color: v.tone === 'off' ? 'var(--color-text-secondary)' : 'inherit' };
  const body = <>{v.text}{v.sub ? <div style={{ fontSize: 11, opacity: 0.8 }}>{v.sub}</div> : null}</>;
  return <div style={{ padding: '4px 0', opacity: past ? 0.5 : 1 }}>{onClick ? <button type="button" aria-label={label} onClick={onClick} style={{ ...style, cursor: 'pointer' }}>{body}</button> : <div style={style}>{body}</div>}</div>;
}

export default function SchedulePage() {
  const { orgSlug } = useParams();
  const navigate = useNavigate();
  const { profile } = useAuth();
  const { branchId, branches, isOverall } = useBranch();
  const toast = useToast();
  const role = profile?.role;
  const canEdit = role === 'manager' || role === 'admin';
  const canSee = canEdit || role === 'admin_viewer';
  const today = todayKathmandu();
  const real = useMemo(() => (branches || []).filter((b) => b.id && b.id !== OVERALL_BRANCH_ID), [branches]);
  const [branch, setBranch] = useState(null);
  const effBranch = branch || (!isOverall && branchId) || real[0]?.id || null;
  const branchName = real.find((b) => b.id === effBranch)?.name || profile?.branches?.name || 'this branch';
  const [start, setStart] = useState(weekStart(today));
  const [state, setState] = useState({ rows: null, error: null });
  const [pattern, setPattern] = useState(null); // person
  const [day, setDay] = useState(null); // { person, day, cell }
  const [busy, setBusy] = useState(false);

  useEffect(() => { if (profile && !canSee) navigate(`/${orgSlug}/team/me`, { replace: true }); }, [profile, canSee, navigate, orgSlug]);

  const load = useCallback(async () => {
    if (!effBranch) return;
    setState((s) => ({ ...s, error: null }));
    const { data, error } = await getTeamWeek(effBranch, start);
    setState(error ? { rows: null, error } : { rows: data, error: null });
  }, [effBranch, start]);
  useEffect(() => { setState({ rows: null, error: null }); load(); }, [load]);

  const people = useMemo(() => groupWeek(state.rows).filter((p) => p.branchId === effBranch), [state.rows, effBranch]);
  const days = Array.from({ length: 7 }, (_, i) => addDays(start, i));
  const saved = (msg) => { setPattern(null); setDay(null); toast({ body: msg }); load(); };
  const copyLast = async () => {
    setBusy(true); const r = await runAction('team.copy_week', { branchId: effBranch, week: start }); setBusy(false);
    if (r.ok) { toast({ body: r.data?.written ? `Copied last week: ${r.data.written} change${r.data.written === 1 ? '' : 's'}` : 'This week already matches last week' }); load(); }
    else toast({ body: r.error?.message || 'Could not copy last week', type: 'error' });
  };

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <header>
              <VStack gap={1}>
                <Heading level={1} type="heading-1">Team</Heading>
                <Text color="secondary">{`${branchName} · shifts and who is in${canEdit ? '' : ' · you can view, not change'}`}</Text>
              </VStack>
            </header>
            <TeamTabs canManage={canSee} />
            {state.error ? (
              <EmptyCard icon="CircleAlert" tone="error" title="The schedule did not load" text={state.error.code === '42501' ? 'That branch is outside your access.' : 'Nothing has changed. Bookings and the calendar still work. Try again in a moment.'}
                actions={<Button size="sm" variant="secondary" label="Try again" onClick={load} />} />
            ) : (
              <Card padding={4}>
                <VStack gap={3}>
                  <HStack gap={2} align="center" wrap="wrap">
                    <Button size="sm" variant="ghost" label="Previous week" onClick={() => setStart(addDays(start, -7))} />
                    <Button size="sm" variant="ghost" label="Next week" onClick={() => setStart(addDays(start, 7))} />
                    <Text weight="semibold">{weekLabel(start)}</Text>
                    {start !== weekStart(today) ? <Button size="sm" variant="ghost" label="This week" onClick={() => setStart(weekStart(today))} /> : null}
                    <span style={{ flex: 1 }} />
                    {real.length > 1 ? (
                      <select aria-label="Branch" value={effBranch || ''} onChange={(e) => setBranch(e.target.value)} style={{ height: 32, borderRadius: 10, border: '1px solid var(--color-border)', background: 'var(--color-background)', padding: '0 10px', font: 'inherit', fontSize: 13 }}>
                        {real.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                      </select>) : null}
                    {canEdit ? <Button size="sm" variant="secondary" label="Copy last week" isLoading={busy} isDisabled={addDays(start, 6) < today} onClick={copyLast} /> : null}
                  </HStack>
                  {!state.rows ? (
                    <VStack gap={2} aria-busy="true">{Array.from({ length: 6 }, (_, i) => <Skeleton key={i} height={40} index={i} />)}</VStack>
                  ) : people.length === 0 ? (
                    <EmptyCard icon="Users" title="No one is scheduled here yet" text="Add the people who work at this branch in Team, then set their weekly hours here." />
                  ) : (
                    <WeekScroller weekKey={start}><div role="table" aria-label={`Schedule, ${weekLabel(start)}`} style={{ minWidth: 'max-content' }}>
                      <div role="row" style={GRID}>
                        <div />
                        {days.map((d) => <div key={d} role="columnheader" data-today={d === today ? '' : undefined} style={{ padding: '6px 8px', fontSize: 12, color: d === today ? undefined : 'var(--color-text-secondary)', fontWeight: d === today ? 700 : 400 }}>{dayLabel(d)}{d === today ? ' · today' : ''}</div>)}
                      </div>
                      {people.map((p) => (
                        <div role="row" key={p.key} style={GRID}>
                          <PersonCell p={p} onClick={canEdit ? () => setPattern(p) : undefined} />
                          {p.cells.map((c) => (
                            <Cell key={c.day} c={c} past={c.day < today} label={`${p.name}, ${dayLabel(c.day)}: change`} onClick={canEdit && c.day >= today ? () => setDay({ person: p, day: c.day, cell: c }) : undefined} />
                          ))}
                        </div>
                      ))}
                    </div></WeekScroller>
                  )}
                  <HStack gap={4} wrap="wrap">
                    {[['pattern', 'Weekly pattern'], ['changed', 'Changed for this day']].map(([t, l]) => (
                      <HStack key={t} gap={2} align="center"><span aria-hidden style={{ ...TONES[t], width: 14, height: 14, borderRadius: 4, display: 'inline-block' }} /><Text type="caption" color="secondary">{l}</Text></HStack>))}
                  </HStack>
                  <Text type="caption" color="secondary">Patients can only be booked inside a practitioner&apos;s shift. The booking agent uses the same hours.</Text>
                </VStack>
              </Card>
            )}
          </VStack>
          {pattern ? <PatternDrawer person={pattern} branchName={branchName} today={today} onClose={() => setPattern(null)} onSaved={saved} /> : null}
          {day ? <DayDrawer person={day.person} day={day.day} cell={day.cell} branchName={branchName} onClose={() => setDay(null)} onSaved={saved} /> : null}
        </div>
      </ToastViewport>
    </Theme>
  );
}
