import React, { useEffect, useState } from 'react';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { EmptyState } from '@astryxdesign/core/EmptyState';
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
export default function SectionState({ section, isEmpty, errorTitle, emptyTitle, emptyText, skeletonRows = 3, children }) {
  const late = useAfter(300, section.loading);
  if (section.loading && !section.data) {
    return late ? (
      <VStack gap={3} aria-busy="true">{Array.from({ length: skeletonRows }, (_, i) => <Skeleton key={i} height={72} index={i} />)}</VStack>
    ) : null;
  }
  if (section.error) {
    return <EmptyState isCompact title={errorTitle} description="Try again in a moment." actions={<Button label="Try again" variant="secondary" size="sm" onClick={section.retry} />} />;
  }
  if (isEmpty) return <EmptyState isCompact title={emptyTitle} description={emptyText} />;
  return children;
}
