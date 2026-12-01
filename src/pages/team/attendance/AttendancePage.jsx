import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { Badge } from '@astryxdesign/core/Badge';
import { Button } from '@astryxdesign/core/Button';
import { Card } from '@astryxdesign/core/Card';
import { Heading } from '@astryxdesign/core/Heading';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { Theme } from '@astryxdesign/core/theme';
import { ToastViewport, useToast } from '@astryxdesign/core/Toast';
import { clinicTheme } from 'theme/clinic';
import { useAuth } from '../../../contexts/AuthContext';
import { useBranch } from '../../../contexts/BranchContext';
import { OVERALL_BRANCH_ID } from '../../../services/api';
import { getTeamDay } from '../../../services/homeApi';
import { runAction } from '../../../services/actions';
import SectionState from '../../home/components/SectionState';
import TeamTabs from '../TeamTabs';
import { useLeaveSection } from '../leave/useLeaveData';
import { addDays, initials } from '../teamCopy';
import ViewToggle from './ViewToggle';
import MarkSomeoneDrawer from './MarkSomeoneDrawer';
import NoteDrawer from './NoteDrawer';
import { attErr, checkedInText, checkedOutText, dayCsv, dayTitle, inWindow, shiftText, statusChip, todayKathmandu } from './attendanceCopy';
import '../../home/home.css';

// Team > Attendance, Day (CMD-196; board TeamAttToday). Who is in today or on a day in the past 7 days; a manager or the owner marks someone and adds notes (today and the past 7 days),
// admin_viewer reads. Dropped on purpose: the Nepali date, "Other branch" status (a person who worked elsewhere is listed under the branch where they worked), phone.
const th = { textAlign: 'left', padding: '8px 12px', fontSize: 12, fontWeight: 600, color: 'var(--color-text-secondary)', whiteSpace: 'nowrap' };
const td = { padding: '10px 12px', verticalAlign: 'middle', textAlign: 'left', whiteSpace: 'nowrap', fontVariantNumeric: 'tabular-nums' };
const dot = { flex: '0 0 28px', height: 28, borderRadius: 999, background: 'var(--color-border)', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600, fontSize: 12 };

export function download(name, text) {
  const url = URL.createObjectURL(new Blob([text], { type: 'text/csv;charset=utf-8' }));
  const a = document.createElement('a'); a.href = url; a.download = name; document.body.appendChild(a); a.click(); a.remove(); URL.revokeObjectURL(url);
}

