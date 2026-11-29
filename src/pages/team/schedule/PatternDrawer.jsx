import React, { useEffect, useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { Banner } from '@astryxdesign/core/Banner';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { supabase } from '../../../lib/supabase';
import { runAction } from '../../../services/actions';
import { WEEKDAYS, currentPattern, longDay, scheduleError } from '../teamCopy';

const field = { height: 32, borderRadius: 10, border: '1px solid var(--color-border)', background: 'var(--color-background)', padding: '0 8px', font: 'inherit', fontSize: 13 };
const blank = () => WEEKDAYS.map((_, weekday) => ({ weekday, on: false, start: '09:00', end: '17:00' }));

/** "Weekly hours · <person>" (TeamSchedPattern board): applies from, every week / 2 weeks, hours per weekday, one optional break. Save = act_team_set_pattern. */
export default function PatternDrawer({ person, branchName, today, onClose, onSaved }) {
  const [state, setState] = useState({ loading: true, error: null });
  const [days, setDays] = useState(blank());
  const [everyN, setEveryN] = useState(1);
  const [from, setFrom] = useState(today);
  const [brk, setBrk] = useState({ on: false, start: '13:00', end: '13:30' });
  const [busy, setBusy] = useState(false); const [err, setErr] = useState(null);

  useEffect(() => {
    let live = true;
    (async () => {
      const col = person.dentistId ? 'dentist_id' : 'user_id';
      const { data, error } = await supabase.from('staff_shift_pattern').select('weekday,start_time,end_time,break_start,break_end,every_n_weeks,applies_from,applies_to')
        .eq('branch_id', person.branchId).eq(col, person.dentistId || person.userId);
      if (!live) return;
      if (error) { setState({ loading: false, error: 'The current hours did not load.' }); return; }
      const p = currentPattern(data, today);
      const next = blank();
      p.days.forEach((d) => { next[d.weekday] = { weekday: d.weekday, on: true, start: d.start, end: d.end }; });
      setDays(next); setEveryN(p.everyN);
      const b = p.days.find((d) => d.break_start);
      if (b) setBrk({ on: true, start: b.break_start, end: b.break_end });
      setState({ loading: false, error: null });
    })();
    return () => { live = false; };
  }, [person, today]);

  const set = (i, patch) => setDays((ds) => ds.map((d, k) => (k === i ? { ...d, ...patch } : d)));
  const bad = days.some((d) => d.on && (!d.start || !d.end || d.end <= d.start)) || (brk.on && (!brk.start || !brk.end || brk.end <= brk.start)) || !from || from < today;
  const save = async () => {
    setBusy(true); setErr(null);
    const list = days.filter((d) => d.on).map((d) => ({ weekday: d.weekday, start: d.start, end: d.end, ...(brk.on && d.start < brk.start && brk.end < d.end ? { break_start: brk.start, break_end: brk.end } : {}) }));
    const r = await runAction('team.set_pattern', { userId: person.userId, dentistId: person.dentistId, branchId: person.branchId, days: list, appliesFrom: from, everyNWeeks: everyN });
    setBusy(false);
    if (r.ok) onSaved(`${person.name}'s weekly hours are saved from ${longDay(from)}`); else setErr(scheduleError(r.error));
  };

  return (
    <Drawer isOpen onOpenChange={(o) => { if (!o) onClose(); }} label={`Weekly hours, ${person.name}`} width={480}>
      <DrawerHeader title={`Weekly hours · ${person.name}`} subtitle={`${branchName}. Used by the calendar and the booking agent.`} onOpenChange={(o) => { if (!o) onClose(); }} />
      <VStack gap={4} style={{ padding: 16 }}>
        {state.error ? <Banner status="error" description={state.error} /> : null}
        <HStack gap={3} align="center" wrap="wrap">
          <label><Text type="caption" color="secondary">Applies from</Text><br />
            <input type="date" min={today} value={from} onChange={(e) => setFrom(e.target.value)} style={field} /></label>
          <label><Text type="caption" color="secondary">Repeats</Text><br />
            <select value={everyN} onChange={(e) => setEveryN(Number(e.target.value))} style={field}><option value={1}>Every week</option><option value={2}>Every 2 weeks</option></select></label>
        </HStack>
        <Text type="caption" color="secondary">Shifts already changed for a single day keep their change.</Text>
        <VStack gap={2} aria-busy={state.loading}>
          {days.map((d, i) => (
            <HStack key={d.weekday} gap={2} align="center" style={{ minHeight: 36 }}>
              <label style={{ display: 'inline-flex', alignItems: 'center', gap: 8, width: 70 }}>
                <input type="checkbox" checked={d.on} onChange={(e) => set(i, { on: e.target.checked })} aria-label={`${WEEKDAYS[i]} working`} /><Text weight="medium">{WEEKDAYS[i]}</Text></label>
              {d.on ? (<>
                <input type="time" aria-label={`${WEEKDAYS[i]} start`} value={d.start} onChange={(e) => set(i, { start: e.target.value })} style={field} /><Text color="secondary">to</Text>
                <input type="time" aria-label={`${WEEKDAYS[i]} end`} value={d.end} onChange={(e) => set(i, { end: e.target.value })} style={field} />
                <Text type="caption" color="secondary">{branchName}</Text></>) : <Text color="secondary">Day off</Text>}
            </HStack>
          ))}
        </VStack>
        <HStack gap={2} align="center" wrap="wrap">
          <label style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}><input type="checkbox" checked={brk.on} onChange={(e) => setBrk({ ...brk, on: e.target.checked })} /><Text weight="medium">Break</Text></label>
          {brk.on ? (<><input type="time" aria-label="Break start" value={brk.start} onChange={(e) => setBrk({ ...brk, start: e.target.value })} style={field} /><Text color="secondary">to</Text>
            <input type="time" aria-label="Break end" value={brk.end} onChange={(e) => setBrk({ ...brk, end: e.target.value })} style={field} /><Text type="caption" color="secondary">no bookings</Text></>) : null}
        </HStack>
        {err ? <Banner status="error" description={err} /> : null}
        <HStack gap={2}><Button variant="secondary" label="Cancel" onClick={onClose} /><Button variant="primary" label="Save weekly pattern" isLoading={busy} isDisabled={bad || state.loading} onClick={save} /></HStack>
      </VStack>
    </Drawer>
  );
}
