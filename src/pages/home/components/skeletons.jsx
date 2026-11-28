import React from 'react';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Card } from '@astryxdesign/core/Card';
import { HStack, VStack } from '@astryxdesign/core/Stack';

// Skeletons shaped like what they replace (boards: Home · Loading), so nothing jumps when the data lands.
const line = (w, h = 14) => <Skeleton width={w} height={h} radius="rounded" />;

export const NeedsSkeleton = () => (
  <VStack gap={3} aria-busy="true">{[0, 1, 2].map((i) => (
    <Card key={i} padding={4}><VStack gap={3}>
      <HStack gap={2}>{line(150, 20)}{line(70, 20)}</HStack>
      {line('55%', 18)}{line('100%')}{line('62%')}
      <HStack gap={2}><Skeleton width={130} height={36} radius={3} /><Skeleton width={60} height={36} radius={3} /></HStack>
    </VStack></Card>))}</VStack>
);

export const TodaySkeleton = () => (
  <Card padding={4} aria-busy="true"><VStack gap={0}>{[0, 1, 2, 3, 4].map((i) => (
    <div key={i} style={{ display: 'grid', gridTemplateColumns: '44px minmax(0,1fr) 74px', gap: 12, alignItems: 'center', padding: '12px 0', borderTop: i ? '1px solid var(--color-border-muted, var(--color-border))' : 'none' }}>
      {line(44, 14)}<VStack gap={1}>{line(110)}{line('80%', 10)}</VStack>{line(74, 22)}
    </div>))}</VStack></Card>
);

export const DoneSkeleton = () => (
  <Card padding={4} aria-busy="true"><VStack gap={0}>{[0, 1, 2, 3].map((i) => (
    <div key={i} style={{ display: 'grid', gridTemplateColumns: '28px minmax(0,1fr) 60px', gap: 12, alignItems: 'center', padding: '10px 0', borderTop: i ? '1px solid var(--color-border-muted, var(--color-border))' : 'none' }}>
      <Skeleton width={28} height={28} radius="rounded" /><VStack gap={1}>{line(120)}{line('75%', 10)}</VStack>{line(60, 22)}
    </div>))}</VStack></Card>
);

export const HeaderLineSkeleton = () => line(340, 14);
export const HeaderNumberSkeleton = () => <VStack gap={1} align="end">{line(170, 12)}{line(70, 24)}</VStack>;
