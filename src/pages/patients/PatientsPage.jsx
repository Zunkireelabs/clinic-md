import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Heading } from '@astryxdesign/core/Heading';
import { Selector } from '@astryxdesign/core/Selector';
import { Skeleton } from '@astryxdesign/core/Skeleton';
import { Text } from '@astryxdesign/core/Text';
import { TextInput } from '@astryxdesign/core/TextInput';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { Theme } from '@astryxdesign/core/theme';
import { ToastViewport } from '@astryxdesign/core/Toast';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { useOrg } from '../../contexts/OrgContext';
import { EmptyCard, useAfter } from '../home/components/SectionState';
import { fetchDentists, fetchTreatments, fetchPatientList, OVERALL_BRANCH_ID } from '../../services/api';
import { usePatientsData, useDebounced } from './usePatientsData';
import AttentionList from './AttentionList';
import DuplicatesList from './DuplicatesList';
import PreviewPanel from './PreviewPanel';
import NearMatch from './NearMatch';
import PractitionerPhone from './PractitionerPhone';
import TodayCard from './TodayCard';
import {
  LAST_VISIT_OPTIONS, PAGE_SIZE, alertChips, columnsFor, defaultView, dueChip, emptyKind, fmtCount, formatPhone, headerSub, initials, nextVisit, orgSubtitle,
  parseColumns, patientsCsv, rangeText, shortDate, showBalance, sortOptionsFor, subLine, viewsFor,
} from './patientsCopy';
import { DEMO, DEMO_ORG_TOTAL } from './demoData';
import '../home/home.css';

// Patients list (CMD-101; boards Patients list: Front desk Normal / Preview / Attention / Loading / Error / No results, Owner Empty, Practitioner, Manager Duplicates / Merge, Read-only).
// Cut on purpose (lead): bulk notices and Import (new tickets). The New patient form is a separate board family (Patient form · ...), not part of the list.
const dot = { width: 32, height: 32, borderRadius: 999, background: 'var(--color-background-muted)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontSize: 12, fontWeight: 600, flex: '0 0 auto' };
const th = { textAlign: 'left', padding: '8px 12px', fontSize: 12, fontWeight: 500, color: 'var(--color-text-secondary)', whiteSpace: 'nowrap' };
const td = { padding: '10px 12px', borderTop: '1px solid var(--color-border)', verticalAlign: 'middle' };
const COLS_KEY = 'clinicmd.patients.columns';

function Chip({ c }) {
  const t = String(c.text || '');
  const label = t.length > 28 ? `${t.slice(0, 27)}…` : t; // a long alert never pushes the column past the card; the full text is the hover title
  return <span title={t.length > 28 ? t : undefined} style={{ display: 'inline-flex', maxWidth: '100%' }}><Badge variant={c.tone || 'neutral'} label={label} /></span>;
}

const FamilyIcon = () => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden style={{ flex: '0 0 auto' }}>
    <path d="M8 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM16 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM2 20c0-3 2.7-5 6-5s6 2 6 5M14 15.2c.6-.1 1.3-.2 2-.2 3.3 0 6 2 6 5" />
  </svg>
);

/** "P-01287 · 41 · M" then the family label with its icon. */
function SubLine({ r }) {
  return (
    <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4, fontSize: 12, color: 'var(--color-text-secondary)', whiteSpace: 'nowrap' }}>
      {subLine({ ...r, family_label: null })}
      {r.family_label ? <><span>·</span><FamilyIcon />{r.family_label}</> : null}
    </span>
  );
}

const ALL_COLS = ['phone', 'next', 'last', 'practitioner', 'balance', 'alerts'];
const HIDE = { phone: 'hidden sm:table-cell', last: 'hidden sm:table-cell', practitioner: 'hidden md:table-cell', balance: 'hidden md:table-cell' };

