import React, { useEffect, useState } from 'react';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Card } from '@astryxdesign/core/Card';
import Icon from '../../../components/AppIcon';
import { Button } from '@astryxdesign/core/Button';
import { HStack, VStack } from '@astryxdesign/core/Stack';

// Skeletons appear only after 300 ms (brief §4, Loading); a fast response never flashes one.
export const useAfter = (ms, on) => {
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
const TONES = {
  error: ['var(--color-background-red)', 'var(--color-text-primary)'], green: ['var(--color-background-green)', 'var(--color-text-primary)'], gray: ['var(--color-background-muted)', 'var(--color-text-primary)'], agent: ['var(--color-agent-muted)', 'var(--color-on-agent-muted)'] };
export function EmptyCard({ icon, tone = 'gray', title, text, actions, bare = false }) {
  const [bg, fg] = TONES[tone];
  const Wrap = bare ? ({ children }) => <div style={{ padding: 24 }}>{children}</div> : ({ children }) => <Card padding={6}>{children}</Card>; // bare: Patients draws it without its own border
  return (
    <Wrap>
      <VStack gap={4} align="center">
        <span aria-hidden style={{ width: 40, height: 40, borderRadius: 999, background: bg, color: fg, display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}><Icon name={icon} size={18} /></span>
        <VStack gap={1} align="center"><h3 className="home-empty-title">{title}</h3>{text ? <p className="home-empty-text">{text}</p> : null}</VStack>
        {actions}
      </VStack>
    </Wrap>
  );
}

export default function SectionState({ skeleton, section, isEmpty, errorTitle, errorText, errorExtra, emptyTitle, emptyText, emptyActions, emptyIcon = 'Check', emptyTone = 'green', skeletonRows = 3, children }) {
  const late = useAfter(300, section.loading);
  if (section.loading && !section.data) {
    return late ? (skeleton || <VStack gap={3} aria-busy="true">{Array.from({ length: skeletonRows }, (_, i) => <Skeleton key={i} height={72} index={i} />)}</VStack>) : null;
  }
  if (section.error) {
    return <EmptyCard icon="CircleAlert" tone="error" title={errorTitle} text={errorText} actions={<HStack gap={2}><Button label="Try again" variant="secondary" size="sm" onClick={section.retry} />{errorExtra}</HStack>} />;
  }
  if (isEmpty) return <EmptyCard icon={emptyIcon} tone={emptyTone} title={emptyTitle} text={emptyText} actions={emptyActions} />;
  return children;
}
