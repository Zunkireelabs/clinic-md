import React, { useMemo } from 'react';
import { Link } from 'react-router-dom';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast, ToastViewport } from '@astryxdesign/core/Toast';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { runAction } from '../../services/actions';
import { useHomeData } from './useHomeData';
import SectionState from './components/SectionState';
import ActivityRow from './components/ActivityRow';
import { NeedsCard, WhoActed, SmallButton, useRun, timeOf, clock } from './components/cards';
import './home.css';
import { homeRole, greetingWord, greetingName, countLine, numberLabel, activitySentence, sinceLabel, shortClock } from './homeCopy';

// Banner copy (HomeFrontDeskPaused). AI_OFF is the clinic's own switch, per the lead; the outage reason has no data source yet.
const PAUSE = {
  AI_OFF: { lead: 'Agents are off.', reason: "The clinic's AI switch is off." },
  NO_BUDGET: { lead: 'Agents are paused.', reason: 'No AI budget is set.' },
  BUDGET_USED_UP: { lead: 'Agents are paused.', reason: "This month's AI budget is used up." },
};

function HandoffCard({ item, onChanged }) {
  const p = item.payload; const toast = useToast(); const [busy, run] = useRun();
  const take = () => run(async () => {
    const r = await runAction('conversation.take_over', { conversationId: item.ref.conversation_id });
    if (r.ok) { toast({ message: 'You took over this conversation' }); onChanged(); } else toast({ message: r.error?.message || 'Could not take over', type: 'error' });
  });
  return (
    <NeedsCard
      chips={<>{item.urgent ? <Badge variant="error" label="Urgent" /> : null}<WhoActed kind="agent" label={`${p.agent ? `${p.agent} agent` : 'Agent'} handed off`} />{p.channel ? <Badge variant="neutral" label={p.channel} /> : null}</>}
      time={timeOf(item.created_at)} title={p.patient_name ? `${p.patient_name}${p.reason ? ` · ${p.reason}` : ''}` : (p.reason || 'Conversation needs a person')}
      actions={<><SmallButton label="Take over" isLoading={busy} onClick={take} />{p.patient_phone ? <SmallButton label="Call" href={`tel:${p.patient_phone}`} /> : null}</>}
    >{p.summary ? <Text color="secondary">{p.summary}</Text> : null}</NeedsCard>
  );
}

function ApprovalCard({ item, onChanged }) {
  const p = item.payload; const toast = useToast(); const [busy, run] = useRun();
  const act = (name, inputs, ok) => run(async () => {
    const r = await runAction(name, inputs);
    if (r.ok) { toast({ message: ok }); onChanged(); } else toast({ message: r.error?.message || 'That did not work', type: 'error' });
  });
  return (
    <NeedsCard
      chips={<><WhoActed kind="agent" label={`${p.agent ? `${p.agent} agent` : 'Agent'} drafted`} /></>}
      time={timeOf(item.created_at)} title={p.title || 'A draft needs your approval'}
      actions={<><Button size="sm" label="Approve and send" isLoading={busy} onClick={() => act('approval.approve', { itemId: item.ref.work_item_id }, 'Approved')} />
        <SmallButton label="Reject" isLoading={busy} onClick={() => act('approval.reject', { itemId: item.ref.work_item_id }, 'Rejected')} /></>}
    >{p.summary ? <Text color="secondary">{p.summary}</Text> : null}</NeedsCard>
  );
}

function NotConfirmedCard({ item }) {
  const p = item.payload;
  return (
    <NeedsCard chips={<Badge variant="warning" label="Not confirmed" />} title={`${p.count} booking${p.count === 1 ? '' : 's'} on ${p.date} ${p.count === 1 ? 'has' : 'have'} not replied`}
      actions={<SmallButton label="Review bookings" href="?view=calendar" />}>
      <Text color="secondary">{(p.bookings || []).map((b) => `${b.patient} ${clock(b.time)}`).join(' · ')}</Text>
    </NeedsCard>
  );
}