export function Row({ r, orgSlug, money, selected, cursor, onSelect, cols = ALL_COLS }) {
  const nv = nextVisit(r);
  const due = money ? dueChip(r.balance) : null;
  const chips = alertChips(r);
  const on = (k) => cols.includes(k);
  return (
    <tr className="pt-row" data-patient={r.id} aria-selected={selected || undefined} onClick={() => onSelect?.(r.id)}
      style={{ cursor: onSelect ? 'pointer' : undefined, background: selected || cursor ? 'var(--color-background-muted)' : undefined }}>
      <td style={td}>
        <HStack gap={3} align="center">
          <span style={dot} aria-hidden>{initials(r.full_name)}</span>
          <VStack gap={0}>
            <Link to={`/${orgSlug}/patients/${r.id}`} onClick={(e) => { if (onSelect && !(e.metaKey || e.ctrlKey || e.shiftKey)) e.preventDefault(); }} style={{ fontWeight: 600, color: 'inherit', textDecoration: 'none' }}>{r.full_name}</Link>
            <SubLine r={r} />
          </VStack>
        </HStack>
      </td>
      {on('phone') ? <td style={{ ...td, whiteSpace: 'nowrap' }} className={HIDE.phone}>{r.phone ? formatPhone(r.phone) : <Text color="secondary">—</Text>}</td> : null}
      {on('next') ? <td style={{ ...td, whiteSpace: 'nowrap' }}>{nv ? <HStack gap={2} align="center">{nv.today ? <Badge variant="green" label="Today" /> : null}<span>{nv.text}</span></HStack> : <Text color="secondary">—</Text>}</td> : null}
      {on('last') ? <td style={td} className={HIDE.last}><Text color="secondary">{shortDate(r.last_visit)}</Text></td> : null}
      {on('practitioner') ? <td style={{ ...td, whiteSpace: 'nowrap' }} className={HIDE.practitioner}><Text color="secondary">{r.practitioner_name || '—'}</Text></td> : null}
      {money && on('balance') ? <td style={td} className={HIDE.balance}>{due ? <Badge variant="yellow" label={due} /> : <Text color="secondary">—</Text>}</td> : null}
      {on('alerts') ? <td style={td}>{chips.length ? <HStack gap={1} wrap="wrap">{chips.map((c, i) => <Chip key={i} c={c} />)}</HStack> : <Text color="secondary">—</Text>}</td> : null}
    </tr>
  );
}

// Under 640 px the table gives way to cards (board phone list): name and sub-line, next visit, alerts. Tapping opens the preview.
function PhoneRow({ r, orgSlug, selected, onSelect }) {
  const nv = nextVisit(r);
  const chips = alertChips(r);
  return (
    <a href={`/${orgSlug}/patients/${r.id}`} onClick={(e) => { if (!(e.metaKey || e.ctrlKey || e.shiftKey)) { e.preventDefault(); onSelect(r.id); } }}
      style={{ display: 'flex', gap: 12, padding: '14px 4px', borderTop: '1px solid var(--color-border)', color: 'inherit', textDecoration: 'none', background: selected ? 'var(--color-background-muted)' : undefined }}>
      <span style={dot} aria-hidden>{initials(r.full_name)}</span>
      <VStack gap={1} style={{ flex: '1 1 auto', minWidth: 0 }}>
        <span style={{ fontWeight: 600 }}>{r.full_name}</span>
        <SubLine r={r} />
        {nv ? <HStack gap={2} align="center">{nv.today ? <Badge variant="green" label="Today" /> : null}<span>{nv.text}</span></HStack> : null}
        {chips.length ? <HStack gap={1} wrap="wrap">{chips.map((c, i) => <Chip key={i} c={c} />)}</HStack> : null}
      </VStack>
    </a>
  );
}

function SkeletonRows() {
  return (
    <VStack gap={0} aria-busy="true" aria-label="Loading patients">
      {Array.from({ length: 10 }, (_, i) => (
        <HStack key={i} gap={4} align="center" style={{ padding: '10px 12px', borderTop: '1px solid var(--color-border)' }}>
          <div style={{ width: 36, flex: '0 0 36px' }}><Skeleton height={36} index={i} /></div>
          <VStack gap={1} style={{ width: 132, flex: '0 0 132px' }}><Skeleton height={12} index={i} /><Skeleton height={10} index={i} /></VStack>
          <span style={{ flex: '0 0 40px' }} />
          {[96, 96, 52, 88, 60].map((w, k) => <div key={k} style={{ width: w, flex: `0 0 ${w}px` }}><Skeleton height={k === 4 ? 24 : 14} index={i} /></div>)}
        </HStack>
      ))}
    </VStack>
  );
}

