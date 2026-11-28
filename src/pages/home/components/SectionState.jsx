import React, { useEffect, useState } from 'react';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { EmptyState } from '@astryxdesign/core/EmptyState';
import { Card } from '@astryxdesign/core/Card';
import { Text } from '@astryxdesign/core/Text';
import Icon from '../../../components/AppIcon';
import { Button } from '@astryxdesign/core/Button';
import { VStack } from '@astryxdesign/core/Stack';

// Skeletons appear only after 300 ms (brief §4, Loading); a fast response never flashes one.
const useAfter = (ms, on) => {
  const [late, setLate] = useState(false);
  useEffect(() => {
    if (!on) { setLate(false); return undefined; }
    const t = setTimeout(() => setLate(true), ms);
    return () => clearTimeout(t);
  }, [ms, on]);
  return late;
};

/** Shows loading / error / empty for one section, else its children. `errorTitle` / `emptyTitle` are the boards' copy for that section. */
// The board's empty card: a round icon (green check / moon / purple sparkle), a bold title, one body line.
const TONES = { green: ['var(--color-background-green)', 'var(--color-text-primary)'], gray: ['var(--color-background-muted)', 'var(--color-text-primary)'], agent: ['var(--color-agent-muted)', 'var(--color-on-agent-muted)'] };
export function EmptyCard({ icon, tone = 'gray', title, text, actions }) {
  const [bg, fg] = TONES[tone];
  return (
    <Card padding={6}>
      <VStack gap={2} align="center">
        <span aria-hidden style={{ width: 40, height: 40, borderRadius: 999, background: bg, color: fg, display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}><Icon name={icon} size={18} /></span>
        <Text weight="semibold">{title}</Text>
        {text ? <Text type="caption" color="secondary" justify="center">{text}</Text> : null}
        {actions}
      </VStack>
    </Card>
  );
}

export default function SectionState({ section, isEmpty, errorTitle, emptyTitle, emptyText, emptyIcon = 'Check', emptyTone = 'green', skeletonRows = 3, children }) {
  const late = useAfter(300, section.loading);
  if (section.loading && !section.data) {
    return late ? (
      <VStack gap={3} aria-busy="true">{Array.from({ length: skeletonRows }, (_, i) => <Skeleton key={i} height={72} index={i} />)}</VStack>
    ) : null;
  }
  if (section.error) {
    return <Card padding={4}><EmptyState isCompact title={errorTitle} description="Try again in a moment." actions={<Button label="Try again" variant="secondary" size="sm" onClick={section.retry} />} /></Card>;
  }
  if (isEmpty) return <EmptyCard icon={emptyIcon} tone={emptyTone} title={emptyTitle} text={emptyText} />;
  return children;
}
