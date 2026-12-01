import React, { useMemo } from 'react';
import { useParams } from 'react-router-dom';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast, ToastViewport } from '@astryxdesign/core/Toast';
import { Theme } from '@astryxdesign/core/theme';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { useOrg } from '../../contexts/OrgContext';
import { runAction } from '../../services/actions';
import { useHomeData } from './useHomeData';
import SectionState, { useAfter } from './components/SectionState';
import { NeedsSkeleton, TodaySkeleton, DoneSkeleton, HeaderLineSkeleton, HeaderNumberSkeleton } from './components/skeletons';
import ActivityRow from './components/ActivityRow';
import ApprovalCard from './components/ApprovalCard';
import AttendanceCard from './components/AttendanceCard';
import SetupChecklist from './components/SetupChecklist';
import AutonomyCard from './components/AutonomyCard';
import { NeedsCard, WhoActed, SmallButton, MainButton, useRun, timeOf } from './components/cards';
import './home.css';
import { homeRole, notConfirmedSub, pausedAtLabel, tomorrowLine, greetingWord, greetingName, countLine, numberLabel, activitySentence, sinceLabel, shortClock, agentLabel, dayWord, reasonLabel, channelLabel, attendanceBadge, dueText, notCheckedIn, teamRowFor } from './homeCopy';

// Banner copy (HomeFrontDeskPaused). AI_OFF is the clinic's own switch, per the lead; the outage reason has no data source yet.
const PAUSE = {
  AI_OFF: { lead: 'Agents are off.', reason: "The clinic's AI switch is off." },
  NO_BUDGET: { lead: 'Agents are paused.', reason: 'No AI budget is set.' },
  BUDGET_USED_UP: { lead: 'Agents are paused.', reason: "This month's AI budget is used up." },
};

// No Open/View conversation button yet: there is no Inbox route. It comes back with the Inbox (CMD-165).
function HandoffCard({ item, onChanged }) {
  const p = item.payload; const toast = useToast(); const [busy, run] = useRun(); const { orgSlug } = useParams();
  const take = () => run(async () => {
    const r = await runAction('conversation.take_over', { conversationId: item.ref.conversation_id });
    if (r.ok) { toast({ body: 'You took over this conversation' }); onChanged(); } else toast({ body: r.error?.message || 'Could not take over', type: 'error' });
  });
  return (
    <NeedsCard
      chips={<>{item.urgent ? <Badge variant="red" label="Urgent" /> : null}<WhoActed kind="agent" label={`${agentLabel(p.agent)} handed off`} />{p.assigned_by_name ? <Badge variant="neutral" label={`Assigned by ${p.assigned_by_name.trim().split(/\s+/)[0]}`} /> : null}{p.channel ? <Text type="caption" color="secondary">{channelLabel(p.channel)}</Text> : null}</>}
      time={timeOf(item.created_at)} title={p.patient_name ? `${p.patient_name}${reasonLabel(p.reason) ? ` · ${reasonLabel(p.reason)}` : ''}` : (reasonLabel(p.reason) || 'Conversation needs a person')}
      actions={<><MainButton label="Take over" isLoading={busy} onClick={take} />{item.ref.customer_id ? <SmallButton label="Open patient" href={`/${orgSlug}/patients/${item.ref.customer_id}`} /> : null}{p.patient_phone ? <SmallButton label="Call" href={`tel:${p.patient_phone}`} /> : null}</>}
    >{p.summary ? <Text color="secondary">{p.summary}</Text> : null}</NeedsCard>
  );
}

function NotConfirmedCard({ item }) {
  const p = item.payload;
  return (
    <NeedsCard chips={<Badge variant="yellow" label="Not confirmed" />} title={`${p.count} booking${p.count === 1 ? '' : 's'} ${dayWord(p.date)} ${p.count === 1 ? 'has' : 'have'} not replied`}
      actions={<MainButton label="Review bookings" href="?view=calendar" />}>
      <Text color="secondary">{(p.bookings || []).map((b) => `${b.patient} ${shortClock(b.time)}`).join(' · ')}</Text>
    </NeedsCard>
  );
}

