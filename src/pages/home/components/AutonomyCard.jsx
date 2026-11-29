import React from 'react';
import { Text } from '@astryxdesign/core/Text';
import { useToast } from '@astryxdesign/core/Toast';
import { runAction } from '../../../services/actions';
import { agentLabel, autonomyCopy } from '../homeCopy';
import { NeedsCard, WhoActed, SmallButton, MainButton, useRun } from './cards';

/**
 * The manager's autonomy suggestion (board HomeManagerNormal): "Reminders are ready to send without approval".
 * Move to level N = the existing playbook action (audited, ceiling-checked, undoable 24 h), toast with Undo. Not now = one audit row, the card stays away for 14 days.
 * No View scorecard / See the drafts: those screens do not exist yet. The owner's "Allow level 3" request card waits for the Front desk agent.
 */
export default function AutonomyCard({ item, onChanged }) {
  const p = item.payload; const c = autonomyCopy(p); const toast = useToast(); const [busy, run] = useRun();
  const undo = async (actionId) => {
    const r = await runAction('undo', { actionId });
    if (r.ok) toast({ body: 'Undone' }); else toast({ body: r.error?.message || 'Could not undo', type: 'error' });
    onChanged();
  };
  const move = () => run(async () => {
    const r = await runAction('playbook.set_level', { playbookId: p.playbook_id, level: p.to });
    if (r.ok) { toast({ body: c.movedToast, endContent: r.actionId ? <SmallButton label="Undo" onClick={() => undo(r.actionId)} /> : undefined }); onChanged(); }
    else toast({ body: r.error?.message || 'Could not change the level', type: 'error' });
  });
  const later = () => run(async () => {
    const r = await runAction('autonomy.dismiss', { playbookId: p.playbook_id });
    if (r.ok) onChanged(); else toast({ body: r.error?.message || 'Could not dismiss', type: 'error' });
  });
  return (
    <NeedsCard
      chips={<><WhoActed kind="agent" label={agentLabel(p.agent)} /><Text type="caption" color="secondary">{c.chip}</Text></>}
      time={c.window} title={c.title}
      actions={<><MainButton label={c.moveLabel} isLoading={busy} onClick={move} /><SmallButton label="Not now" isDisabled={busy} onClick={later} /></>}
    ><Text color="secondary">{c.body}</Text></NeedsCard>
  );
}