function GenericCard({ item }) {
  const p = item.payload;
  if (item.kind === 'waiting_for_person') return <NeedsCard chips={<Badge variant="neutral" label="Rule" />} title={`${p.count} conversation${p.count === 1 ? ' is' : 's are'} waiting for a person`} />;
  if (item.kind === 'double_booking') return <NeedsCard chips={<Badge variant="warning" label="Double booking" />} title={`${p.chair} has two bookings at the same time on ${p.date}`} actions={<SmallButton label="Open in calendar" href="?view=calendar" />}><Text color="secondary">{(p.bookings || []).map((b) => `${b.patient} (${b.treatment || 'booking'}) ${clock(b.time)}`).join(' · ')}</Text></NeedsCard>;
  if (item.kind === 'note_to_sign') return <NeedsCard chips={<Badge variant="neutral" label="Note to sign" />} title={`${p.patient_name}${p.treatment ? ` · ${p.treatment}` : ''}`} actions={<SmallButton label="Review and sign" href={`?view=consultation&booking=${item.ref.booking_id}`} />}><Text color="secondary">Draft ready since {timeOf(p.drafted_at)}</Text></NeedsCard>;
  if (item.kind === 'budget') return <NeedsCard chips={<Badge variant="neutral" label="Budget" />} title={`AI budget is ${p.pct}% used with ${p.days_left} days left`}><Text color="secondary">{`NPR ${Number(p.spent).toLocaleString('en-IN')} of NPR ${Number(p.amount).toLocaleString('en-IN')}.`}</Text></NeedsCard>;
  return <NeedsCard chips={<Badge variant="neutral" label={item.kind} />} title={p.title || item.kind} />;
}

const KINDS = { handoff: HandoffCard, approval: ApprovalCard, not_confirmed: NotConfirmedCard };

const SectionHead = ({ title, badge, right }) => (
  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
    <HStack gap={2} align="center"><Heading level={2} type="heading-3">{title}</Heading>{badge}</HStack>
    {right}
  </div>
);

function NeedsYou({ section, onChanged }) {
  const rows = section.data || [];
  return (
    <VStack gap={3}>
      <SectionHead title="Needs you" badge={rows.length > 0 ? <Badge variant="warning" label={String(rows.length)} /> : null} />
      <SectionState section={section} isEmpty={!!section.data && rows.length === 0} errorTitle="Needs you could not load" emptyTitle="Nothing needs you" emptyText="New items will appear here as they come in.">
        <VStack gap={3}>{rows.map((it, i) => { const C = KINDS[it.kind] || GenericCard; return <C key={`${it.kind}-${i}`} item={it} onChanged={onChanged} />; })}</VStack>
      </SectionState>
    </VStack>
  );
}

function TodayRows({ rows }) {
  return (
    <VStack gap={0}>{rows.map((r, i) => (
      <div key={r.booking_id} style={{ display: 'grid', gridTemplateColumns: '44px minmax(0,1fr) auto', gap: 12, alignItems: 'center', padding: '12px 0', borderTop: i ? '1px solid var(--color-border-muted, var(--color-border))' : 'none' }}>
        <Text hasTabularNumbers weight="semibold" style={{ whiteSpace: 'nowrap' }}>{shortClock(r.time)}</Text>
        <VStack gap={0.5}><Text weight="semibold">{r.patient}</Text><Text type="caption" color="secondary">{[r.treatment, r.dentist, r.chair].filter(Boolean).join(' · ')}</Text></VStack>
        <HStack gap={2}>{(r.alerts || []).slice(0, 1).map((a, j) => <Badge key={j} variant={a.severity === 'danger' ? 'error' : 'warning'} label={a.text} />)}<Badge variant={r.status === 'Confirmed' || r.status === 'Completed' ? 'green' : r.status === 'Pending' || r.not_confirmed_flag ? 'orange' : 'neutral'} label={r.not_confirmed_flag ? 'Not confirmed' : r.status} /></HStack>
      </div>))}</VStack>
  );
}

