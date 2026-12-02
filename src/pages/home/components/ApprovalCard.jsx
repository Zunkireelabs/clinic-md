import React, { useEffect, useState } from 'react';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Text } from '@astryxdesign/core/Text';
import { TextArea } from '@astryxdesign/core/TextArea';
import { ToggleButton } from '@astryxdesign/core/ToggleButton';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { useParams } from 'react-router-dom';
import { useAuth } from '../../../contexts/AuthContext';
import { runAction } from '../../../services/actions';
import { agentLabel, blockedReason, whyLine, REJECT_REASONS } from '../homeCopy';
import { NeedsCard, WhoActed, MainButton, SmallButton, timeOf } from './cards';

const quote = { background: 'var(--color-background-muted)', borderRadius: 12, padding: '12px 16px' };
const oneLine = { display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 12, flexWrap: 'wrap' };

/**
 * One agent draft in Needs you, with the states drawn on FND · Agent patterns:
 * idle (Approve and send / Edit / Reject) -> editing (textarea, Save and send / Cancel) | rejecting (reason chips + Skip)
 * -> approved (collapses to one line with Undo, leaves after 5 s) | failed ("Not sent" + Try again).
 * blocked: the approve was refused by a rule (NO_CONSENT only); one line, nothing to approve. The board's "Ask for consent" link is left out: no such feature yet.
 */
export default function ApprovalCard({ item, onChanged }) {
  const p = item.payload; const toast = useToast(); const { profile } = useAuth(); const { orgSlug } = useParams(); const why = whyLine(p.why);
  const original = p.proposed_inputs?.text ?? p.summary ?? '';
  const [mode, setMode] = useState('idle'); // idle | editing | rejecting | approved | failed | blocked
  const [text, setText] = useState(original);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState('');
  const [blocked, setBlocked] = useState('');
  const [actionId, setActionId] = useState(null);

  useEffect(() => {
    if (mode !== 'approved') return undefined;
    const t = setTimeout(onChanged, 5000); // the card leaves after 5 seconds
    return () => clearTimeout(t);
  }, [mode]); // eslint-disable-line react-hooks/exhaustive-deps

  const approve = async (edited) => {
    setBusy(true);
    const r = await runAction('approval.approve', { itemId: item.ref.work_item_id, editedInputs: edited ? { text: edited } : null });
    setBusy(false);
    if (r.ok) { setActionId(r.actionId); setMode('approved'); } else { const why = blockedReason(r.error?.code, p.proposed_inputs?.channel); if (why) { setBlocked(`Message to ${p.patient_name || 'the patient'}: ${why}`); setMode('blocked'); } else { setFailure(r.error?.message || 'The message did not go out.'); setMode('failed'); } }
  };
  const reject = async (reason) => {
    setBusy(true);
    const r = await runAction('approval.reject', { itemId: item.ref.work_item_id, reason });
    setBusy(false);
    if (r.ok) { toast({ body: 'Rejected' }); onChanged(); } else toast({ body: r.error?.message || 'Could not reject', type: 'error' });
  };
  const undo = async () => {
    setBusy(true);
    const r = await runAction('undo', { actionId });
    setBusy(false);
    if (r.ok) { toast({ body: 'Undone' }); onChanged(); } else toast({ body: r.error?.message || 'Could not undo', type: 'error' });
  };

  if (mode === 'approved') {
    return (
      <Card padding={4}><div style={oneLine}>
        <HStack gap={3} align="center" wrap="wrap"><Badge variant="green" label="Sent" /><Text weight="semibold">{p.title}</Text></HStack>
        <HStack gap={2} align="center"><Badge variant="neutral" label={`Approved by ${(profile?.full_name || 'you').split(/\s+/)[0]}`} />{actionId ? <SmallButton label="Undo" isLoading={busy} onClick={undo} /> : null}</HStack>
      </div></Card>
    );
  }
  if (mode === 'blocked') {
    return <Card padding={4}><div style={oneLine}><HStack gap={3} align="center" wrap="wrap"><Badge variant="yellow" label="Blocked" /><Text weight="semibold">{blocked}</Text></HStack></div></Card>;
  }
  if (mode === 'failed') {
    return (
      <Card padding={4}><div style={oneLine}>
        <HStack gap={3} align="center" wrap="wrap"><Badge variant="red" label="Not sent" /><Text weight="semibold">{failure}</Text></HStack>
        <SmallButton label="Try again" isLoading={busy} onClick={() => approve(text !== original ? text : null)} />
      </div></Card>
    );
  }
  if (mode === 'rejecting') {
    return (
      <Card padding={4}><VStack gap={3}>
        <Text weight="semibold">Rejected. What was wrong?</Text>
        <HStack gap={2} wrap="wrap">{REJECT_REASONS.map((r) => <ToggleButton key={r} size="sm" isDisabled={busy} onPressedChange={() => reject(r)}>{r}</ToggleButton>)}<Button size="sm" variant="ghost" label="Skip" isDisabled={busy} onClick={() => reject(null)} /></HStack>
      </VStack></Card>
    );
  }
  const chips = <WhoActed kind="agent" label={`${agentLabel(p.agent)} drafted`} />;
  if (mode === 'editing') {
    return (
      <NeedsCard chips={chips} time={timeOf(item.created_at)} title={p.title || 'A draft needs your approval'}
        actions={<><MainButton label="Save and send" isLoading={busy} isDisabled={!text.trim()} onClick={() => approve(text.trim() !== original.trim() ? text.trim() : null)} /><Button size="sm" variant="ghost" label="Cancel" isDisabled={busy} onClick={() => { setText(original); setMode('idle'); }} /></>}>
        <TextArea label="Message" isLabelHidden rows={4} value={text} onChange={(v) => setText(v)} />
        <Text type="caption" color="secondary">Your change is kept, so the agent can learn this clinic&apos;s wording.</Text>
      </NeedsCard>
    );
  }
  return (
    <NeedsCard chips={chips} time={timeOf(item.created_at)} title={p.title || 'A draft needs your approval'}
      actions={<><MainButton label="Approve and send" isLoading={busy} onClick={() => approve(null)} /><SmallButton label="Edit" onClick={() => setMode('editing')} /><Button size="sm" variant="ghost" label="Reject" onClick={() => setMode('rejecting')} /></>}>
      {original ? <div style={quote}><Text>{original}</Text></div> : null}
      {why || item.ref.customer_id ? <div style={oneLine}>{why ? <Text type="caption" color="secondary">{why}</Text> : <span />}{item.ref.customer_id ? <a className="home-link" href={`/${orgSlug}/patients/${item.ref.customer_id}`}><Text weight="semibold">View record</Text></a> : null}</div> : null}
    </NeedsCard>
  );
}
