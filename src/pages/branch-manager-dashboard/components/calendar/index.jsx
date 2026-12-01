import React, { useState, useMemo, useRef, useEffect } from 'react';
import { useSearchParams } from 'react-router-dom';
import { DndContext, pointerWithin } from '@dnd-kit/core';
import Icon from '../../../../components/AppIcon';
import BookingActionModal from '../../../../components/ui/BookingActionModal';
import EmptySlotChoiceMenu from './EmptySlotChoiceMenu';
import AddBlockModal from './AddBlockModal';
import EditBlockModal from './EditBlockModal';
import BlockScopeDialog from './BlockScopeDialog';
import TransferFromCalendarModal from './TransferFromCalendarModal';
import TransferManagementModal from '../../../../components/ui/TransferManagementModal';
import CalendarGrid from './CalendarGrid';
import CalendarToolbar from './CalendarToolbar';
import AttentionStrip from './AttentionStrip';
import CalendarLegend from './CalendarLegend';
import { CalendarSkeleton, CalendarError, EmptyDayNote, AgentsPausedBanner, ClosedDayCard } from './CalendarStates';
import { isDemoOn, withDemo, demoAgentsPaused } from './calendarDemo';
import { attentionCounts, calendarViewState } from './calendarChrome';
import DragPreviewOverlay from './DragPreviewOverlay';
import RebookOverlay from './RebookOverlay';
import ReassignConfirmDialog from './ReassignConfirmDialog';
import QuickCreatePanel from './QuickCreatePanel';
import { useCalendarData } from './hooks/useCalendarData';
import { useCalendarDnd } from './hooks/useCalendarDnd';
import { useCalendarPanels } from './hooks/useCalendarPanels';
import { useCalendarShortcuts } from './hooks/useCalendarShortcuts';
import { useGoTodaySignal } from './calendarSignals';
import { useBookingActions } from './hooks/useBookingActions';
import { useAutoRefresh } from '../../../../hooks/useAutoRefresh';
import { useAuth } from '../../../../contexts/AuthContext';
import { fetchBookingById } from '../../../../services/api';
import { transformBooking } from '../../../../services/bookingTransformers';
import { todayStr, addDays, getStepDays } from './calendarDates';

// ── Component ────────────────────────────────────────────────

