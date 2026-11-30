import React, { useState } from 'react';
import { Card } from '@astryxdesign/core/Card';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useAuth } from '../../../contexts/AuthContext';
import SectionState from '../../home/components/SectionState';
import { leaveBalances, listLeave } from './leaveApi';
import { useLeaveSection } from './useLeaveData';
import { STATUS_LABEL, myRowTitle, ofText } from './leaveCopy';
import RequestLeaveDrawer from './RequestLeaveDrawer';
import CancelLeaveDialog from './CancelLeaveDialog';

const TONE = { pending: 'neutral', approved: 'green', declined: 'red', cancelled: 'neutral' };

/** "Leave this year" on My work: the person's balances, their requests with status (a declined one shows the manager's reason), Request leave. Mounted by My work (CMD-185). */
export default function MyLeaveCard() {
  const { profile } = useAuth();
  const mine = useLeaveSection(() => listLeave({ mine: true }), []);
  const bal = useLeaveSection(() => leaveBalances({}), []);
  const [open, setOpen] = useState(false);
  const [cancelRow, setCancelRow] = useState(null);
  const canAsk = profile?.role !== 'admin' && profile?.role !== 'admin_viewer';
  const me = (bal.data || []).find((r) => r.user_id === profile?.id || (profile?.dentist_id && r.dentist_id === profile.dentist_id));
  const rows = (mine.data || []).filter((r) => r.status !== 'cancelled');
  const reload = () => { mine.retry(); bal.retry(); };

  return (
    <Card padding={4}>
      <VStack gap={4}>
        <HStack justify="space-between" align="center" gap={3}>
          <Heading level={3}>Leave this year</Heading>
          {canAsk ? <Button label="Request leave" variant="secondary" size="sm" onClick={() => setOpen(true)} /> : null}
        </HStack>
        <SectionState section={bal} isEmpty={!me} errorTitle="Your balances did not load" errorText="Your leave is safe. This is a connection problem." emptyTitle="No balance to show" emptyText="Your manager has not set you up yet." emptyIcon="Calendar" emptyTone="gray" skeletonRows={1}>
          {me ? (
            <HStack gap={6}>
              <VStack gap={0}><Text type="caption" color="secondary">Annual leave</Text><Text weight="bold">{ofText(me.annual_left, me.annual_total)}</Text><Text type="caption" color="secondary">days left</Text></VStack>
              <VStack gap={0}><Text type="caption" color="secondary">Sick leave</Text><Text weight="bold">{ofText(me.sick_left, me.sick_total)}</Text><Text type="caption" color="secondary">days left</Text></VStack>
            </HStack>
          ) : null}
        </SectionState>
        <SectionState section={mine} isEmpty={false} errorTitle="Your requests did not load" errorText="Nothing was lost. This is a connection problem." skeletonRows={2}>
          <VStack gap={2}>
            {rows.length === 0 ? <Text color="secondary">No leave this year yet.</Text> : rows.map((r) => (
              <VStack key={r.leave_id} gap={1}>
                <HStack justify="space-between" align="center" gap={2}>
                  <HStack gap={2} align="center" wrap="wrap"><Badge variant={TONE[r.status]} label={STATUS_LABEL[r.status]} /><Text>{myRowTitle(r)}</Text></HStack>
                  {r.can_cancel ? <Button label={r.status === 'pending' ? 'Take back' : 'Cancel'} variant="ghost" size="sm" onClick={() => setCancelRow(r)} /> : null}
                </HStack>
                {r.status === 'declined' && r.decline_reason ? <Text type="caption" color="secondary">{r.decided_by_name ? `${r.decided_by_name}: ` : ''}“{r.decline_reason}”</Text> : null}
              </VStack>
            ))}
          </VStack>
        </SectionState>
      </VStack>
      <RequestLeaveDrawer isOpen={open} onClose={() => setOpen(false)} onDone={reload} />
      <CancelLeaveDialog row={cancelRow} own onClose={() => setCancelRow(null)} onDone={reload} />
    </Card>
  );
}
