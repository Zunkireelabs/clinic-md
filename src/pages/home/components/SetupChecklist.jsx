import React from 'react';
import { Card } from '@astryxdesign/core/Card';
import { Text } from '@astryxdesign/core/Text';
import { Heading } from '@astryxdesign/core/Heading';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import Icon from '../../../components/AppIcon';
import { runAction } from '../../../services/actions';
import { setupSteps } from '../homeCopy';
import { MainButton, useRun } from './cards';

// Turn on confirmations and reminders: the follow-up agent first, then its two playbooks. Stops at the first refusal and says which one.
// Each is its own audited, undoable action (016); a refusal leaves what already ran on.
async function turnOnReminders(detail) {
  const ids = (detail?.playbooks || []).filter((p) => !p.enabled).map((p) => p.id);
  const steps = [];
  if (!detail?.agent_on) steps.push(() => runAction('agent.set_enabled', { agent: 'follow_up', branchId: null, enabled: true }));
  ids.forEach((id) => steps.push(() => runAction('playbook.set_enabled', { playbookId: id, enabled: true })));
  for (const go of steps) { const r = await go(); if (!r.ok) return r; }
  return { ok: true };
}

const Mark = ({ n, done }) => (
  <span aria-hidden style={{ width: 28, height: 28, borderRadius: 999, flex: 'none', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 13, fontWeight: 600,
    background: done ? 'var(--color-background-green)' : 'var(--color-background-muted)', color: 'var(--color-text-primary)' }}>
    {done ? <Icon name="Check" size={16} /> : n}
  </span>
);

/** The owner's Setup card (board HomeOwnerEmpty). `canAct` false = read-only admin: no buttons. Hidden by the page once every step is done. */
export default function SetupChecklist({ setup, orgName, canAct, onChanged }) {
  const toast = useToast(); const [busy, run] = useRun();
  const rows = setupSteps(setup);
  const done = rows.filter((r) => r.done).length;
  const turnOn = (detail) => run(async () => {
    const r = await turnOnReminders(detail);
    if (r.ok) toast({ body: 'Confirmations and reminders are on' }); else toast({ body: r.error?.message || 'Could not turn them on', type: 'error' });
    onChanged?.();
  });
  return (
    <Card padding={4}>
      <VStack gap={4}>
        <VStack gap={1}>
          <Text type="caption" color="secondary" weight="semibold">Setup</Text>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', gap: 12 }}>
            <Heading level={2} type="heading-3">{orgName ? `Finish setting up ${orgName}` : 'Finish setting up your clinic'}</Heading>
            <Text color="secondary" hasTabularNumbers style={{ whiteSpace: 'nowrap' }}>{`${done} of ${rows.length} done`}</Text>
          </div>
        </VStack>
        <div role="progressbar" aria-label="Setup progress" aria-valuenow={done} aria-valuemin={0} aria-valuemax={rows.length}
          style={{ height: 6, borderRadius: 9999, background: 'var(--color-background-muted)', overflow: 'hidden' }}>
          <div style={{ width: `${rows.length ? (done / rows.length) * 100 : 0}%`, height: 6, borderRadius: 9999, background: 'var(--color-accent, var(--color-text-primary))' }} />
        </div>
        <VStack gap={0}>{rows.map((r, i) => (
          <div key={r.key} style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 12, padding: '12px 0', borderTop: i ? '1px solid var(--color-border-muted, var(--color-border))' : 'none' }}>
            <HStack gap={3} align="center">
              <Mark n={i + 1} done={r.done} />
              <VStack gap={0.5}><Text weight="semibold">{r.title}</Text><Text type="caption" color="secondary">{r.text}</Text></VStack>
            </HStack>
            {r.done ? <Text type="caption" color="secondary" weight="semibold">Done</Text>
              : r.key === 'channels' ? <Text type="caption" color="secondary">Coming soon</Text> // no channels settings page exists yet
              : r.key === 'reminders' && canAct ? <MainButton label="Turn on" isLoading={busy} onClick={() => turnOn(r.detail)} /> : null}
          </div>))}</VStack>
      </VStack>
    </Card>
  );
}