const DupIcon = () => (
  <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
    <path d="M6 3v6a6 6 0 0 0 6 6h0a6 6 0 0 1 6 6M18 3v6" />
  </svg>
);

// The board's tab strip: every view with its count, and "Possible duplicates" (managers and the owner) pushed to the right with a yellow count.
function Tabs({ views, view, onChange }) {
  return (
    <nav role="tablist" aria-label="Patient views" style={{ display: 'flex', gap: 24, borderBottom: '1px solid var(--color-border)', overflowX: 'auto' }}>
      {views.map((v) => {
        const on = v.key === view;
        const dup = v.key === 'duplicates';
        return (
          <button key={v.key} type="button" role="tab" aria-selected={on} onClick={() => onChange(v.key)}
            style={{ flex: '0 0 auto', marginLeft: dup ? 'auto' : undefined, height: 40, display: 'inline-flex', alignItems: 'center', gap: 6, background: 'none', border: 0, borderBottom: `2px solid ${on ? 'currentColor' : 'transparent'}`,
              font: 'inherit', fontWeight: on ? 600 : 500, opacity: on ? 1 : 0.7, cursor: 'pointer', whiteSpace: 'nowrap', color: 'inherit' }}>
            {dup ? <DupIcon /> : null}{dup ? 'Possible duplicates' : v.label}
            {v.count != null ? (dup ? <Badge variant="yellow" label={fmtCount(v.count)} /> : <span style={{ fontWeight: 500, opacity: 0.7, fontVariantNumeric: 'tabular-nums' }}>{fmtCount(v.count)}</span>) : null}
          </button>
        );
      })}
    </nav>
  );
}

const SearchIcon = () => <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden><circle cx="11" cy="11" r="7" /><path d="M20 20l-3.5-3.5" /></svg>;
const PlusIcon = () => <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden><path d="M12 5v14M5 12h14" /></svg>;
const ColumnsIcon = () => (
  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d="M4 5h4v14H4zM10 5h4v14h-4zM16 5h4v14h-4z" /></svg>
);

