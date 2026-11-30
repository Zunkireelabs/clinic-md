import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { ToggleButton } from '@astryxdesign/core/ToggleButton';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast, ToastViewport } from '@astryxdesign/core/Toast';
import { Theme } from '@astryxdesign/core/theme';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { runAction } from '../../services/actions';
import { getAgentActivity } from '../../services/agentsApi';
import { getHomeAgentsStatus } from '../../services/homeApi';
import { supabase } from '../../lib/supabase';
import { OVERALL_BRANCH_ID } from '../../services/api';
import { EmptyCard, useAfter } from '../home/components/SectionState';
import { PAUSE, agentLabel, pausedAtLabel } from '../home/homeCopy';
import { agentColumn, canCall, canRetry, groupByDay, howParts, outcomeOf, summaryLine, timeOnly, whatHappened } from './activityCopy';
// This route has no shell chrome, which is where Astryx's styles are otherwise imported: without these the page renders unstyled.
import '@astryxdesign/theme-neutral/fonts.css';
import '@astryxdesign/core/reset.css';
import '@astryxdesign/core/astryx.css';
import 'theme/clinic.css';
import '../home/home.css';

// Agents -> Activity (CMD-172, boards "Agents activity"). A page of its own at /:org/agents/activity; reached from Home's "See all agent activity".
// shortcut: no Agents / Clinic brain / Usage tabs and no sidebar item yet. CMD-91 adds them and wraps this page; keep it self-contained until then.
const AGENTS = ['follow_up', 'front_desk', 'scribe', 'collections'];
const TONE = { green: 'green', red: 'red', neutral: 'neutral' };
const field = { height: 32, borderRadius: 10, border: '1px solid var(--color-border)', background: 'var(--color-background)', padding: '0 10px', font: 'inherit', fontSize: 12 };