const OperationalCalendar = ({ branchId }) => {
  const { profile } = useAuth();
  const staffLabel = 'Dentist';
  const staffLabelPlural = 'Dentists';
  const locationLabel = 'Chair';
  const locationLabelPlural = 'Chairs';
  const enableChairs = true;

  // View state
  const [currentDate, setCurrentDate] = useState(todayStr());
  const [viewMode, setViewMode] = useState('day'); // day | 4day
  // Default to staff view if chairs are disabled
  const [columnMode, setColumnMode] = useState('dentist'); // dentist | chair
  const [freezeUnassigned, setFreezeUnassigned] = useState(true);
  const [showTreatmentOnly, setShowTreatmentOnly] = useState(true);
  const [selectedPositions, setSelectedPositions] = useState([]); // empty = all
  const [selectedDentistIds, setSelectedDentistIds] = useState([]); // practitioner filter, empty = all
  const [tipOpen, setTipOpen] = useState(false);
  const [actionToast, setActionToast] = useState(null);

  // Ref to the grid body for calculating time from cursor position
  const gridRef = useRef(null);

  // Multi-drag: ref to get selected bookings from CalendarGrid
  const getSelectedBookingsRef = useRef(() => []);

  // `action` = { label, run }: a link in the toast (e.g. Open after Book again); such a toast stays longer.
  const showToast = (msg, type = 'success', action) => {
    setActionToast({ msg, type, action });
    setTimeout(() => setActionToast(null), action ? 8000 : 3000);
  };


  const {
    calendarData: loadedData, setCalendarData, error, attendanceMap, blocksAvailable, transfersAvailable,
    fetchData, refreshCalendar, handleDentistReorder, handleChairReorder,
  } = useCalendarData({ branchId, currentDate, viewMode });

  // Demo decoration for board items with no real data yet (VITE_CALENDAR_DEMO_DATA=true only; the same object comes back when off).
  const demoOn = isDemoOn();
  const agentsPaused = demoOn && demoAgentsPaused();
  const calendarData = useMemo(() => withDemo(loadedData, demoOn, { agentsPaused }), [loadedData, demoOn, agentsPaused]);

  // Available position options for filter (from treatment staff only)
  const calendarPositionOptions = useMemo(() => {
    if (!calendarData?.dentists) return [];
    const positions = new Set();
    calendarData.dentists.forEach(t => {
      if (t.is_treatment_staff !== false && t.position) {
        t.position.split('/').forEach(p => positions.add(p.trim()));
      }
    });
    return Array.from(positions).sort();
  }, [calendarData?.dentists]);

  // Filter dentists for calendar display (hide absent/leave)
  const filteredDentists = useMemo(() => {
    if (!calendarData?.dentists) return [];
    let list = calendarData.dentists;
    list = list.filter(t => !attendanceMap[t.id]);
    if (showTreatmentOnly) {
      list = list.filter(t => t.is_treatment_staff !== false);
    }
    if (selectedPositions.length > 0) {
      list = list.filter(t => t.position && t.position.split('/').some(p => selectedPositions.includes(p.trim())));
    }
    if (selectedDentistIds.length > 0) list = list.filter(t => selectedDentistIds.includes(t.id));
    return list;
  }, [calendarData?.dentists, showTreatmentOnly, selectedPositions, selectedDentistIds, attendanceMap, currentDate]);

  // Practitioner filter choices (treatment staff)
  const practitioners = useMemo(() => (calendarData?.dentists || []).filter(t => t.is_treatment_staff !== false).map(t => ({ id: t.id, name: t.name })), [calendarData?.dentists]);

  // Absent / on-leave dentists (hidden from columns) for the toolbar "N away" summary
  const awayList = useMemo(() => {
    if (!calendarData?.dentists) return [];
    return Object.entries(attendanceMap)
      .map(([id, status]) => ({ id, status, name: calendarData.dentists.find(t => t.id === id)?.name }))
      .filter(a => a.name);
  }, [attendanceMap, calendarData?.dentists]);

  const {
    sensors, activeDragId, activeDragBooking, activeDragBlock, overSlotData, isRescheduling, pendingReassign, setPendingReassign,
    handleDragStart, handleDragMove, handleDragOver, handleDragEnd, handleDragCancel, handleConfirmReassign,
  } = useCalendarDnd({ calendarData, setCalendarData, columnMode, refreshCalendar, showToast, gridRef, getSelectedBookingsRef });

  const {
    selectedBooking, setSelectedBooking, modalOpen, previewBooking, quickGuardRef, bookingGuardRef, blockGuardRef,
    quickCreateSlot, retargetRequest, draftGhost, setDraftGhost,
    choiceMenuSlot, setChoiceMenuSlot, addBlockSlot, setAddBlockSlot, editingBlock, setEditingBlock,
    blockDeleteRequest, setBlockDeleteRequest, lastBlockWasChairOnly,
    transferModalTarget, setTransferModalTarget, editingTransferDentist, setEditingTransferDentist,
    transferCancelRequest, setTransferCancelRequest, blockPanelOpen, blockRetarget,
    treatmentsCache, treatmentsLoading, rebookSource, rebookFallback, rebookCardRef,
    openQuickCreateForSlot, handleNewBooking, handleDragCreate, handleEmptySlotClick, handleConfirmTransferCancel,
    handleDeleteManualBlock, handleResizeManualBlock, handleQuickCreateClose, handleQuickCreateSubmit, handleRebookStart, handleRebookCancel,
    runThroughPanelGuard, openOnlyPanel, handleBookingClick, refreshOpenBooking, handleModalClose,
  } = useCalendarPanels({ branchId, currentDate, calendarData, refreshCalendar, blocksAvailable, showToast, gridRef });

  const {
    handleStatusUpdate, handleCheckIn, handleReschedule, handleAssignDentist, handleBookingResize, handleEditBooking, handleApplyDiscount, handleRecordPayment,
  } = useBookingActions({ showToast, refreshCalendar, selectedBooking, setSelectedBooking, getSelectedBookingsRef, staffLabel });

  // Auto-refresh every 60s. Paused while any modal/panel/drag/confirm is active
  // (the tab-hidden skip lives in the hook). fetchData swaps calendarData in place,
  // so scroll position, popovers and the hover label are untouched.
  const autoRefreshPaused = modalOpen || blockPanelOpen || !!activeDragId || isRescheduling || !!quickCreateSlot
    || !!pendingReassign || !!rebookSource || !!choiceMenuSlot || !!addBlockSlot || !!editingBlock || !!blockDeleteRequest
    || !!transferModalTarget || !!editingTransferDentist || !!transferCancelRequest;
  useAutoRefresh(refreshCalendar, { intervalMs: 60000, enabled: !!branchId && !autoRefreshPaused });

  // ── Navigation ─────────────────────────────────────────────

  const overlapOccurrences = useMemo(() => [...(calendarData?.blockOccurrences || []), ...(calendarData?.transferOccurrences || [])], [calendarData]);
  const goToday = () => setCurrentDate(todayStr());
  const goPrev = () => setCurrentDate(addDays(currentDate, -getStepDays(viewMode)));
  const goNext = () => setCurrentDate(addDays(currentDate, getStepDays(viewMode)));

  // Deep link `?view=calendar&booking=<id>` (patient chart / panel / Spotlight): jump to the booking's day and open its panel.
  // The param is stripped first so a reload or Back doesn't reopen it.
  const [searchParams, setSearchParams] = useSearchParams();
  const deepLinkBookingId = searchParams.get('booking');
  useEffect(() => {
    if (!deepLinkBookingId || !branchId) return;
    const next = new URLSearchParams(searchParams);
    next.delete('booking');
    setSearchParams(next, { replace: true });
    fetchBookingById(deepLinkBookingId).then(({ data, error: err }) => {
      if (err || !data || (data.branch_id && data.branch_id !== branchId)) {
        showToast(err || !data ? 'That booking could not be found.' : 'That booking is at a different branch.', 'error');
        return;
      }
      setCurrentDate(data.date);
      handleBookingClick(transformBooking(data));
    });
  }, [deepLinkBookingId, branchId]); // eslint-disable-line react-hooks/exhaustive-deps

  useGoTodaySignal(goToday);
  const canCreate = profile?.role !== 'admin_viewer'; // read-only viewers never create bookings
  useCalendarShortcuts({ goToday, goPrev, goNext, setViewMode, handleNewBooking: canCreate ? handleNewBooking : () => {}, setTipOpen });

  // ── Needs attention strip (today's unassigned / not confirmed, from the data already loaded) ──
  const today = todayStr();
  // The strip is about today when today is on screen; otherwise about the day being viewed.
  const todayVisible = today >= currentDate && today <= addDays(currentDate, viewMode === '4day' ? 3 : 0);
  const attentionDate = todayVisible ? today : currentDate;
  const attention = useMemo(() => attentionCounts(calendarData?.bookings, attentionDate), [calendarData?.bookings, attentionDate]);
  const viewState = calendarViewState({ error, calendarData });
  const isPractitioner = profile?.role === 'practitioner';
  // Demo only: Saturdays are closed (no open-days data exists yet), so the board's closed-day card can be seen.
  const closedDay = demoOn && viewMode === 'day' && new Date(`${currentDate}T00:00:00`).getDay() === 6;

  // Assign: open the booking's panel (same path as the deep link), jumping to its day first.
  const openBookingById = (id) => fetchBookingById(id).then(({ data }) => {
    if (!data) { showToast('That booking could not be found.', 'error'); return; }
    setCurrentDate(data.date);
    handleBookingClick(transformBooking(data));
  });

  // See who: scroll to the first Pending card and ring it for 2 s.
  const [seeWhoId, setSeeWhoId] = useState(null);
  const handleSeeWho = (id) => setSeeWhoId(id);
  useEffect(() => {
    if (!seeWhoId || !calendarData) return undefined;
    const el = document.querySelector(`[data-booking-key="${CSS.escape(seeWhoId)}"]`);
    if (!el) return undefined; // not rendered yet (day still loading): runs again when the data lands
    el.scrollIntoView({ block: 'center', behavior: 'smooth' });
    const prev = { outline: el.style.outline, outlineOffset: el.style.outlineOffset };
    el.style.outline = '3px solid #1b1b1b';
    el.style.outlineOffset = '2px';
    const t = setTimeout(() => { el.style.outline = prev.outline; el.style.outlineOffset = prev.outlineOffset; setSeeWhoId(null); }, 2000);
    return () => clearTimeout(t);
  }, [seeWhoId, calendarData]);

  // ── Dentist/chair column reorder ────────────────────────────
  // Gates both onDentistReorder and onChairReorder below. Branch-scoped:
  // staff can rearrange columns for their own branch only.
  const canReorderDentists = ['staff', 'manager', 'admin'].includes(profile?.role);

  // ── Derived data ───────────────────────────────────────────

  const dentistsForModal = useMemo(() =>
    calendarData
      ? calendarData.dentists
          .filter(t => t.is_treatment_staff !== false && !attendanceMap[t.id])
          .map(t => ({
            id: t.id,
            name: t.name,
            gender: t.gender,
            specialties: t.specialties || [],
          }))
      : [],
    [calendarData, attendanceMap]
  );

  return (
    <>
      <DndContext
        sensors={sensors}
        collisionDetection={pointerWithin}
        onDragStart={handleDragStart}
        onDragMove={handleDragMove}
        onDragOver={handleDragOver}
        onDragEnd={handleDragEnd}
        onDragCancel={handleDragCancel}
      >
        <div className="bg-[#f1f1f1] overflow-clip flex flex-col h-full">
          {agentsPaused && <AgentsPausedBanner />}
          <div className="flex flex-col flex-1 min-h-0 px-4 pt-6 pb-8 gap-6">
          <CalendarToolbar
            staffLabel={staffLabel}
            staffLabelPlural={staffLabelPlural}
            locationLabel={locationLabel}
            enableChairs={enableChairs}
            columnMode={columnMode}
            setColumnMode={setColumnMode}
            awayList={awayList}
            currentDate={currentDate}
            setCurrentDate={setCurrentDate}
            viewMode={viewMode}
            setViewMode={setViewMode}
            goToday={goToday}
            goPrev={goPrev}
            goNext={goNext}
            tipOpen={tipOpen}
            setTipOpen={setTipOpen}
            showTreatmentOnly={showTreatmentOnly}
            setShowTreatmentOnly={setShowTreatmentOnly}
            selectedPositions={selectedPositions}
            setSelectedPositions={setSelectedPositions}
            calendarPositionOptions={calendarPositionOptions}
            practitioners={practitioners}
            selectedDentistIds={selectedDentistIds}
            setSelectedDentistIds={setSelectedDentistIds}
            futureViews={demoOn}
            onFutureView={(label) => showToast(`${label} view is coming soon.`, 'info')}
            onNewBooking={canCreate ? handleNewBooking : undefined}
            branchId={branchId}
          />

          {!closedDay && <AttentionStrip
            counts={attention}
            late={calendarData?.demo?.late || null}
            askedTwice={!!calendarData?.demo?.askedTwice}
            agentsPaused={agentsPaused}
            dayLabel={todayVisible ? 'today' : 'this day'}
            checking={viewState === 'loading'}
            onAssign={openBookingById}
            onSeeWho={handleSeeWho}
            onLateAction={() => showToast('Demo only: the running-late message is not built yet.', 'info')}
          />}
          {!closedDay && viewState === 'empty' && <EmptyDayNote label={viewMode === '4day' ? 'in these 4 days' : currentDate === today ? 'today' : 'on this day'} />}

          {/* Main content area: Grid */}
          <div className="flex flex-1 min-h-0 overflow-clip">
            {/* Calendar grid */}
            <div className={`flex-1 min-w-0 overflow-x-auto md:overflow-clip ${!closedDay && (viewState === 'ready' || viewState === 'empty') ? 'rounded-xl border border-black/[0.08] bg-surface' : ''}`}>
              {closedDay ? (
                <ClosedDayCard
                  label={new Date(`${currentDate}T00:00:00`).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' })}
                  closedText="This branch is closed on Saturdays. Bookings made online for a closed day are refused."
                  nextLabel="Go to Monday"
                  onNext={() => setCurrentDate(addDays(currentDate, 2))}
                  onHours={() => showToast('Demo only: opening hours are changed in Settings.', 'info')}
                />
              ) : viewState === 'error' ? (
                <CalendarError
                  dayLabel={todayVisible ? 'today' : 'this day'}
                  onRetry={() => fetchData(currentDate, currentDate)}
                  onOpenList={isPractitioner ? undefined : () => setSearchParams({ view: 'bookings' })}
                />
              ) : calendarData ? (
                <CalendarGrid
                  pickMode={!!rebookSource}
                  dentists={filteredDentists}
                  chairs={calendarData.chairs || []}
                  bookings={calendarData.bookings}
                  branchHours={calendarData.branchHours}
                  attendanceMap={attendanceMap}
                  checkedOutByDentistAndDate={calendarData.checkedOutByDentistAndDate}
                  onBookingClick={handleBookingClick}
                  onBookingResize={handleBookingResize}
                  onMultiDrag={(getter) => { getSelectedBookingsRef.current = getter; }}
                  onEmptySlotClick={canCreate ? handleEmptySlotClick : undefined}
                  currentDate={currentDate}
                  viewMode={viewMode}
                  columnMode={columnMode}
                  activeDragId={activeDragId}
                  gridRef={gridRef}
                  freezeUnassigned={freezeUnassigned}
                  onToggleFreezeUnassigned={() => setFreezeUnassigned(prev => !prev)}
                  onDentistReorder={canReorderDentists ? handleDentistReorder : undefined}
                  onChairReorder={canReorderDentists ? handleChairReorder : undefined}
                  blockOccurrences={calendarData.blockOccurrences}
                  overlapOccurrences={overlapOccurrences}
                  onDragCreate={canCreate ? handleDragCreate : undefined}
                  onDeleteManualBlock={setBlockDeleteRequest}
                  onResizeManualBlock={handleResizeManualBlock}
                  draftGhost={(quickCreateSlot || blockPanelOpen) && !draftGhost?.hidden ? draftGhost : null}
                  selectedBookingId={modalOpen ? (selectedBooking?.bookingId || previewBooking?.bookingId || previewBooking?.id || null) : null}
                  onEditManualBlock={(range) => runThroughPanelGuard(() => openOnlyPanel(() => setEditingBlock({ blockId: range.blockId, day: range.day })))}
                  onEditTransfer={transfersAvailable ? (col) => runThroughPanelGuard(() => openOnlyPanel(() => setEditingTransferDentist({ id: col.id, name: col.name }))) : undefined}
                  onCancelScheduledTransfer={transfersAvailable ? (col) => setTransferCancelRequest({ kind: 'scheduled', col }) : undefined}
                  onCancelActiveTransfer={transfersAvailable ? (col) => setTransferCancelRequest({ kind: 'active', col }) : undefined}
                />
              ) : (
                <CalendarSkeleton />
              )}
            </div>

            {/* Quick-create: docked at lg+ (shrinks the calendar), overlay below */}
            <QuickCreatePanel
              slotInfo={quickCreateSlot}
              treatments={treatmentsCache}
              treatmentsLoading={treatmentsLoading}
              dentists={(calendarData?.dentists || []).filter(t => t.is_treatment_staff !== false && !attendanceMap[t.id])}
              chairs={calendarData?.chairs || []}
              bookings={calendarData?.bookings || []}
              onClose={handleQuickCreateClose}
              onSubmit={handleQuickCreateSubmit}
              branchId={branchId}
              branchHours={calendarData?.branchHours}
              retarget={retargetRequest}
              onDraftChange={setDraftGhost}
              columnMode={columnMode}
              allDentists={calendarData?.dentists || []}
              guardRef={quickGuardRef}
            />
          </div>

          {!closedDay && <CalendarLegend canCreate={canCreate} agentEntry={demoOn} />}
          </div>
        </div>

        <DragPreviewOverlay activeDragBlock={activeDragBlock} activeDragBooking={activeDragBooking} overSlotData={overSlotData} />
      </DndContext>

      {/* Reschedule / Book again: pick a time (bar, ghost, cursor card). Esc opens the form instead (useCalendarPanels). */}
      {rebookSource && <RebookOverlay source={rebookSource} gridRef={gridRef} onCancel={handleRebookCancel} />}

      {/* Booking Action Modal */}
      <BookingActionModal
        variant="panel"
        isOpen={modalOpen}
        previewBooking={previewBooking}
        onRefreshBooking={refreshOpenBooking}
        guardRef={bookingGuardRef}
        onClose={handleModalClose}
        booking={selectedBooking}
        dentists={dentistsForModal}
        chairs={calendarData?.chairs || []}
        treatments={treatmentsCache || []}
        onUpdateStatus={handleStatusUpdate}
        onCheckIn={handleCheckIn}
        onRescheduleBooking={handleReschedule}
        onAssignDentist={handleAssignDentist}
        onRecordPayment={handleRecordPayment}
        onApplyDiscount={handleApplyDiscount}
        onEditBooking={handleEditBooking}
        onCreateBooking={handleQuickCreateSubmit}
        onRebookStart={handleRebookStart}
        branchHours={calendarData?.branchHours}
        defaultNewBookingMode={rebookFallback ? (rebookFallback === 'reschedule' ? 'reschedule' : 'rebook') : null}
        userRole={profile?.role || 'staff'}
      />

      {/* Toast */}
      {actionToast && (
        <div className={`fixed bottom-6 left-1/2 transform -translate-x-1/2 z-toast px-5 py-3 rounded-spa-lg spa-shadow-elevated animate-fade-in flex items-center space-x-2 ${
          actionToast.type === 'error' ? 'bg-error text-white' :
          actionToast.type === 'info' ? 'bg-blue-500 text-white' :
          'bg-success text-white'
        }`}>
          <Icon name={actionToast.type === 'error' ? 'AlertCircle' : actionToast.type === 'info' ? 'Clock' : 'CheckCircle'} size={16} />
          <span className="font-body font-body-medium text-sm">{actionToast.msg}</span>
          {actionToast.action && (
            <button type="button" onClick={() => { actionToast.action.run(); setActionToast(null); }} className="ml-2 font-body font-semibold text-sm underline underline-offset-2">{actionToast.action.label}</button>
          )}
        </div>
      )}

      {/* Empty-slot choice menu — add further options (e.g. 3c "Transfer staff") to this array */}
      {choiceMenuSlot && (
        <EmptySlotChoiceMenu
          x={choiceMenuSlot.clientX}
          y={choiceMenuSlot.clientY}
          onClose={() => setChoiceMenuSlot(null)}
          options={[
            { key: 'booking', label: 'Add booking', icon: 'CalendarPlus', onSelect: () => openQuickCreateForSlot(choiceMenuSlot) },
            { key: 'block', label: 'Add block', icon: 'Ban', onSelect: () => openOnlyPanel(() => setAddBlockSlot(choiceMenuSlot)) },
            // Transfer is a dentist-column action for managers/admins only (the RPC enforces it too).
            ...(transfersAvailable && choiceMenuSlot.colType === 'dentist' && ['manager', 'admin'].includes(profile?.role) ? [{
              key: 'transfer',
              label: 'Transfer dentist',
              icon: 'ArrowRightLeft',
              onSelect: () => openOnlyPanel(() => setTransferModalTarget({
                dentistId: choiceMenuSlot.colId,
                dentistName: choiceMenuSlot.colName,
                defaultDate: choiceMenuSlot.day,
                defaultTime: `${String(choiceMenuSlot.hour).padStart(2, '0')}:${String(choiceMenuSlot.minute).padStart(2, '0')}`,
              })),
            }] : []),
          ]}
        />
      )}

      {transferModalTarget && (
        <TransferFromCalendarModal
          variant="panel"
          guardRef={blockGuardRef}
          onDraftChange={setDraftGhost}
          dentistId={transferModalTarget.dentistId}
          dentistName={transferModalTarget.dentistName}
          currentBranchId={branchId}
          defaultDate={transferModalTarget.defaultDate}
          defaultTime={transferModalTarget.defaultTime}
          onClose={() => setTransferModalTarget(null)}
          onSuccess={({ applied, startDate, startTime } = {}) => {
            const name = transferModalTarget.dentistName;
            setTransferModalTarget(null);
            showToast(applied === false
              ? `${name}'s transfer is scheduled for ${startTime ? `${startDate} at ${startTime}` : startDate} — it hasn't happened yet.`
              : `${name} transferred.`);
            refreshCalendar();
          }}
        />
      )}

      {editingTransferDentist && (
        <TransferManagementModal
          variant="panel"
          guardRef={blockGuardRef}
          onDraftChange={setDraftGhost}
          dentistId={editingTransferDentist.id}
          dentistName={editingTransferDentist.name}
          currentBranchId={branchId}
          defaultStartDate={currentDate}
          onClose={() => setEditingTransferDentist(null)}
          onSuccess={(message) => {
            setEditingTransferDentist(null);
            if (message) showToast(message);
            refreshCalendar();
          }}
        />
      )}

      {transferCancelRequest && (
        <BlockScopeDialog
          title={transferCancelRequest.kind === 'scheduled'
            ? `Cancel ${transferCancelRequest.col.name}'s scheduled transfer?`
            : `Cancel ${transferCancelRequest.col.name}'s transfer and bring them back now?`}
          recurring={false}
          confirmLabel={transferCancelRequest.kind === 'scheduled' ? 'Cancel transfer' : 'Bring back now'}
          onCancel={() => setTransferCancelRequest(null)}
          onChoose={handleConfirmTransferCancel}
        />
      )}

      {addBlockSlot && (
        <AddBlockModal
          variant="panel"
          guardRef={blockGuardRef}
          onDraftChange={setDraftGhost}
          retarget={blockRetarget}
          bookings={calendarData?.bookings || []}
          branchHours={calendarData?.branchHours}
          branchId={branchId}
          slotInfo={addBlockSlot}
          dentists={calendarData?.dentists || []}
          chairs={calendarData?.chairs || []}
          onClose={() => setAddBlockSlot(null)}
          onSuccess={() => {
            const hiddenInThisView = columnMode === 'dentist' && lastBlockWasChairOnly.current;
            setAddBlockSlot(null);
            showToast(hiddenInThisView ? 'Block added. Switch to Chair view to see it.' : 'Block added.');
            refreshCalendar();
          }}
          onChairOnlyChange={(v) => { lastBlockWasChairOnly.current = v; }}
        />
      )}

      {editingBlock && (
        <EditBlockModal
          variant="panel"
          guardRef={blockGuardRef}
          onDraftChange={setDraftGhost}
          retarget={blockRetarget}
          bookings={calendarData?.bookings || []}
          branchHours={calendarData?.branchHours}
          blockId={editingBlock.blockId}
          occurrenceDate={editingBlock.day}
          dentists={calendarData?.dentists || []}
          chairs={calendarData?.chairs || []}
          onClose={() => setEditingBlock(null)}
          onSuccess={() => {
            setEditingBlock(null);
            showToast('Block updated.');
            refreshCalendar();
          }}
        />
      )}

      {blockDeleteRequest && (
        <BlockScopeDialog
          title="Remove block"
          verb="removed"
          recurring={!!blockDeleteRequest.seriesId}
          onCancel={() => setBlockDeleteRequest(null)}
          onChoose={(scope) => {
            const req = blockDeleteRequest;
            setBlockDeleteRequest(null);
            handleDeleteManualBlock({ blockId: req.blockId, day: req.day, scope });
          }}
        />
      )}

      {pendingReassign && (
        <ReassignConfirmDialog
          pendingReassign={pendingReassign}
          calendarData={calendarData}
          staffLabel={staffLabel}
          locationLabel={locationLabel}
          onCancel={() => setPendingReassign(null)}
          onConfirm={handleConfirmReassign}
        />
      )}
    </>
  );
};

export default OperationalCalendar;
