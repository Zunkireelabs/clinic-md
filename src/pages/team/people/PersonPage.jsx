import React, { useMemo, useState } from 'react';
import { Link, NavLink, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { Theme } from '@astryxdesign/core/theme';
import { ToastViewport, useToast } from '@astryxdesign/core/Toast';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../../contexts/AuthContext';
import { EmptyCard } from '../../home/components/SectionState';
import { useLeaveSection } from '../leave/useLeaveData';
import { leaveBalances } from '../leave/leaveApi';
import { ofText } from '../leave/leaveCopy';
import { getTeamPeople, getTeamWeek } from '../../../services/teamApi';
import { runAction } from '../../../services/actions';
import { addDays, dayLabel, longDay, shortRange, weekStart } from '../teamCopy';
import { FrontDeskLink } from './PeoplePage';
import EditProfileDrawer from './EditProfileDrawer';
import DeactivateDialog from './DeactivateDialog';
import ResetPinDialog from './ResetPinDialog';
import { accessLabel, actionError, initials, loginChip, parsePersonKey, subLine, todayChip } from './peopleCopy';
import '../../home/home.css';

// Team > Person (CMD-195; boards TeamPersonOwner, TeamPersonManager, TeamPersonReadOnly, TeamDeactivate, TeamPin). Cut on purpose (lead): Attendance and Pay (CMD-196 / 197), Performance,
// Message, NMC number, treatments, login email and "last in" (no data yet), change access and branches (a later ticket with the invites).
const todayISO = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const dot = { width: 56, height: 56, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 18, fontWeight: 600, flex: 'none' };
const Chip = ({ chip }) => (chip.tone ? <Badge variant={chip.tone} label={chip.text} /> : <Text color="secondary">{chip.text}</Text>);

function Row({ k, children }) {
  return (
    <HStack gap={3} align="center" style={{ padding: '8px 0', borderTop: '1px solid var(--color-border)', width: '100%' }}>
      <span style={{ flex: '0 0 120px' }}><Text color="secondary">{k}</Text></span>
      <span style={{ flex: '1 1 auto', minWidth: 0 }}>{children}</span>
    </HStack>
  );
}

function WeekMini({ rows }) {
  const start = weekStart(todayISO());
  const days = Array.from({ length: 7 }, (_, i) => addDays(start, i));
  const by = new Map(rows.map((r) => [String(r.day).slice(0, 10), r]));
  return (
    <HStack gap={2} style={{ width: '100%' }}>
      {days.map((d) => {
        const r = by.get(d);
        const v = r?.shift_start ? shortRange(r.shift_start, r.shift_end) : 'Off';
        return (
          <div key={d} style={{ flex: '1 1 0', minWidth: 0, padding: 8, borderRadius: 8, border: '1px solid var(--color-border)', background: r?.shift_start ? 'var(--color-background-muted)' : 'transparent' }}>
            <div style={{ fontSize: 12, color: 'var(--color-text-secondary)' }}>{dayLabel(d)}</div>
            <div style={{ fontSize: 12, fontWeight: 500, whiteSpace: 'nowrap' }}>{v}</div>
          </div>
        );
      })}
    </HStack>
  );
}

function Person({ ids }) {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const toast = useToast();
  const people = useLeaveSection(() => getTeamPeople(null), []);
  const person = (people.data || []).find((r) => (ids.dentistId ? r.dentist_id === ids.dentistId : !r.dentist_id && r.user_id === ids.userId));
  const week = useLeaveSection(() => (person ? getTeamWeek(person.branch_id, weekStart(todayISO())) : Promise.resolve({ data: [], error: null })), [person?.branch_id]);
  const bal = useLeaveSection(() => (person ? leaveBalances({ branchId: person.branch_id }) : Promise.resolve({ data: [], error: null })), [person?.branch_id]);
  const [edit, setEdit] = useState(false);
  const [off, setOff] = useState(false);
  const [pin, setPin] = useState(false);
  const role = profile?.role;
  const owner = role === 'admin';
  const mine = person && (person.user_id === profile?.id || (profile?.dentist_id && person.dentist_id === profile.dentist_id));
  // the database decides; these only keep buttons off that it would refuse: a manager edits neither a manager, the owner, a viewer nor themself
  const canEdit = person && (owner || (role === 'manager' && !mine && !['manager', 'admin', 'admin_viewer'].includes(person.access)));
  const myWeek = useMemo(() => (week.data || []).filter((r) => (person?.dentist_id ? r.dentist_id === person.dentist_id : r.user_id === person?.user_id)), [week.data, person]);
  const myBal = (bal.data || []).find((b) => (person?.dentist_id ? b.dentist_id === person.dentist_id : b.user_id === person?.user_id));
  const reload = () => { people.retry(); week.retry(); bal.retry(); };

  if (people.loading && !people.data) return <Theme theme={clinicTheme} mode="light"><div className="home-bleed" aria-busy="true"><Text color="secondary">Loading…</Text></div></Theme>;
  if (people.error || !person) {
    return (
      <Theme theme={clinicTheme} mode="light"><div className="home-bleed">
        <EmptyCard icon="CircleAlert" tone={people.error ? 'error' : 'gray'} title={people.error ? 'This person did not load' : 'We could not find this person'}
          text={people.error ? 'Nothing has changed. Try again in a moment.' : 'They may work at another branch, or have been removed.'}
          actions={<HStack gap={2}>{people.error ? <Button label="Try again" variant="secondary" size="sm" onClick={people.retry} /> : null}<Link to={`/${orgSlug}/team/people`}>Back to the team</Link></HStack>} />
      </div></Theme>
    );
  }

  const toggleActive = async () => {
    const r = await runAction('team.reactivate', { dentistId: person.dentist_id, userId: person.dentist_id ? null : person.user_id });
    if (r.ok) { toast({ body: `${person.name} is active again` }); reload(); } else toast({ body: actionError(r.error, 'Could not reactivate. Nothing was changed.'), type: 'error' });
  };

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <nav aria-label="Breadcrumb"><Text type="caption" color="secondary"><Link to={`/${orgSlug}/team/people`} style={{ color: 'inherit' }}>Team</Link> / {person.name}</Text></nav>
            <HStack gap={4} align="center" wrap="wrap" style={{ width: '100%' }}>
              <span style={dot} aria-hidden>{initials(person.name)}</span>
              <VStack gap={1} style={{ flex: '1 1 240px', minWidth: 0 }}>
                <Heading level={1}>{person.name}</Heading>
                <Text color="secondary">{subLine(person)}{person.branch_name ? ` · ${person.branch_name}` : ''}</Text>
                <HStack gap={2} wrap="wrap">
                  {person.access ? <Badge variant="neutral" label={accessLabel(person)} /> : null}
                  {person.is_active ? <Chip chip={todayChip(person)} /> : <Badge variant="neutral" label="Deactivated" />}
                </HStack>
              </VStack>
              {canEdit ? <Button label="Edit profile" variant="secondary" onClick={() => setEdit(true)} /> : null}
            </HStack>
            <nav aria-label="Person" style={{ display: 'flex', gap: 24, borderBottom: '1px solid var(--color-border)' }}>
              {[['Overview', `people/${ids.dentistId ? `d-${ids.dentistId}` : `u-${ids.userId}`}`], ['Schedule', 'schedule'], ['Leave', 'leave']].map(([label, path], i) => (
                <NavLink key={label} to={`/${orgSlug}/team/${path}`} end style={{ height: 40, display: 'inline-flex', alignItems: 'center', textDecoration: 'none', color: 'inherit', fontWeight: i === 0 ? 600 : 500,
                  opacity: i === 0 ? 1 : 0.7, borderBottom: `2px solid ${i === 0 ? 'currentColor' : 'transparent'}` }}>{label}</NavLink>
              ))}
            </nav>

            <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,1fr)_minmax(0,380px)]" style={{ gap: 24, alignItems: 'start' }}>
              <VStack gap={6}>
                <Card padding={4}>
                  <VStack gap={0}>
                    <Heading level={3}>Profile</Heading>
                    <Row k="Shows as">{person.name}{person.title ? ` · ${person.title.charAt(0).toUpperCase()}${person.title.slice(1)}` : ''}</Row>
                    {person.person_kind === 'profile' ? <Row k="Gender">{person.gender || '—'}</Row> : null}
                    {person.person_kind === 'profile' ? <Row k="Specialties">{(person.specialties || []).length ? <HStack gap={1} wrap="wrap">{person.specialties.map((s) => <Badge key={s} variant="neutral" label={s} />)}</HStack> : '—'}</Row> : null}
                    {person.has_login ? <Row k="Phone">{person.phone || '—'}</Row> : null}
                    <Row k="Takes bookings">{person.person_kind === 'profile' ? (person.takes_bookings ? 'Yes' : 'No (support)') : '—'}</Row>
                    <Row k="Joined">{person.joined ? longDay(String(person.joined).slice(0, 10)) : '—'}</Row>
                  </VStack>
                </Card>
                <Card padding={4}>
                  <VStack gap={3}>
                    <HStack justify="between" align="center" style={{ width: '100%' }}><Heading level={3}>This week</Heading><Link to={`/${orgSlug}/team/schedule`}>Open schedule</Link></HStack>
                    {week.error ? <Text color="secondary">The week could not load.</Text> : <WeekMini rows={myWeek} />}
                  </VStack>
                </Card>
              </VStack>
              <VStack gap={6}>
                <Card padding={4}>
                  <VStack gap={3}>
                    <HStack justify="between" align="center" style={{ width: '100%' }}><Heading level={3}>Leave this year</Heading><Link to={`/${orgSlug}/team/leave`}>Open leave</Link></HStack>
                    {bal.error ? <Text color="secondary">Leave could not load.</Text> : !myBal ? <Text color="secondary">No leave balance for this person.</Text> : (
                      <VStack gap={1}>
                        <HStack justify="between" style={{ width: '100%' }}><Text>Annual leave</Text><Text>{ofText(myBal.annual_left, myBal.annual_total)} days left</Text></HStack>
                        <HStack justify="between" style={{ width: '100%' }}><Text>Sick leave</Text><Text>{ofText(myBal.sick_left, myBal.sick_total)} days left</Text></HStack>
                        <Text type="caption" color="secondary">{myBal.year_label}</Text>
                      </VStack>
                    )}
                  </VStack>
                </Card>
                <Card padding={4}>
                  <VStack gap={0}>
                    <Heading level={3}>Login and access</Heading>
                    <Row k="Access">{person.access ? accessLabel(person) : 'No login'}</Row>
                    <Row k="Branch">{person.branch_name || 'All branches'}</Row>
                    {person.has_login ? <Row k="Login"><Chip chip={loginChip(person)} /></Row> : null}
                    {owner && person.has_login && person.is_active && !mine ? <Row k="PIN"><Button label="Reset PIN" variant="secondary" size="sm" onClick={() => setPin(true)} /></Row> : null}
                    {owner && !mine ? (
                      <div style={{ paddingTop: 12, borderTop: '1px solid var(--color-border)' }}>
                        {person.is_active ? <Button label="Deactivate" variant="secondary" onClick={() => setOff(true)} /> : <Button label="Reactivate" variant="secondary" onClick={toggleActive} />}
                      </div>
                    ) : null}
                  </VStack>
                </Card>
              </VStack>
            </div>
          </VStack>
        </div>
        <EditProfileDrawer person={person} isOpen={edit} onClose={() => setEdit(false)} onDone={reload} />
        <DeactivateDialog person={person} orgSlug={orgSlug} isOpen={off} onClose={() => setOff(false)} onDone={reload} />
        <ResetPinDialog person={person} isOpen={pin} onClose={() => setPin(false)} />
      </ToastViewport>
    </Theme>
  );
}

export default function PersonPage() {
  const { profile } = useAuth();
  const { key } = useParams();
  if (!profile) return null;
  if (!['manager', 'admin', 'admin_viewer'].includes(profile.role)) return <FrontDeskLink />;
  const ids = parsePersonKey(key);
  return ids ? <Person ids={ids} /> : (
    <Theme theme={clinicTheme} mode="light"><div className="home-bleed"><EmptyCard icon="CircleAlert" tone="gray" title="We could not find this person" text="The link is not a person." /></div></Theme>
  );
}