// The columns icon next to Sort: Patient is always shown; the choice is kept in this browser.
function ColumnsMenu({ role, cols, onChange }) {
  const [open, setOpen] = useState(false);
  const ref = useRef(null);
  useEffect(() => {
    if (!open) return undefined;
    const close = (e) => { if (e.type === 'keydown' ? e.key === 'Escape' : !ref.current?.contains(e.target)) setOpen(false); };
    document.addEventListener('mousedown', close); document.addEventListener('keydown', close);
    return () => { document.removeEventListener('mousedown', close); document.removeEventListener('keydown', close); };
  }, [open]);
  const all = columnsFor(role).map((c) => c.key);
  return (
    <div ref={ref} style={{ position: 'relative' }}>
      <button type="button" aria-label="Choose columns" aria-expanded={open} onClick={() => setOpen((o) => !o)}
        style={{ width: 36, height: 36, borderRadius: 10, border: 0, background: 'var(--color-background-muted)', cursor: 'pointer', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', color: 'inherit' }}><ColumnsIcon /></button>
      {open ? (
        <div role="group" aria-label="Columns" style={{ position: 'absolute', right: 0, top: 42, zIndex: 20, minWidth: 200, padding: 12, borderRadius: 12, background: '#fff', border: '1px solid var(--color-border)', boxShadow: '0 8px 24px rgba(0,0,0,0.12)' }}>
          <VStack gap={2}>
            <Text type="caption" color="secondary">Patient is always shown</Text>
            {columnsFor(role).map((c) => (
              <label key={c.key} style={{ display: 'flex', gap: 8, alignItems: 'center', cursor: 'pointer' }}>
                <input type="checkbox" checked={cols.includes(c.key)} onChange={() => onChange(all.filter((k) => (k === c.key ? !cols.includes(k) : cols.includes(k))))} />
                {c.label}
              </label>
            ))}
          </VStack>
        </div>
      ) : null}
    </div>
  );
}

function download(name, text) {
  const url = URL.createObjectURL(new Blob([text], { type: 'text/csv;charset=utf-8' }));
  const a = document.createElement('a');
  a.href = url; a.download = name; a.click();
  URL.revokeObjectURL(url);
}

export default function PatientsPage() {
  const { orgSlug } = useParams();
  const navigate = useNavigate();
  const { profile } = useAuth();
  const { orgName } = useOrg();
  const { branchId: ctxBranchId, branchName, branches = [], isOverall, switchBranch } = useBranch();
  const [allBranches, setAllBranches] = useState(false); // "Search all branches" on the No results card, for a role that cannot switch the app's branch
  const branchId = allBranches || isOverall || ctxBranchId === OVERALL_BRANCH_ID ? null : ctxBranchId; // "Overall" is not a branch: ask for every branch
  const role = profile?.role;
  const [view, setView] = useState(() => defaultView(role));
  const [text, setText] = useState('');
  const [sort, setSort] = useState('next_visit:asc');
  const [lastVisit, setLastVisit] = useState('any');
  const [practitioner, setPractitioner] = useState('any');
  const [treatment, setTreatment] = useState('any');
  const [page, setPage] = useState(0);
  const [cols, setCols] = useState(() => { try { return parseColumns(localStorage.getItem(COLS_KEY), role); } catch { return parseColumns(null, role); } });
  const [cursorId, setCursorId] = useState(null);
  const q = useDebounced(text);
  const [selectedId, setSelectedId] = useState(null);
  const [nearBranch, setNearBranch] = useState(null);
  const [seg, setSeg] = useState('today'); // practitioner on a phone: Today | Mine | All
  useEffect(() => { setAllBranches(false); }, [ctxBranchId]);
  const today = new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kathmandu' });
  useEffect(() => { setPage(0); }, [view, q, sort, lastVisit, practitioner, treatment, branchId]);
  useEffect(() => { if (role) setView(defaultView(role)); }, [role]);
  const saveCols = (c) => { setCols(c); try { localStorage.setItem(COLS_KEY, JSON.stringify(c)); } catch { /* the choice just is not remembered */ } };

  // the Practitioner and Treatment drop-downs: this branch's people and treatments
  const [people, setPeople] = useState([]);
  const [treatments, setTreatments] = useState([]);
  useEffect(() => {
    let live = true;
    fetchDentists(branchId).then(({ data }) => { if (live) setPeople(data || []); });
    fetchTreatments(branchId).then(({ data }) => { if (live) setTreatments(data || []); });
    return () => { live = false; };
  }, [branchId]);

  const d = usePatientsData({
    branchId, view, q, sort, lastVisit: lastVisit === 'any' ? '' : lastVisit, practitionerId: practitioner === 'any' ? '' : practitioner,
    treatmentId: treatment === 'any' ? '' : treatment, page, withOrgTotal: !isOverall && branches.length > 1,
  });
  const money = showBalance(role);
  const where = allBranches ? 'All branches' : (branchName || 'All branches');
  const late = useAfter(300, d.loading && !d.rows.length);
  const filtered = lastVisit !== 'any' || practitioner !== 'any' || treatment !== 'any';
  const kind = d.loading || d.error ? null : emptyKind({ total: d.total, q: q.trim(), view, filtered });
  const views0 = viewsFor(role, d.counts).map((v) => (kind === 'no-match' || (d.loading && !d.rows.length) ? { ...v, count: null } : v)); // the No results board shows no tab counts
  const views = views0;
  const newClinic = !d.loading && !d.error && d.counts?.all === 0 && !q.trim() && !filtered && !allBranches && view === defaultView(role);
  const sub0 = role === 'practitioner' ? headerSub({ role, counts: d.counts, where, q })
    : (q || '').trim() ? where : orgSubtitle({ orgTotal: d.orgTotal ?? (DEMO && !isOverall ? DEMO_ORG_TOTAL : null), branchTotal: d.counts ? d.counts.all : null, where, branchCount: DEMO ? Math.max(2, branches.length) : branches.length, overall: isOverall });
  const sub = newClinic ? [orgName, where].filter(Boolean).join(' · ') : role === 'admin_viewer' ? `${sub0} · read-only` : sub0;
  const clear = () => { setText(''); setLastVisit('any'); setPractitioner('any'); setTreatment('any'); };
  const shownCols = cols.filter((k) => k !== 'balance' || money);

  const selectedIdx = d.rows.findIndex((r) => r.id === selectedId);
  const step = useCallback((delta) => setSelectedId((cur) => {
    const i = d.rows.findIndex((r) => r.id === cur);
    const n = Math.min(Math.max(i + delta, 0), d.rows.length - 1);
    return d.rows[n]?.id ?? cur;
  }), [d.rows]);
  const phoneOnly = role === 'practitioner'; // on a phone the practitioner gets the board's Today / Mine / All screen; wider screens get the list
  const attention = view === 'attention' && role !== 'practitioner';
  const duplicates = view === 'duplicates' && d.counts?.duplicates != null;

  // Keyboard on the list (board: "Use ↑ ↓ to move, Enter to open"): ↑ ↓ move a highlight, Enter opens the preview. The panel takes over once it is open.
  useEffect(() => {
    if (selectedId || attention || duplicates) return undefined;
    const onKey = (e) => {
      if (e.target.closest?.('input, textarea, select, button, a, [role=combobox], [role=tab], dialog')) return;
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        setCursorId((cur) => {
          const i = d.rows.findIndex((r) => r.id === cur);
          const n = i < 0 ? 0 : Math.min(Math.max(i + (e.key === 'ArrowDown' ? 1 : -1), 0), d.rows.length - 1);
          return d.rows[n]?.id ?? cur;
        });
      } else if (e.key === 'Enter' && cursorId) { e.preventDefault(); setSelectedId(cursorId); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [selectedId, attention, duplicates, d.rows, cursorId]);
  useEffect(() => { document.querySelector(`tr[data-patient="${cursorId}"]`)?.scrollIntoView?.({ block: 'nearest' }); }, [cursorId]);

  const exportCsv = async () => { // every row of this view and filters, 200 at a time
    const out = []; let offset = 0; let total = 1;
    while (offset < total && offset < 5000) {
      const { data } = await fetchPatientList({ branchId, view, q: q.trim() || null, practitionerId: practitioner === 'any' ? null : practitioner, treatmentId: treatment === 'any' ? null : treatment,
        lastVisit: lastVisit === 'any' ? null : lastVisit, sort: sort.split(':')[0], dir: sort.split(':')[1], limit: 200, offset });
      if (!data || !data.rows.length) break;
      out.push(...data.rows); total = data.total; offset += 200;
    }
    download(`patients-${where.toLowerCase().replace(/\W+/g, '-')}.csv`, patientsCsv(out, money));
  };

  const options = (label, list) => [{ value: 'any', label }, ...list.map((x) => ({ value: x.id, label: x.name }))];
  const branchOptions = isOverall || branches.length > 1
    ? [...(role === 'admin' ? [{ value: OVERALL_BRANCH_ID, label: 'Branch: All branches' }] : []), ...branches.map((b) => ({ value: b.id, label: `Branch: ${b.name}` }))]
    : [{ value: ctxBranchId || 'one', label: `Branch: ${where}` }];
  const manage = role === 'manager' || role === 'admin';

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <style>{'.pt-row:hover { background: var(--color-background-muted); }'}</style>
        <div className="home-bleed">
          <VStack gap={6}>
            <HStack justify="between" align="center" wrap="wrap" gap={3} style={{ width: '100%' }}>
              <VStack gap={0}>
                <Heading level={1}>Patients</Heading>
                <Text color="secondary">{sub}</Text>
              </VStack>
              <HStack gap={2}>
                {manage ? <Button label="Export" variant="secondary" isDisabled={!d.total} onClick={exportCsv} /> : null}
                {role !== 'admin_viewer' && role !== 'practitioner' ? <span title="Opens a new booking: patients are added when someone books"><Button label="New patient" variant="primary" icon={<PlusIcon />} onClick={() => navigate(`/${orgSlug}/dashboard?view=calendar&newBooking=1`)} /></span> : null}
              </HStack>
            </HStack>
            {newClinic ? (
              <Card padding={6}><EmptyCard icon="Users" tone="gray" title="No patients yet" text="Patients are added when someone books, online or at the desk. If you have a list from your old system or a spreadsheet, import it once and we match it to new bookings."
                actions={role !== 'admin_viewer' ? <Button label="New patient" variant="primary" icon={<PlusIcon />} onClick={() => navigate(`/${orgSlug}/dashboard?view=calendar&newBooking=1`)} /> : null} /></Card>
            ) : (
            <>
            {phoneOnly ? (
              <div className="sm:hidden">
                <VStack gap={3}>
                  <TextInput label="Search patients" isLabelHidden placeholder="Search name, phone or P-number" value={text} onChange={setText} />
                  <div role="tablist" style={{ display: 'flex', gap: 2, padding: 2, borderRadius: 10, background: 'var(--color-background-muted)' }}>
                    {[['today', 'Today'], ['mine', 'Mine'], ['all', 'All']].map(([k, l]) => (
                      <button key={k} type="button" role="tab" aria-selected={seg === k} onClick={() => { setSeg(k); if (k !== 'today') setView(k); }}
                        style={{ flex: '1 1 0', height: 40, borderRadius: 8, border: 0, font: 'inherit', fontWeight: 500, cursor: 'pointer', background: seg === k ? '#fff' : 'transparent', boxShadow: seg === k ? '0 1px 2px rgba(0,0,0,0.12)' : 'none', color: 'inherit' }}>{l}</button>
                    ))}
                  </div>
                  {seg === 'today' && !text.trim() ? <PractitionerPhone /> : <div>{d.rows.map((r) => <PhoneRow key={r.id} r={r} orgSlug={orgSlug} selected={r.id === selectedId} onSelect={setSelectedId} />)}</div>}
                </VStack>
              </div>
            ) : null}
            <div className={phoneOnly ? 'hidden sm:block' : undefined}>
            <VStack gap={6}>
            {role === 'practitioner' && view === 'mine' ? <TodayCard /> : null}
            <Card padding={4}>
              <VStack gap={3}>
                {!duplicates ? (
                  <HStack gap={3} align="end" wrap="wrap">
                    <div style={{ flex: '1 1 200px', minWidth: 180, maxWidth: 372 }}><TextInput label="Search patients" isLabelHidden placeholder="Search name, phone, P-number or old file number" value={text} onChange={setText} startIcon={<SearchIcon />} hasClear /></div>
                    <div style={{ width: 170 }}>
                      <Selector label="Branch" isLabelHidden options={branchOptions} value={isOverall ? OVERALL_BRANCH_ID : (ctxBranchId || 'one')} isDisabled={branchOptions.length < 2}
                        onChange={(v) => { if (v && v !== 'one') switchBranch?.(v); }} />
                    </div>
                    <div style={{ width: 132 }}><Selector label="Practitioner" isLabelHidden options={options('Practitioner', people)} value={practitioner} onChange={(v) => setPractitioner(v ?? 'any')} /></div>
                    <div style={{ width: 132 }}><Selector label="Treatment" isLabelHidden options={options('Treatment', treatments)} value={treatment} onChange={(v) => setTreatment(v ?? 'any')} /></div>
                    <div style={{ width: 150 }}><Selector label="Last visit" isLabelHidden options={LAST_VISIT_OPTIONS} value={lastVisit} onChange={(v) => setLastVisit(v ?? 'any')} /></div>
                    <span style={{ flex: '1 1 auto' }} />
                    <Text type="caption" color="secondary">Sort</Text>
                    <div style={{ width: 132 }}><Selector label="Sort" isLabelHidden options={sortOptionsFor(role)} value={sort} onChange={(v) => v && setSort(v)} /></div>
                    <ColumnsMenu role={role} cols={shownCols} onChange={saveCols} />
                  </HStack>
                ) : null}
                <Tabs views={views} view={view} onChange={setView} />
                {duplicates ? <DuplicatesList today={today} onChanged={d.retry} /> : attention ? <AttentionList branchId={branchId} today={today} /> : d.loading && !d.rows.length ? (late ? <SkeletonRows /> : null) : d.error ? (
                  <EmptyCard bare icon="CircleAlert" tone="error" title="The patient list did not load"
                    text="Nothing has changed. You can still open a patient from the calendar or the inbox. Try again in a moment." actions={<Button label="Try again" variant="secondary" onClick={d.retry} />} />
                ) : kind === 'no-match' ? (
                  <>
                    <EmptyCard bare icon="Search" tone="gray" title={q.trim() ? `No patient called “${q.trim()}” at ${where}` : 'No patient matches'}
                      text={branchId ? `${nearBranch ? `There is one at ${nearBranch}. ` : ''}Search every branch, or check the spelling.` : 'Check the spelling, or clear the search and filters.'}
                      actions={<HStack gap={2}>{branchId ? <Button label="Search all branches" variant="secondary" onClick={() => setAllBranches(true)} /> : <Button label="Clear search and filters" variant="secondary" onClick={clear} />}{role !== 'admin_viewer' ? <Button label="New patient" variant="tertiary" onClick={() => navigate(`/${orgSlug}/dashboard?view=calendar&newBooking=1`)} /> : null}</HStack>} />
                    {branchId && q.trim() ? <NearMatch q={q.trim()} onFound={(r) => setNearBranch(r?.branch_name || null)} /> : null}
                  </>
                ) : kind === 'new-clinic' ? (
                  <EmptyCard bare icon="Users" tone="gray" title="No patients yet" text="Patients are added when someone books, online or at the desk." />
                ) : kind === 'empty-view' ? (
                  <EmptyCard bare icon="Check" tone="green" title="No one here" text="Nobody is in this view right now." />
                ) : (
                  <>
                    <div className="hidden sm:block" style={{ overflowX: 'auto', opacity: d.loading ? 0.6 : 1 }}>
                      <table style={{ width: '100%', borderCollapse: 'collapse' }}>
                        <thead><tr>
                          <th style={th}>Patient</th>
                          {shownCols.includes('phone') ? <th style={th} className={HIDE.phone}>Phone</th> : null}
                          {shownCols.includes('next') ? <th style={th}>Next visit</th> : null}
                          {shownCols.includes('last') ? <th style={th} className={HIDE.last}>Last visit</th> : null}
                          {shownCols.includes('practitioner') ? <th style={th} className={HIDE.practitioner}>Practitioner</th> : null}
                          {money && shownCols.includes('balance') ? <th style={th} className={HIDE.balance}>Balance</th> : null}
                          {shownCols.includes('alerts') ? <th style={th}>Medical alerts</th> : null}
                        </tr></thead>
                        <tbody>{d.rows.map((r) => <Row key={r.id} r={r} orgSlug={orgSlug} money={money} cols={shownCols} selected={r.id === selectedId} cursor={r.id === (cursorId ?? d.rows[0]?.id)} onSelect={setSelectedId} />)}</tbody>
                      </table>
                    </div>
                    <div className="sm:hidden" style={{ opacity: d.loading ? 0.6 : 1 }}>{d.rows.map((r) => <PhoneRow key={r.id} r={r} orgSlug={orgSlug} selected={r.id === selectedId} onSelect={setSelectedId} />)}</div>
                    <HStack gap={2} align="center" style={{ width: '100%' }}>
                      <Text type="caption" color="secondary" style={{ flex: '1 1 auto' }}>
                        {rangeText(page * PAGE_SIZE, d.rows.length, d.total)} {role === 'practitioner' && view === 'mine' ? '· your patients' : `at ${where}`} · Use ↑ ↓ to move, Enter to open
                      </Text>
                      <Button label="Previous" variant="secondary" size="sm" isDisabled={page === 0} onClick={() => setPage((p) => p - 1)} />
                      <Button label="Next" variant="secondary" size="sm" isDisabled={(page + 1) * PAGE_SIZE >= d.total} onClick={() => setPage((p) => p + 1)} />
                    </HStack>
                  </>
                )}
              </VStack>
            </Card>
            </VStack>
            </div>
            </>
            )}
          </VStack>
        </div>
        <PreviewPanel row={selectedIdx >= 0 ? d.rows[selectedIdx] : null} today={today} onClose={() => setSelectedId(null)} onStep={step} onOpen={(id) => navigate(`/${orgSlug}/patients/${id}`)} />
      </ToastViewport>
    </Theme>
  );
}
