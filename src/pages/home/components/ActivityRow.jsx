import React from 'react';
import { Text } from '@astryxdesign/core/Text';
import { Button } from '@astryxdesign/core/Button';
import { HStack, VStack } from '@astryxdesign/core/Stack';

/** One line of Done by agents: what happened, who did it, and Undo only where the action can be undone (undo_available from the data). */
export default function ActivityRow({ what, meta, onUndo, undoing, href }) {
  return (
    <HStack justify="space-between" align="center" gap={3}>
      <VStack gap={0.5}>
        <Text weight="medium">{what}</Text>
        {meta ? <Text type="caption" color="secondary">{meta}</Text> : null}
      </VStack>
      <HStack gap={2}>
        {href ? <Button size="sm" variant="ghost" label="View" href={href} /> : null}
        {onUndo ? <Button size="sm" variant="secondary" label="Undo" isLoading={undoing} onClick={onUndo} /> : null}
      </HStack>
    </HStack>
  );
}