function GenericCard({ item }) {
  const p = item.payload; const { orgSlug } = useParams();
  if (item.kind === 'waiting_for_person') return <NeedsCard chips={<Badge variant="neutral" label="Rule" />} title={`${p.count} conversation${p.count === 1 ? ' is' : 's are'} waiting for a person`} />;
  if (item.kind === 'double_booking') return <NeedsCard chips={<Badge variant="red" label="Double booking" />} title={`${p.chair} has two bookings at the same time ${dayWord(p.date)}`} actions={<MainButton label="Open in calendar" href="?view=calendar" />}><Text color="secondary">{(p.bookings || []).map((b) => `${b.patient} (${b.treatment || 'booking'}) ${shortClock(b.time)}`).join(' · ')}</Text></NeedsCard>;
  if (item.kind === 'note_to_sign') return <NeedsCard chips={<Badge variant="neutral" label="Note to sign" />} title={`${p.patient_name}${p.treatment ? ` · ${p.treatment}` : ''}`} actions={<MainButton label="Review and sign" href={`/${orgSlug}/bookings/${item.ref.booking_id}/consultation`} />}><Text color="secondary">Draft ready since {timeOf(p.drafted_at)}</Text></NeedsCard>;
  if (item.kind === 'budget') return <NeedsCard chips={<Badge variant="neutral" label="Budget" />} title={`AI budget is ${p.pct}% used with ${p.days_left} days left`}><Text color="secondary">{`NPR ${Number(p.spent).toLocaleString('en-IN')} of NPR ${Number(p.amount).toLocaleString('en-IN')}.`}</Text></NeedsCard>;
  return <NeedsCard chips={<Badge variant="neutral" label={item.kind} />} title={p.title || item.kind} />;
}

const KINDS = { handoff: HandoffCard, approval: ApprovalCard, not_confirmed: NotConfirmedCard, autonomy_suggestion: AutonomyCard };

const SectionHead = ({ title, badge, right }) => (
  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
    <HStack gap={2} align="center"><Heading level={2} type="heading-3">{title}</Heading>{badge}</HStack>
    {right}
  </div>
);

// attention: the manager's attendance cards, built from team_day on the client (CMD-163); they count in the badge like any other card.
function NeedsYou({ section, attention = [], onChanged, onTeamChanged }) {
  const rows = section.data || [];
  return (
    <VStack gap={3}>
      <SectionHead title="Needs you" badge={rows.length + attention.length > 0 ? <Badge variant="yellow" label={String(rows.length + attention.length)} /> : null} />
      <SectionState skeleton={<NeedsSkeleton />} section={section} isEmpty={!!section.data && rows.length === 0 && attention.length === 0} errorTitle="Your notes and hand-offs did not load" errorText="Nothing was lost. Unsigned notes and patient questions are still waiting." emptyTitle="Nothing needs you" emptyText="New items will appear here as they come in.">
        <VStack gap={3}>{rows.map((it, i) => { const C = KINDS[it.kind] || GenericCard; return <C key={`${it.kind}-${i}`} item={it} onChanged={onChanged} />; })}{attention.map((t) => <AttendanceCard key={`att-${t.user_id || t.dentist_id}-${t.branch_id}`} t={t} onChanged={onTeamChanged} />)}</VStack>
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
        <VStack gap={1} align="end">{r.new_patient ? <Badge variant="blue" label="New patient" /> : null}{(r.alerts || []).slice(0, 2).map((a, j) => <Badge key={j} variant={a.severity === 'danger' ? 'error' : 'warning'} label={a.text} />)}<Badge variant={r.not_confirmed_flag || r.status === 'Pending' ? 'yellow' : r.status === 'Confirmed' || r.status === 'Completed' ? 'green' : 'neutral'} label={r.not_confirmed_flag ? 'Not confirmed' : r.status} /></VStack>
      </div>))}</VStack>
  );
}

const ROLE_LABEL = { staff: 'Front desk', manager: 'Manager', admin: 'Owner', admin_viewer: 'Viewer', practitioner: 'Practitioner' };
const npr = (n) => `NPR ${Number(n).toLocaleString('en-IN')}`;
const initialsOf = (name = '') => name.replace(/^Dr\.?\s+/i, '').trim().split(/\s+/).filter(Boolean).map((p) => p[0]).slice(0, 2).join('').toUpperCase();
const rowLine = { display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 12, padding: '12px 0' };
const divider = { borderTop: '1px solid var(--color-border-muted, var(--color-border))' };

