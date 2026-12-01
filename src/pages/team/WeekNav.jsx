import React, { useEffect, useState } from 'react';
import { Button } from '@astryxdesign/core/Button';
import Icon from '../../components/AppIcon';

const PHONE = '(max-width: 639px)';

// Previous / Next week: icon-only on a phone (label stays as the aria-label), text buttons elsewhere.
export default function WeekNav({ onPrev, onNext }) {
  const [phone, setPhone] = useState(() => typeof window !== 'undefined' && !!window.matchMedia?.(PHONE).matches);
  useEffect(() => {
    const mq = window.matchMedia?.(PHONE);
    if (!mq) return undefined;
    const on = () => setPhone(mq.matches);
    mq.addEventListener('change', on);
    return () => mq.removeEventListener('change', on);
  }, []);
  return (
    <>
      <Button size="sm" variant="ghost" label="Previous week" icon={phone ? <Icon name="ChevronLeft" size={16} /> : undefined} isIconOnly={phone} onClick={onPrev} />
      <Button size="sm" variant="ghost" label="Next week" icon={phone ? <Icon name="ChevronRight" size={16} /> : undefined} isIconOnly={phone} onClick={onNext} />
    </>
  );
}
