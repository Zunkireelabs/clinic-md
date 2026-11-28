import React, { useState } from 'react';
import { Card } from '@astryxdesign/core/Card';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { to12h } from '../../../services/bookingTransformers';

import { stamp } from '../homeCopy';
export const timeOf = (iso) => { try { return stamp(iso); } catch { return ''; } };
export const clock = to12h;

/** Who acted: agent (purple), person (gray), rule (outlined). Purple only on agent things (brief §5). */
export function WhoActed({ kind, label }) {
  return <Badge variant={kind === 'agent' ? 'purple' : 'neutral'} label={label} />;
}

/** The shell every Needs-you card shares: chip row, title, body, then actions. `children` = body, `actions` = buttons. */
export function NeedsCard({ chips, time, title, children, actions }) {
  return (
    <Card padding={4}>
      <VStack gap={3}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
          <HStack gap={2} align="center" wrap="wrap">{chips}</HStack>
          {time ? <Text type="caption" color="secondary" style={{ whiteSpace: 'nowrap' }}>{time}</Text> : null}
        </div>
        <Text type="body-strong" weight="semibold">{title}</Text>
        {children}
        {actions ? <HStack gap={2} wrap="wrap">{actions}</HStack> : null}
      </VStack>
    </Card>
  );
}

/** Runs one action and tells the card how it went; the button shows its own busy state. */
export function useRun(onDone) {
  const [busy, setBusy] = useState(false);
  return [busy, async (fn) => { setBusy(true); try { const r = await fn(); onDone?.(r); return r; } finally { setBusy(false); } }];
}

export const SmallButton = (p) => <Button size="sm" variant="secondary" {...p} />;
export const MainButton = (p) => <Button size="sm" variant="primary" {...p} />;