function Tile({ label, value, sub }) {
  return (
    <div style={{ background: 'var(--color-background-muted)', borderRadius: 12, padding: '12px 16px' }}>
      <Text type="caption" color="secondary">{label}</Text>
      <div style={{ fontSize: 22, fontWeight: 600, lineHeight: '30px' }}>{value}</div>
      {sub ? <Text type="caption" color="secondary">{sub}</Text> : null}
    </div>
  );
}

// Manager: four number tiles and the people at work today, with the attendance badges from team_day (CMD-163). Parts the data cannot give (walk-ins, "reminded twice", branch hours) are left out.
function TodayManager({ d, team }) {
  const t = d.tiles || {};
  // team_day (028) decides the badge where the person has a schedule or a check-in; with no team row the older attendance status still shows as before
  const att = (m) => { const tr = teamRowFor(team, m); if (tr) { const b = attendanceBadge(tr); return b ? <Badge variant={b.variant} label={b.label} /> : null; } return legacyAtt(m); };
  const legacyAtt = (m) => (m.attendance_status ? <Badge variant={m.attendance_status === 'Checked in' ? 'neutral' : 'orange'} label={m.checked_in_at ? `${m.attendance_status} ${shortClock(String(m.checked_in_at).slice(11, 16))}` : m.attendance_status} /> : null);
  return (
    <Card padding={4}>
      <VStack gap={3}>
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
          <Tile label="Bookings" value={t.bookings} sub={`${t.confirmed} confirmed`} />
          {t.chairs_in_use_pct != null ? <Tile label="Chairs in use" value={`${t.chairs_in_use_pct}%`} sub={t.open_time ? `${t.chairs} chairs, ${shortClock(t.open_time)} to ${shortClock(t.close_time)}` : `${t.chairs} chairs`} /> : null}
          {t.collected != null ? <Tile label="Collected so far" value={npr(t.collected)} sub={`of ${npr(t.expected)} expected`} /> : null}
          <Tile label="Not confirmed" value={t.not_confirmed} sub={notConfirmedSub(t.not_confirmed)} />
        </div>
        <VStack gap={0}>{(d.staff || []).map((m, i) => (
          <div key={m.id} style={{ ...rowLine, ...(i ? divider : {}) }}>
            <HStack gap={3} align="center">
              <span aria-hidden style={{ width: 32, height: 32, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600 }}>{initialsOf(m.name)}</span>
              <VStack gap={0.5}><Text weight="semibold">{m.name}</Text><Text type="caption" color="secondary">{[m.kind === 'dentist' ? `${m.bookings_today} ${m.bookings_today === 1 ? 'booking' : 'bookings'}` : ROLE_LABEL[m.role] || m.role, m.chair, m.kind === 'dentist' ? null : dueText(teamRowFor(team, m))].filter(Boolean).join(' · ')}</Text></VStack>
            </HStack>
            {att(m)}
          </div>))}</VStack>
      </VStack>
    </Card>
  );
}

// Owner: one row per branch; "My patients" follows when the owner has a practitioner profile.
function TodayOwner({ d }) {
  return (
    <Card padding={4}>
      <VStack gap={0}>{(d.branches || []).map((b, i) => (
        <div key={b.branch_id} style={{ ...rowLine, ...(i ? divider : {}) }}>
          <VStack gap={0.5}><Text weight="semibold">{b.name}</Text><Text type="caption" color="secondary">{[`${b.bookings} ${b.bookings === 1 ? 'booking' : 'bookings'}`, `${b.confirmed} confirmed`, b.collected != null ? `${npr(b.collected)} collected so far` : null].filter(Boolean).join(' · ')}</Text></VStack>
          {b.agent_share != null ? <VStack gap={0.5} align="end"><Text weight="semibold" hasTabularNumbers>{`${b.agent_share}%`}</Text><Text type="caption" color="secondary">by agents</Text></VStack> : null}
        </div>))}</VStack>
    </Card>
  );
}

