import React, { useEffect, useRef } from 'react';
import usePhone from './usePhone';

// Scrolls sideways when the 7 day columns do not fit; opens with today's header centred in the space right of the sticky person column.
// The person column is 200px, 120px on a phone (--person-col, read by the grids in SchedulePage and MyWorkPage).
export default function WeekScroller({ weekKey, children }) {
  const ref = useRef(null);
  const phone = usePhone();
  const personCol = phone ? 120 : 200;
  useEffect(() => {
    const box = ref.current;
    const today = box?.querySelector('[data-today]');
    if (box && today) box.scrollLeft = today.offsetLeft - personCol - (box.clientWidth - personCol - today.offsetWidth) / 2;
  }, [weekKey, personCol]);
  return <div ref={ref} style={{ position: 'relative', overflowX: 'auto', '--person-col': `${personCol}px` }}>{children}</div>;
}
