import React from 'react';
import { Text } from '@astryxdesign/core/Text';
import { Button } from '@astryxdesign/core/Button';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import Icon from '../../../components/AppIcon';

/** One line of Done by agents: what happened, who did it, and Undo only where the action can be undone (undo_available from the data). */
export default function ActivityRow({ what, meta, onUndo, undoing, href, first }) {
  return (
    <div style={{ display: 'grid', gridTemplateColumns: '28px minmax(0,1fr) auto', gap: 12, alignItems: 'center', padding: '10px 0', borderTop: first ? 'none' : '1px solid var(--color-border-muted, var(--color-border))' }}>
      <span aria-hidden style={{ width: 28, height: 28, borderRadius: 999, background: 'var(--color-agent-muted)', color: 'var(--color-on-agent-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}><Icon name="Sparkles" size={14} /></span>
      <VStack gap={0.5}>
        <Text weight="medium">{what}</Text>
        {meta ? <Text type="caption" color="secondary">{meta}</Text> : null}
      </VStack>
      <HStack gap={2}>
        {href ? <Button size="sm" variant="ghost" label="View" href={href} /> : null}
        {onUndo ? <Button size="sm" variant="secondary" label="Undo" isLoading={undoing} onClick={onUndo} /> : null}
      </HStack>
    </div>
  );
}