// Owner, new clinic (board HomeOwnerEmpty): while setup is open and no branch has a booking today, the branch rows give way to the board's first-use card.
const noBookingsYet = (d, setupOpen) => !!(setupOpen && d?.view === 'owner' && (d.branches || []).every((b) => !b.bookings) && !(d.my_patients?.rows || []).length);
function Today({ section, role, branchName, setupOpen, team }) {
  const d = section.data; const rows = d?.rows || [];
  const firstUse = noBookingsYet(d, setupOpen);
  const empty = firstUse || (d && (role === 'front_desk' || role === 'practitioner') && rows.length === 0);
  const title = role === 'practitioner' ? 'My patients today' : role === 'manager' && branchName ? `Today at ${branchName}` : 'Today';
  return (
    <VStack gap={3}>
      <SectionHead title={title} right={<a className="home-link" href="?view=calendar"><Text weight="semibold">{role === 'practitioner' ? 'Open my column' : 'Open calendar'}</Text></a>} />
      <SectionState skeleton={<TodaySkeleton />} section={section} isEmpty={empty} errorTitle="Today's schedule did not load" errorText="Your bookings are safe. This is a connection problem on our side." errorExtra={<Button size="sm" variant="ghost" label="Open calendar" href="?view=calendar" />} emptyTitle={firstUse ? 'No bookings yet' : 'No more patients today'} emptyIcon={firstUse ? 'Calendar' : 'Moon'} emptyTone="gray" emptyActions={firstUse ? <MainButton label="New booking" href="?view=calendar" /> : undefined} emptyText={firstUse ? 'Bookings made by your team, online or by agents will appear here.' : d && role === 'practitioner' && tomorrowLine(d.tomorrow_total, d.tomorrow_first) ? tomorrowLine(d.tomorrow_total, d.tomorrow_first) : d ? `${d.seen_today} seen, ${d.no_shows_today} no-show. Tomorrow has ${d.tomorrow_total} bookings, ${d.tomorrow_confirmed} of them confirmed.` : undefined}>
        {d?.view === 'manager' ? <TodayManager d={d} team={team} /> : d?.view === 'owner' ? <TodayOwner d={d} /> : <Card padding={4}><TodayRows rows={rows} /></Card>}
      </SectionState>
      {d?.view === 'owner' && d.my_patients ? (
        <VStack gap={3}>
          <SectionHead title="My patients" badge={<Text type="caption" color="secondary">{`next ${d.my_patients.rows.length} of ${d.my_patients.total}`}</Text>} right={<a className="home-link" href="?view=calendar"><Text weight="semibold">Open my column</Text></a>} />
          <Card padding={4}><TodayRows rows={d.my_patients.rows} /></Card>
        </VStack>
      ) : null}
    </VStack>
  );
}

function DoneByAgents({ section, onChanged, agentsNotOn, pausedSince, showAll }) {
  const toast = useToast(); const { orgSlug } = useParams(); const rows = section.data?.rows || [];
  const undo = async (id) => { const r = await runAction('undo', { actionId: id }); if (r.ok) { toast({ body: 'Undone' }); onChanged(); } else toast({ body: r.error?.message || 'Could not undo', type: 'error' }); };
  return (
    <VStack gap={3}>
      <SectionHead title="Done by agents" right={pausedSince ? <Text type="caption" color="secondary">{pausedAtLabel(pausedSince)}</Text> : section.data?.since ? <Text type="caption" color="secondary">{sinceLabel(section.data.since)}</Text> : null} />
      <SectionState skeleton={<DoneSkeleton />} section={section} isEmpty={!!section.data && rows.length === 0} errorTitle="Agent activity did not load" errorText="Agents are still working. Only this list is affected." emptyTitle={agentsNotOn ? 'Agents are not on yet' : `Nothing new ${sinceLabel(section.data?.since)?.toLowerCase() || 'since you last looked'}`} emptyText={agentsNotOn ? 'They start with the last setup step, once a channel is connected.' : undefined} emptyIcon="Sparkles" emptyTone="agent" skeletonRows={2}>
        <Card padding={4}><VStack gap={0}>{rows.map((r, i) => { const s = activitySentence(r); return <ActivityRow key={r.action_id} first={i === 0} what={s.what} meta={`${s.who} · ${timeOf(r.created_at)}`} onUndo={r.undo_available ? () => undo(r.action_id) : null} />; })}</VStack></Card>
      </SectionState>
      {showAll ? <a className="home-link" href={`/${orgSlug}/agents/activity`}><Text weight="semibold">See all agent activity</Text></a> : null}
    </VStack>
  );
}

