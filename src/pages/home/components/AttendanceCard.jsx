import React from 'react';
import { Badge } from '@astryxdesign/core/Badge';
import { Text } from '@astryxdesign/core/Text';
import { useToast } from '@astryxdesign/core/Toast';
import { runAction } from '../../../services/actions';
import { greetingName, shortClock } from '../homeCopy';
import { NeedsCard, MainButton, SmallButton, useRun } from './cards';

/**
 * "Sanjay Rai has not checked in" (HomeManagerNormal board): shown for a person team_day says is past their due time + grace with no check-in and no leave.
 * Call = tel: link with users.phone, hidden when there is no number. Mark as leave = the attendance.mark_leave action (audit row, no Undo: the action has none yet).
 * The board's "chair has no assistant" sentence and the card time are left out: no data behind them. Copy never guesses a pronoun.
 */
export default function AttendanceCard({ t, onChanged }) {
  const toast = useToast(); const [busy, run] = useRun();
  const first = greetingName(t.name, 'staff');
  const markLeave = () => run(async () => {
    const r = await runAction('attendance.mark_leave', t.person_kind === 'dentist' ? { dentistId: t.dentist_id } : { userId: t.user_id });
    if (r.ok) { toast({ body: `${first} is marked as on leave today` }); onChanged(); } else toast({ body: r.error?.message || 'Could not mark leave', type: 'error' });
  });
  return (
    <NeedsCard chips={<><Badge variant="neutral" label="Attendance" /><Text type="caption" color="secondary">Team</Text></>} title={`${t.name} has not checked in`}
      actions={<>{t.phone ? <MainButton label={`Call ${first}`} href={`tel:${t.phone}`} /> : null}<SmallButton label="Mark as leave" isLoading={busy} onClick={markLeave} /></>}>
      <Text color="secondary">{`${first} was due at ${shortClock(t.shift_start)} and has no leave recorded.`}</Text>
    </NeedsCard>
  );
}
