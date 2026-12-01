import React, { useEffect, useRef } from 'react';

// Scrolls sideways when the 7 day columns do not fit; opens with today's header centred.
export default function WeekScroller({ weekKey, children }) {
  const ref = useRef(null);
  useEffect(() => {
    const box = ref.current;
    const today = box?.querySelector('[data-today]');
    if (box && today) box.scrollLeft = today.offsetLeft - (box.clientWidth - today.offsetWidth) / 2;
  }, [weekKey]);
  return <div ref={ref} style={{ position: 'relative', overflowX: 'auto' }}>{children}</div>;
}