function Today({ section, role }) {
  const d = section.data; const rows = d?.rows || [];
  const empty = d && (role === 'front_desk' || role === 'practitioner') && rows.length === 0;
  return (
    <VStack gap={3}>
      <SectionHead title={role === 'practitioner' ? 'My patients today' : 'Today'} right={<a className="home-link" href="?view=calendar"><Text weight="semibold">Open calendar</Text></a>} />
      <SectionState section={section} isEmpty={empty} errorTitle="Today could not load" emptyTitle="No more patients today" emptyIcon="Moon" emptyTone="gray" emptyText={d ? `${d.seen_today} seen, ${d.no_shows_today} no-show. Tomorrow has ${d.tomorrow_total} bookings, ${d.tomorrow_confirmed} of them confirmed.` : undefined}>
        <Card padding={4}>{d?.view === 'manager' || d?.view === 'owner' ? <Text color="secondary">{d.view === 'manager' ? `${d.tiles?.bookings ?? 0} bookings · ${d.tiles?.confirmed ?? 0} confirmed` : (d.branches || []).map((b) => `${b.name}: ${b.bookings} bookings`).join(' · ')}</Text> : <TodayRows rows={rows} />}</Card>
      </SectionState>
    </VStack>
  );
}

function DoneByAgents({ section, onChanged }) {
  const toast = useToast(); const rows = section.data?.rows || [];
  const undo = async (id) => { const r = await runAction('undo', { actionId: id }); if (r.ok) { toast({ message: 'Undone' }); onChanged(); } else toast({ message: r.error?.message || 'Could not undo', type: 'error' }); };
  return (
    <VStack gap={3}>
      <SectionHead title="Done by agents" right={section.data?.since ? <Text type="caption" color="secondary">{sinceLabel(section.data.since)}</Text> : null} />
      <SectionState section={section} isEmpty={!!section.data && rows.length === 0} errorTitle="Done by agents could not load" emptyTitle={`Nothing new ${sinceLabel(section.data?.since)?.toLowerCase() || 'since you last looked'}`} emptyIcon="Sparkles" emptyTone="agent" skeletonRows={2}>
        <Card padding={4}><VStack gap={3}>{rows.map((r) => { const s = activitySentence(r); return <ActivityRow key={r.action_id} what={s.what} meta={`${s.who} · ${timeOf(r.created_at)}`} onUndo={r.undo_available ? () => undo(r.action_id) : null} />; })}</VStack></Card>
      </SectionState>
    </VStack>
  );
}

export default function HomePage() {
  const { profile } = useAuth();
  const { branchId, branchName, isOverall } = useBranch();
  const role = homeRole(profile?.role);
  const home = useHomeData(branchId);
  const now = useMemo(() => new Date(), []);
  const needsCount = home.needsYou.data ? home.needsYou.data.length : null;
  const line = countLine({ role, now, counts: home.counts.data, needsCount, branchName });
  const num = home.number.data ? numberLabel(role, home.number.data, isOverall) : null;
  const paused = home.status.data?.paused;
  const refreshNeeds = () => { home.needsYou.retry(); home.done.retry(); };
  return (
    <ToastViewport>
      <div className="home-bleed">
      <VStack gap={6}>
        <HStack justify="space-between" align="start" gap={4} wrap="wrap">
          <VStack gap={1}><Heading level={1} type="heading-1">{`${greetingWord(now)}, ${greetingName(profile?.full_name, profile?.role)}`}</Heading><Text color="secondary">{line}</Text></VStack>
          {num ? <VStack gap={0.5} align="end"><Text type="caption" color="secondary">{num.title}</Text><HStack gap={2} align="center"><Heading level={2} type="heading-1" hasTabularNumbers>{num.value}</Heading>{num.delta ? <Badge variant="neutral" label={num.delta} /> : null}</HStack></VStack> : null}
        </HStack>
        {paused ? (
          <div role="status" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 16, padding: '12px 16px', borderRadius: 12, background: 'var(--color-background-yellow)', color: 'var(--color-text-primary)' }}>
            <Text><strong>{PAUSE[paused]?.lead || 'Agents are paused.'}</strong>{` ${PAUSE[paused]?.reason || ''} Reminders on fixed templates still send. Conversations wait for a person.`}</Text>
          </div>
        ) : null}
        <div className="home-columns">
          <NeedsYou section={home.needsYou} onChanged={refreshNeeds} />
          <VStack gap={6}><Today section={home.today} role={role} /><DoneByAgents section={home.done} onChanged={refreshNeeds} /></VStack>
        </div>
      </VStack>
      </div>
    </ToastViewport>
  );
}