export default function AttendancePage() {
  const { orgSlug } = useParams();
  const navigate = useNavigate();
  const toast = useToast();
  const { profile } = useAuth();
  const { branchId, branchName, branches, isOverall } = useBranch();
  const role = profile?.role;
  const canEdit = role === 'manager' || role === 'admin';
  const canSee = canEdit || role === 'admin_viewer';
  const today = todayKathmandu();
  const [date, setDate] = useState(today);
  const [marking, setMarking] = useState(false);
  const [noteRow, setNoteRow] = useState(null);
  const sec = useLeaveSection(() => getTeamDay(branchId, date), [branchId, date]);
  useEffect(() => { if (profile && !canSee) navigate(`/${orgSlug}/team/me`, { replace: true }); }, [profile, canSee, navigate, orgSlug]);

  const rows = sec.data || [];
  const editable = canEdit && inWindow(date, today);
  const nameOf = useMemo(() => { const m = new Map((branches || []).filter((b) => b.id && b.id !== OVERALL_BRANCH_ID).map((b) => [b.id, b.name])); return (id) => m.get(id) || ''; }, [branches]);
  const scope = isOverall ? 'All branches' : branchName || 'this branch';

  const undo = async (id) => { const r = await runAction('undo', { actionId: id }); if (r.ok) { toast({ body: 'Undone' }); sec.retry(); } else toast({ body: r.error?.message || 'Could not undo', type: 'error' }); };
  const saved = (msg) => (r) => { setMarking(false); setNoteRow(null); toast({ body: msg, endContent: r.actionId ? <Button size="sm" variant="ghost" label="Undo" onClick={() => undo(r.actionId)} /> : undefined }); sec.retry(); };
  const markedMsg = (r, who, what) => (what === 'present' ? `${who.name} marked as checked in` : `${who.name} marked on leave`);

  return (
    <Theme theme={clinicTheme} mode="light">
      <ToastViewport>
        <div className="home-bleed">
          <VStack gap={6}>
            <HStack justify="between" align="center" wrap="wrap" gap={3} style={{ width: '100%' }}>
              <VStack gap={0}>
                <Heading level={1}>Team</Heading>
                <Text color="secondary">{scope} · who is in {date === today ? 'today' : 'that day'}{canEdit ? '' : ' · you can view, not change'}</Text>
              </VStack>
              <Button label="Export" variant="secondary" isDisabled={rows.length === 0} onClick={() => download(`attendance-${date}.csv`, dayCsv(rows, nameOf))} />
            </HStack>
            <TeamTabs canManage={canSee} />

            <Card padding={4}>
              <VStack gap={3}>
                <HStack gap={2} align="center" wrap="wrap">
                  <Button size="sm" variant="ghost" label="Previous day" onClick={() => setDate(addDays(date, -1))} />
                  <Button size="sm" variant="ghost" label="Next day" isDisabled={date >= today} onClick={() => setDate(addDays(date, 1))} />
                  <Text weight="semibold">{dayTitle(date, today)}</Text>
                  {date !== today ? <Button size="sm" variant="ghost" label="Today" onClick={() => setDate(today)} /> : null}
                  <span style={{ flex: 1 }} />
                  <ViewToggle />
                  {canEdit ? <Button size="sm" variant="secondary" label="Mark someone" isDisabled={!editable} onClick={() => setMarking(true)} /> : null}
                </HStack>
                {canEdit && !editable ? <Text type="caption" color="secondary">{date > today ? 'This day has not happened yet.' : 'Days older than 7 days are read-only.'}</Text> : null}

                <SectionState section={sec} isEmpty={rows.length === 0} errorTitle="Attendance did not load" errorText="Nothing was lost. This is a connection problem on our side." emptyTitle={date === today ? 'No one is scheduled today' : 'No one was scheduled that day'}
                  emptyText="People show here when they have a shift, a check-in or leave that day." emptyIcon="Users" emptyTone="gray" skeletonRows={4}>
                  <div style={{ overflowX: 'auto' }}>
                    <table style={{ width: '100%', borderCollapse: 'collapse' }}>
                      <thead>
                        <tr><th scope="col" style={{ ...th, width: 240 }}>Person</th><th scope="col" style={th}>Shift</th><th scope="col" style={th}>Checked in</th><th scope="col" style={th}>Checked out</th><th scope="col" style={th}>Status</th><th scope="col" style={{ ...th, textAlign: 'right' }}><span style={{ position: 'absolute', width: 1, height: 1, overflow: 'hidden' }}>Actions</span></th></tr>
                      </thead>
                      <tbody>
                        {rows.map((r) => {
                          const chip = statusChip(r);
                          return (
                            <tr key={`${r.user_id || r.dentist_id}|${r.branch_id}`} style={{ borderTop: '1px solid var(--color-border)' }}>
                              <td style={td}>
                                <div style={{ display: 'flex', gap: 10, alignItems: 'center' }}>
                                  <span style={dot} aria-hidden>{initials(r.name)}</span>
                                  <span style={{ whiteSpace: 'normal' }}>
                                    <span style={{ fontWeight: 600 }}>{r.name}</span>
                                    {isOverall && nameOf(r.branch_id) ? <span style={{ display: 'block', fontSize: 12, color: 'var(--color-text-secondary)' }}>{nameOf(r.branch_id)}</span> : null}
                                    {r.note ? <span style={{ display: 'block', fontSize: 12, color: 'var(--color-text-secondary)' }}>“{r.note}”</span> : null}
                                  </span>
                                </div>
                              </td>
                              <td style={{ ...td, color: 'var(--color-text-secondary)' }}>{shiftText(r)}</td>
                              <td style={td}>{checkedInText(r)}</td>
                              <td style={td}>{checkedOutText(r)}</td>
                              <td style={td}><Badge variant={chip.variant} label={chip.label} /></td>
                              <td style={{ ...td, textAlign: 'right' }}>{editable ? <Button size="sm" variant="ghost" label={r.note ? 'Edit note' : 'Add note'} onClick={() => setNoteRow(r)} /> : null}</td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                </SectionState>
                <Text type="caption" color="secondary">People check in with their PIN at the desk or on their phone at the branch. Late means more than the grace minutes after the shift starts (Settings › Team rules).</Text>
              </VStack>
            </Card>
          </VStack>
          <MarkSomeoneDrawer isOpen={marking} date={date} today={today} onClose={() => setMarking(false)} onSaved={(r, who, what) => saved(markedMsg(r, who, what))(r)} />
          <NoteDrawer row={noteRow} date={date} onClose={() => setNoteRow(null)} onSaved={saved('Note saved')} />
        </div>
      </ToastViewport>
    </Theme>
  );
}
