import React, { Suspense, useEffect, useMemo, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { ToastViewport } from '@astryxdesign/core/Toast';
import { Theme } from '@astryxdesign/core/theme';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../contexts/AuthContext';
import { getTeamWeek } from '../../services/teamApi';
import { EmptyCard } from '../home/components/SectionState';
import { Cell, PersonCell } from './schedule/SchedulePage';
import WeekScroller from './WeekScroller';
import WeekNav from './WeekNav';
import { MyLeaveCard } from './optionalLeave';
import { addDays, clock12, dayLabel, groupWeek, longDay, weekLabel, weekStart } from './teamCopy';
import '../home/home.css';

// My work -> Schedule (board TeamSchedMine): read only. "Ask for a change" is NOT here (needs a request table and a Home card: follow-up).
// Below the week: the next 4 weeks' changes, then B's MyLeaveCard (CMD-191) when its file exists.
const todayKathmandu = () => new Date(Date.now() + (5 * 60 + 45) * 60000).toISOString().slice(0, 10);
const GRID = { display: 'grid', gridTemplateColumns: 'var(--person-col, 200px) repeat(7, minmax(104px, 1fr))', columnGap: 6, alignItems: 'center' };

export default function MyWorkPage() {
  const { profile } = useAuth();
  const { orgSlug } = useParams();
  const today = todayKathmandu();
  const [start, setStart] = useState(weekStart(today));
  const [state, setState] = useState({ weeks: null, error: null });

  useEffect(() => {
    let live = true;
    setState({ weeks: null, error: null });
    (async () => {
      const results = await Promise.all([0, 1, 2, 3].map((i) => getTeamWeek(null, addDays(start, 7 * i))));
      if (!live) return;
      const failed = results.find((r) => r.error);
      setState(failed ? { weeks: null, error: failed.error } : { weeks: results.map((r) => r.data), error: null });
    })();
    return () => { live = false; };
  }, [start]);

  const mine = useMemo(() => (state.weeks || []).map((rows) => groupWeek((rows || []).filter((r) => r.is_me))), [state.weeks]);
  const me = mine[0]?.[0];
  const changes = useMemo(() => mine.flat().flatMap((p) => p.cells.filter((c) => c.source === 'override' && c.day >= today).map((c) => ({ ...c, branchId: p.branchId }))).sort((a, b) => a.day.localeCompare(b.day)), [mine, today]);
  const days = Array.from({ length: 7 }, (_, i) => addDays(start, i));

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <header>
              <VStack gap={1}>
                <Heading level={1} type="heading-1">My work</Heading>
                <Text color="secondary">{profile?.full_name || ''}</Text>
              </VStack>
            </header>
            {state.error ? (
              <EmptyCard icon="CircleAlert" tone="error" title="Your schedule did not load" text="Nothing has changed. Try again in a moment." actions={<Button size="sm" variant="secondary" label="Try again" onClick={() => setStart((s) => s)} />} />
            ) : !state.weeks ? (
              <Card padding={4}><VStack gap={2} aria-busy="true"><Skeleton height={40} /><Skeleton height={40} /></VStack></Card>
            ) : !me ? (
              <EmptyCard icon="Calendar" title="No hours set yet" text="Your manager sets your hours. They will show here once they do." />
            ) : (
              <>
                <Card padding={4}>
                  <VStack gap={3}>
                    <HStack gap={2} align="center">
                      <WeekNav onPrev={() => setStart(addDays(start, -7))} onNext={() => setStart(addDays(start, 7))} />
                      <Text weight="semibold">{weekLabel(start)}</Text>
                    </HStack>
                    <WeekScroller weekKey={start}><div role="table" aria-label={`My schedule, ${weekLabel(start)}`} style={{ minWidth: 'max-content' }}>
                      <div role="row" style={GRID}><div />{days.map((d) => <div key={d} role="columnheader" data-today={d === today ? '' : undefined} style={{ padding: '6px 8px', fontSize: 12, fontWeight: d === today ? 700 : 400, color: d === today ? undefined : 'var(--color-text-secondary)' }}>{dayLabel(d)}{d === today ? ' · today' : ''}</div>)}</div>
                      <div role="row" style={GRID}><PersonCell p={me} />{me.cells.map((c) => <Cell key={c.day} c={c} />)}</div>
                    </div></WeekScroller>
                    {profile?.role === 'admin_viewer' ? null : profile?.role === 'admin'
                      ? <Text type="caption" color="secondary">You set your hours in <Link to={`/${orgSlug}/team/schedule`}>Schedule</Link>.</Text>
                      : <Text type="caption" color="secondary">Your manager sets your hours.</Text>}
                  </VStack>
                </Card>
                <Card padding={4}>
                  <VStack gap={2}>
                    <h2 className="home-card-title">Next 4 weeks</h2>
                    {changes.length === 0 ? <Text color="secondary">No changes to your usual hours.</Text> : changes.map((c) => (
                      <HStack key={`${c.day}`} gap={3} align="center" style={{ padding: '8px 0', borderTop: '1px solid var(--color-border)' }}>
                        <span style={{ flex: '0 0 160px' }}><Text>{longDay(c.day).replace(/ \d{4}$/, '')}</Text></span>
                        <span style={{ flex: 1 }}><Text color="secondary">{c.start ? `${clock12(c.start)} – ${clock12(c.end)}${c.kind === 'extra' ? ' · extra day' : ''}` : 'Day off'}</Text></span>
                        <Badge variant="neutral" label="Changed" />
                      </HStack>))}
                  </VStack>
                </Card>
              </>
            )}
            {MyLeaveCard ? <Suspense fallback={null}><MyLeaveCard /></Suspense> : null}
          </VStack>
        </div>
      </ToastViewport>
    </Theme>
  );
}
