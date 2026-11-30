import React, { useState } from 'react';
import { Badge } from '@astryxdesign/core/Badge';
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
import TeamTabs from '../TeamTabs';
import SectionState from '../../home/components/SectionState';
import { leaveBalances, listLeave } from './leaveApi';
import { useLeaveSection } from './useLeaveData';
import { bookedLine, dateRange, daysText, decidedLine, initials, isToday, kindLabel, leftAfter, ofText, yearFooter } from './leaveCopy';
import { ApproveDialog, DeclineDialog } from './LeaveDecisionDialogs';
import RequestLeaveDrawer from './RequestLeaveDrawer';
import CancelLeaveDialog from './CancelLeaveDialog';
import '../../home/home.css';

// Team > Leave (CMD-191; boards TeamLeave, TeamLeaveApprove, TeamLeaveDecline, TeamLeaveEmpty). The People | Schedule | Leave | Attendance strip is CMD-185's TeamTabs:
// it goes in the marked slot once that file lands (rebase). Dropped on purpose (lead): cover lines, "patients moved", Export, BS labels.
const todayISO = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const dot = { width: 36, height: 36, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600, flex: 'none' };

function PersonRow({ r, today, actions, sub }) {
  return (
    <HStack justify="space-between" align="center" gap={3} wrap="wrap" style={{ width: '100%' }}>
      <HStack gap={3} align="center">
        <span style={dot} aria-hidden>{initials(r.name)}</span>
        <VStack gap={0}>
          <Text weight="bold">{r.name} · {kindLabel(r.kind)}</Text>
          <Text type="caption" color="secondary">{dateRange(r.from_date, r.to_date)} · {daysText(Number(r.days))}{sub ? ` · ${sub}` : ''}</Text>
          {r.status === 'pending' && r.dentist_id && bookedLine(r.patients_booked) ? <Text type="caption" color="secondary">{bookedLine(r.patients_booked)}</Text> : null}
          {r.note ? <Text type="caption" color="secondary">“{r.note}”</Text> : null}
        </VStack>
      </HStack>
      {actions}
    </HStack>
  );
}

export default function LeavePage() {
  const { profile } = useAuth();
  const { branchId, branchName } = useBranch();
  const list = useLeaveSection(() => listLeave({ branchId }), [branchId]);
  const bal = useLeaveSection(() => leaveBalances({ branchId }), [branchId]);
  const [approve, setApprove] = useState(null);
  const [decline, setDecline] = useState(null);
  const [cancel, setCancel] = useState(null);
  const [adding, setAdding] = useState(false);
  const today = todayISO();
  const readOnly = profile?.role === 'admin_viewer';
  const canAdd = profile?.role === 'manager' || profile?.role === 'admin';
  const reload = () => { list.retry(); bal.retry(); };
  const rows = list.data || [];
  const waiting = rows.filter((r) => r.status === 'pending');
  const coming = rows.filter((r) => r.status === 'approved');

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed" style={{ margin: 0, minHeight: '100vh' }}>
          <VStack gap={6}>
            <HStack justify="space-between" align="center" wrap="wrap" gap={3} style={{ width: '100%' }}>
              <VStack gap={0}>
                <Heading level={1}>Team</Heading>
                <Text color="secondary">{branchName ? `${branchName} · ` : ''}leave requests and balances</Text>
              </VStack>
              {canAdd ? <Button label="Add leave for someone" variant="secondary" onClick={() => setAdding(true)} /> : null}
            </HStack>
            <TeamTabs canManage />

            <VStack gap={3}>
              <HStack gap={2} align="center"><Heading level={3}>Waiting for you</Heading>{waiting.length ? <Badge variant="neutral" label={String(waiting.length)} /> : null}</HStack>
              <SectionState section={list} isEmpty={waiting.length === 0} errorTitle="Leave did not load" errorText="Nothing was lost. This is a connection problem on our side." emptyTitle="No requests waiting" emptyText="When someone asks for leave on their phone, it shows here." skeletonRows={2}>
                <VStack gap={3}>
                  {waiting.map((r) => (
                    <Card key={r.leave_id} padding={4}>
                      <PersonRow r={r} today={today} sub={leftAfter(r.left_after, r.allowance)}
                        actions={r.can_decide ? (
                          <HStack gap={2}><Button label="Decline" variant="secondary" size="sm" onClick={() => setDecline(r)} /><Button label="Approve" variant="primary" size="sm" onClick={() => setApprove(r)} /></HStack>
                        ) : <HStack gap={2} align="center">{r.can_cancel ? <Button label="Take back" variant="ghost" size="sm" onClick={() => setCancel(r)} /> : null}<Text type="caption" color="secondary">{readOnly ? 'View only' : 'Only the owner can decide this'}</Text></HStack>} />
                    </Card>
                  ))}
                </VStack>
              </SectionState>
            </VStack>

            <VStack gap={3}>
              <Heading level={3}>Coming up</Heading>
              {list.data ? (
                coming.length === 0 ? <Text color="secondary">Nothing coming up.</Text> : (
                  <Card padding={4}>
                    <VStack gap={4}>
                      {coming.map((r) => (
                        <PersonRow key={r.leave_id} r={r} today={today} sub={decidedLine(r, today)}
                          actions={<HStack gap={2} align="center"><Badge variant={isToday(r, today) ? 'neutral' : 'green'} label={isToday(r, today) ? 'Today' : 'Approved'} />{r.can_cancel ? <Button label="Cancel leave" variant="ghost" size="sm" onClick={() => setCancel(r)} /> : null}</HStack>} />
                      ))}
                    </VStack>
                  </Card>
                )
              ) : null}
            </VStack>

            <VStack gap={3}>
              <Heading level={3}>Balances{bal.data?.[0] ? `, ${bal.data[0].year_label}` : ''}</Heading>
              <SectionState section={bal} isEmpty={(bal.data || []).length === 0} errorTitle="Balances did not load" errorText="Nothing was lost. This is a connection problem on our side." emptyTitle="No people to show" emptyText="Add people to this clinic to see their balances." emptyIcon="Users" emptyTone="gray" skeletonRows={3}>
                <Card padding={4}>
                  <VStack gap={2}>
                    <div style={{ display: 'grid', gridTemplateColumns: '2fr 1fr 1fr 1fr', gap: 8 }}>
                      <Text type="caption" color="secondary">Person</Text><Text type="caption" color="secondary">Annual left</Text><Text type="caption" color="secondary">Sick left</Text><Text type="caption" color="secondary">Unpaid taken</Text>
                      {(bal.data || []).map((b) => (
                        <React.Fragment key={b.user_id || b.dentist_id}>
                          <Text>{b.name}</Text><Text>{ofText(b.annual_left, b.annual_total)}</Text><Text>{ofText(b.sick_left, b.sick_total)}</Text><Text>{Number(b.unpaid_taken)}</Text>
                        </React.Fragment>
                      ))}
                    </div>
                    <Text type="caption" color="secondary">{yearFooter(bal.data?.[0])}</Text>
                  </VStack>
                </Card>
              </SectionState>
            </VStack>
          </VStack>
        </div>
        <ApproveDialog row={approve} onClose={() => setApprove(null)} onDone={reload} />
        <DeclineDialog row={decline} onClose={() => setDecline(null)} onDone={reload} />
        <CancelLeaveDialog row={cancel} own={Boolean(cancel?.mine)} onClose={() => setCancel(null)} onDone={reload} />
        <RequestLeaveDrawer isOpen={adding} forSomeone onClose={() => setAdding(false)} onDone={reload} />
      </ToastViewport>
    </Theme>
  );
}
