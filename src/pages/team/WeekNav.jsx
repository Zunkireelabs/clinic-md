import React from 'react';
import { Button } from '@astryxdesign/core/Button';
import Icon from '../../components/AppIcon';
import usePhone from './usePhone';

// Previous / Next week: icon-only on a phone (label stays as the aria-label), text buttons elsewhere.
export default function WeekNav({ onPrev, onNext }) {
  const phone = usePhone();
  return (
    <>
      <Button size="sm" variant="ghost" label="Previous week" icon={phone ? <Icon name="ChevronLeft" size={16} /> : undefined} isIconOnly={phone} onClick={onPrev} />
      <Button size="sm" variant="ghost" label="Next week" icon={phone ? <Icon name="ChevronRight" size={16} /> : undefined} isIconOnly={phone} onClick={onNext} />
    </>
  );
}