export default function ActivityPage() {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  const { branchId, branchName, branches, isOverall } = useBranch();
  const toast = useToast();
  const readOnly = profile?.role === 'admin_viewer';
  const isOwner = ['admin', 'admin_viewer'].includes(profile?.role);
  const [filter, setFilter] = useState('all');
  const [agent, setAgent] = useState('');
  const [branch, setBranch] = useState(null); // owner's own picker: null = all branches
  const [qText, setQText] = useState('');
  const [q, setQ] = useState('');
  const [state, setState] = useState({ rows: [], meta: null, loading: true, more: false, error: null });
  const [paused, setPaused] = useState(null); // { paused: 'AI_OFF' | 'NO_BUDGET' | 'BUDGET_USED_UP', since }
  const run = useRef(0);

  useEffect(() => { let live = true; getHomeAgentsStatus(isOwner ? null : branchId).then(({ data }) => { if (live) setPaused(data?.paused ? data : null); }); return () => { live = false; }; }, [isOwner, branchId]);

  useEffect(() => { const t = setTimeout(() => setQ(qText.trim()), 300); return () => clearTimeout(t); }, [qText]);
  const effBranch = isOwner ? branch : branchId;

  const load = useCallback(async (before) => {
    const id = ++run.current;
    setState((s) => (before ? { ...s, more: true } : { ...s, loading: true, error: null }));
    const { data, error } = await getAgentActivity({ branchId: effBranch, filter, agent, search: q, before });
    if (id !== run.current) return;
    if (error) { setState((s) => ({ ...s, loading: false, more: false, error })); return; }
    setState((s) => ({ rows: before ? [...s.rows, ...data.rows] : data.rows, meta: data, loading: false, more: false, error: null }));
  }, [effBranch, filter, agent, q]);
  useEffect(() => { load(null); return () => { run.current += 1; }; }, [load]);

  const undo = async (id) => { const r = await runAction('undo', { actionId: id }); if (r.ok) { toast({ body: 'Undone' }); load(null); } else toast({ body: r.error?.message || 'Could not undo', type: 'error' }); };
  const retry = async (r) => { const x = await runAction('message.retry', { messageId: r.message_id }); if (x.ok) { toast({ body: 'Sent again' }); load(null); } else toast({ body: x.error?.message || 'Could not send again', type: 'error' }); };
  // The phone is read on click, from customers (the patient record's own tenant rules), so it never rides in the list payload.
  const call = async (r) => {
    const { data } = await supabase.from('customers').select('phone').eq('id', r.customer_id).maybeSingle();
    if (data?.phone) window.location.href = `tel:${data.phone}`; else toast({ body: 'No phone number on file for this patient', type: 'error' });
  };
  const where = effBranch ? (isOwner ? (branches || []).find((b) => b.id === effBranch)?.name : branchName) || 'this branch' : isOwner && (branches || []).length === 2 ? 'both branches' : 'all branches';
  const { rows, meta, loading, error } = state;
  const late = useAfter(300, loading && !meta);
  const clear = () => { setFilter('all'); setAgent(''); setQText(''); };
  const filtered = filter !== 'all' || agent || q;
  const chips = [['all', 'All'], ['needs_look', `Needs a look${meta ? ` · ${meta.counts.needs_look}` : ''}`], ['undone', `Undone${meta ? ` · ${meta.counts.undone}` : ''}`], ['failed', `Failed${meta ? ` · ${meta.counts.failed}` : ''}`]];

  return (
    // shortcut: same Theme wrapper as Home, until the colliding token names are renamed (CMD-149 follow-up).
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <header>
              <VStack gap={1}>
                <Link className="home-link" to={`/${orgSlug}/dashboard`}><Text type="caption" color="secondary">Home</Text></Link>
                <Heading level={1} type="heading-1">Agents</Heading>
                {readOnly ? <Badge variant="neutral" label="View only" /> : null}
                <Text color="secondary">{`Everything the agents did at ${isOwner ? where : branchName || 'your branch'}${readOnly ? '.' : ', and what you can undo.'}`}</Text>
              </VStack>
            </header>
            {paused ? (
              <div role="status" style={{ padding: '12px 16px', borderRadius: 12, background: 'var(--color-background-yellow)', color: 'var(--color-text-primary)' }}>
                <Text><strong>{PAUSE[paused.paused]?.lead || 'Agents are paused.'}</strong>{` ${PAUSE[paused.paused]?.reason || ''}${paused.since ? ` ${pausedAtLabel(paused.since)}.` : ''} Conversations wait for a person.`}</Text>
              </div>
            ) : null}
            <HStack gap={2} align="center" wrap="wrap">
              <label style={{ display: 'inline-flex' }}><span style={{ position: 'absolute', width: 1, height: 1, overflow: 'hidden', clip: 'rect(0 0 0 0)' }}>Search a patient or an action</span>
                <input type="search" value={qText} onChange={(e) => setQText(e.target.value)} placeholder="Search a patient or an action" style={{ ...field, width: 260 }} /></label>
              {chips.map(([k, label]) => <ToggleButton key={k} size="sm" isPressed={filter === k} onPressedChange={() => setFilter(k)}>{label}</ToggleButton>)}
              <select aria-label="Agent" value={agent} onChange={(e) => setAgent(e.target.value)} style={field}>
                <option value="">All agents</option>{AGENTS.map((a) => <option key={a} value={a}>{agentLabel(a).replace(/ agent$/, '')}</option>)}
              </select>
              {isOwner ? (
                <select aria-label="Branch" value={branch || ''} onChange={(e) => setBranch(e.target.value || null)} style={field}>
                  <option value="">All branches</option>{(branches || []).filter((b) => b.id && b.id !== OVERALL_BRANCH_ID).map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                </select>
              ) : null}
              <span style={{ ...field, display: 'inline-flex', alignItems: 'center' }}>Today and yesterday</span>
            </HStack>
            {meta && !error ? <Text type="caption" color="secondary">{summaryLine(meta.today, where)}</Text> : null}
            {error ? (
              <EmptyCard icon="AlertCircle" tone="error" title="Activity did not load" text="The agents are still working, and Undo still works from Home and Inbox. This is a connection problem on our side."
                actions={<Button size="sm" variant="secondary" label="Try again" onClick={() => load(null)} />} />
            ) : loading && !meta ? (
              late ? <Card padding={4}><VStack gap={3} aria-busy="true">{Array.from({ length: 6 }, (_, i) => <Skeleton key={i} height={40} index={i} />)}</VStack></Card> : null
            ) : rows.length === 0 ? (
              filtered ? <EmptyCard icon="Check" tone="green" title={filter === 'failed' ? 'Nothing failed today or yesterday' : filter === 'needs_look' && !agent && !q ? 'Nothing needs a look' : 'Nothing matches'} text={filter === 'failed' ? `Every action the agents took went through. Clear the filter to see all ${meta.counts.actions} actions.` : filter === 'needs_look' && !agent && !q ? `Nothing failed or waits for a person. Clear the filter to see all ${meta.counts.actions} actions.` : 'Try another search or clear the filters.'}
                actions={<Button size="sm" variant="secondary" label="Clear the filter" onClick={clear} />} />
                : <EmptyCard icon="Sparkles" tone="agent" title="No agent activity yet" text="What the agents do will show up here, with what you can undo." />
            ) : (
              <Card padding={4}>
                <VStack gap={4}>
                  {groupByDay(rows).map((g) => (
                    <VStack key={g.heading} gap={0}>
                      <Text weight="semibold">{g.heading}</Text>
                      <div role="table" aria-label={g.heading} style={{ display: 'grid', gridTemplateColumns: `72px 110px ${isOwner ? '110px ' : ''}minmax(0,1fr) minmax(0,1fr) auto`, columnGap: 12 }}>
                        {['Time', 'Agent', ...(isOwner ? ['Branch'] : []), 'What happened', 'How', 'Outcome'].map((h) => <Text key={h} role="columnheader" type="caption" color="secondary" style={{ padding: '8px 0' }}>{h}</Text>)}
                        {g.rows.map((r) => { const o = outcomeOf(r); const how = howParts(r).join(' · '); const cell = { padding: '10px 0', borderTop: '1px solid var(--color-border-muted, var(--color-border))' }; return (
                          <React.Fragment key={r.action_id}>
                            <div role="cell" style={cell}><Text hasTabularNumbers type="caption">{timeOnly(r.created_at)}</Text></div>
                            <div role="cell" style={cell}><Text type="caption">{agentColumn(r)}</Text></div>
                            {isOwner ? <div role="cell" style={cell}><Text type="caption">{r.branch_name || ''}</Text></div> : null}
                            <div role="cell" style={cell}><Text weight="medium">{whatHappened(r)}</Text></div>
                            <div role="cell" style={cell}><Text type="caption" color="secondary">{how}</Text></div>
                            <div role="cell" style={cell}><HStack gap={2} align="center"><Badge variant={TONE[o.tone]} label={o.label} />{!readOnly && r.undo_available ? <Button size="sm" variant="secondary" label="Undo" onClick={() => undo(r.action_id)} /> : null}{!readOnly && canRetry(r) ? <Button size="sm" variant="secondary" label="Retry" onClick={() => retry(r)} /> : null}{!readOnly && canCall(r) ? <Button size="sm" variant="secondary" label="Call" onClick={() => call(r)} /> : null}</HStack></div>
                          </React.Fragment>); })}
                      </div>
                    </VStack>
                  ))}
                  {meta?.has_more ? (
                    <HStack justify="center"><Button size="sm" variant="secondary" label="Load more" isLoading={state.more}
                      onClick={() => { const last = rows[rows.length - 1]; load({ at: last.created_at, id: last.action_id }); }} /></HStack>
                  ) : null}
                </VStack>
              </Card>
            )}
          </VStack>
        </div>
      </ToastViewport>
    </Theme>
  );
}