// Owner only. Own loading and error (a failing Setup never takes Home down); gone once every step is done, so Needs you has the column to itself again.
function Setup({ section, orgName, canAct, onChanged }) {
  if (section.data && section.data.done >= section.data.total) return null;
  return (
    <SectionState section={section} errorTitle="Setup steps did not load" errorText="Nothing was lost. Your clinic works as before.">
      {section.data ? <SetupChecklist setup={section.data} orgName={orgName} canAct={canAct} onChanged={onChanged} /> : null}
    </SectionState>
  );
}

export default function HomePage() {
  const { profile } = useAuth();
  const { branchId, branchName, isOverall } = useBranch();
  const { orgName } = useOrg();
  const role = homeRole(profile?.role);
  const home = useHomeData(branchId, role === 'owner', role === 'manager');
  const now = useMemo(() => new Date(), []);
  const attention = role === 'manager' ? notCheckedIn(home.team.data) : []; // a failed team_day only drops these cards and the badges, never another section
  const needsCount = home.needsYou.data ? home.needsYou.data.length + attention.length : null;
  const line = countLine({ role, now, counts: home.counts.data, needsCount, branchName });
  const num = home.number.data ? numberLabel(role, home.number.data, isOverall) : null;
  const paused = home.status.data?.paused;
  const lateHeader = useAfter(300, home.counts.loading || home.needsYou.loading || home.number.loading);
  const setupOpen = !!home.setup.data && home.setup.data.done < home.setup.data.total;
  const agentsNotOn = setupOpen && home.setup.data.steps.some((s) => s.key === 'reminders' && !s.done);
  // Needs you comes first when it has items; with nothing to show the Setup card takes its place (board: new clinic). Loading or failing, Needs you stays.
  const hideNeeds = setupOpen && !!home.needsYou.data && home.needsYou.data.length === 0 && attention.length === 0 && !home.needsYou.error;
  const refreshSetup = () => { home.setup.retry(); home.status.retry(); home.done.retry(); };
  const refreshNeeds = () => { home.needsYou.retry(); home.done.retry(); };
  const refreshTeam = () => { home.team.retry(); home.today.retry(); };
  return (
    // shortcut: the content area's .app-tokens (tailwind.css) re-asserts the app's colours over Astryx's; every new Astryx page inside it needs this same Theme wrapper, until the colliding names are renamed (CMD-149 follow-up).
    <Theme theme={clinicTheme} mode="light">
    <ToastViewport>
      <div className="home-bleed">
      <VStack gap={6}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', gap: 16, flexWrap: 'wrap' }}>
          <VStack gap={1}><Heading level={1} type="heading-1">{`${greetingWord(now)}, ${greetingName(profile?.full_name, profile?.role)}`}</Heading>{(home.counts.loading || home.needsYou.loading) && lateHeader ? <HeaderLineSkeleton /> : <Text color="secondary">{line}</Text>}</VStack>
          {home.number.loading && lateHeader ? <HeaderNumberSkeleton /> : null}
          {num ? <VStack gap={0.5} align="end"><Text type="caption" color="secondary">{num.title}</Text><HStack gap={2} align="center"><Heading level={2} type="heading-1" hasTabularNumbers>{num.value}</Heading>{num.delta ? <Badge variant="neutral" label={num.delta} /> : null}</HStack></VStack> : null}
        </div>
        {paused ? (
          <div role="status" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 16, padding: '12px 16px', borderRadius: 12, background: 'var(--color-background-yellow)', color: 'var(--color-text-primary)' }}>
            <Text><strong>{PAUSE[paused]?.lead || 'Agents are paused.'}</strong>{` ${PAUSE[paused]?.reason || ''} Reminders on fixed templates still send. Conversations wait for a person.`}</Text>
          </div>
        ) : null}
        <div className="home-columns">
          <VStack gap={6}>
            {hideNeeds ? null : <NeedsYou section={home.needsYou} attention={attention} onChanged={refreshNeeds} onTeamChanged={refreshTeam} />}
            {role === 'owner' ? <Setup section={home.setup} orgName={orgName} canAct={profile?.role === 'admin'} onChanged={refreshSetup} /> : null}
          </VStack>
          <VStack gap={6}><Today section={home.today} role={role} branchName={branchName} setupOpen={setupOpen} team={home.team.data} /><DoneByAgents section={home.done} onChanged={refreshNeeds} agentsNotOn={agentsNotOn} pausedSince={paused ? home.status.data?.since : null} showAll={role !== 'practitioner'} /></VStack>
        </div>
      </VStack>
      </div>
    </ToastViewport>
    </Theme>
  );
}
