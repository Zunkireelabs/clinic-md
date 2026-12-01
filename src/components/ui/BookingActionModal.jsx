import React, { useState, useEffect, useMemo, useCallback, useRef } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate, useParams } from 'react-router-dom';
import Button from './Button';
import CustomSelect from './CustomSelect';
import PaymentModal from './PaymentModal';
import ConfirmDialog from './ConfirmDialog';
import Icon from '../AppIcon';
import { fetchRelatedUnpaidBookings, fetchBookingCreator, fetchDiscountApprovers, fetchDueHolderNames, getCustomerOutstandingBalance, fetchMembershipForBooking, fetchCustomerReferralForBooking, resolveCustomerReferralReward } from '../../services/api';
import { excludeRelatedFromPreviousDue } from '../../services/bookingTransformers';
import { useBranch } from '../../contexts/BranchContext';
import { useAiConsultationEnabled } from '../../hooks/useAiConsultationEnabled';
import { getExtendOptions } from '../../utils/treatmentVariants';
import { canOpenConsultation } from '../../utils/consultationLoadError';
import SidePanel from './SidePanel';
import { getBookingStatusColors } from '../../utils/bookingStatusColors';
import { useBlockOverlap } from '../../hooks/useBlockOverlap';

import DetailsTab from './bookingPanel/DetailsTab';
import AssignTab from './bookingPanel/AssignTab';
import DiscountTab from './bookingPanel/DiscountTab';
import { isSameSlot, ALREADY_THERE, TIME_PASSED } from './bookingPanel/rebookPlacement';
import { ExtendBody, BookingFormBody, bookingFormHeader, bookingFormSubmitLabel } from './bookingPanel/PanelForms';
import PaymentTab from './bookingPanel/PaymentTab';
import HistoryTab from './bookingPanel/HistoryTab';
import ExtendAndNewBookingPanels from './bookingPanel/ExtendAndNewBookingPanels';
import { BOOKING_PANEL_WIDTH, getPanelSubline } from './bookingPanel/panelFormat';
import { panelPermissions } from './bookingPanel/panelPermissions';
import { useAuth } from '../../contexts/AuthContext';
import { isPastSlot, hasBookingStarted, getCheckInState, getArrival, getDiscountView, getBookingFlags, getDiscountLimits, resolveDiscountRows, getDiscountSummary } from './bookingPanel/panelLogic';

const BookingActionModal = ({
  isOpen = false,
  onClose,
  booking = null,
  dentists = [],
  chairs = [],
  treatments = [],
  onAssignDentist,
  onUpdateStatus,
  onCheckIn,
  onRescheduleBooking,
  onRecordPayment,
  onApplyDiscount,
  onEditBooking,
  onCreateBooking,
  onRebookStart,
  branchHours,
  defaultNewBookingMode,
  userRole = 'staff',
  // variant: 'modal' (default, centered dialog — every other caller) | 'panel' (docked SidePanel, used by the calendar).
  variant = 'modal',
  previewBooking = null,   // panel only: the calendar card's already-known data, shown while the full booking loads
  onRefreshBooking,        // panel only: re-fetch the open booking after an in-place action (status change)
  guardRef,                // panel only: parent calls guardRef.current(action) to run `action` through the dirty guard
}) => {
  const aiConsultationOn = useAiConsultationEnabled(); // build flag AND this clinic's AI switch
  const { branchId } = useBranch();
  const { profile } = useAuth();
  const navigate = useNavigate();
  const { orgSlug } = useParams();
  const [activeTab, setActiveTab] = useState('details');
  const [historyMissing, setHistoryMissing] = useState(false); // migration 041's booking_history isn't in this database: hide the tab
  const [selectedDentists, setSelectedDentists] = useState([]);
  const [dentistSearch, setDentistSearch] = useState('');
  const [selectedChair, setSelectedChair] = useState('');
  const [notes, setNotes] = useState('');
  const [isLoading, setIsLoading] = useState(false);
  const [showPaymentModal, setShowPaymentModal] = useState(false);
  const [paymentSubmitting, setPaymentSubmitting] = useState(false);
  const [actionError, setActionError] = useState(null);
  const [pendingStatus, setPendingStatus] = useState(null); // 'cancelled' | 'no show' while confirm dialog is open

  // Edit mode state
  const [isEditing, setIsEditing] = useState(false);
  const [editForm, setEditForm] = useState({});
  const [editError, setEditError] = useState(null);
  const [referredByOpen, setReferredByOpen] = useState(false);

  // Discount state
  const [discountType, setDiscountType] = useState('percentage');
  const [discountValue, setDiscountValue] = useState('');
  const [discountReason, setDiscountReason] = useState('');
  const [discountError, setDiscountError] = useState(null);
  const [discountSuccess, setDiscountSuccess] = useState(false);
  // Approver routing when a discount exceeds the user's limit
  const [approvers, setApprovers] = useState([]);
  const [selectedApprover, setSelectedApprover] = useState('');
  // Per-row discount override: { [bookingId]: '10' } — lets each selected treatment get its
  // own rate instead of the shared discountValue prorated/applied across the whole selection.
  const [rowDiscountOverrides, setRowDiscountOverrides] = useState({});

  // Add another treatment / Rebook state
  const [newBookingMode, setNewBookingMode] = useState(null); // 'add-treatment' | 'rebook' | null
  const [newBookingForm, setNewBookingForm] = useState({});
  const [newBookingError, setNewBookingError] = useState(null);
  const [newBookingSubmitting, setNewBookingSubmitting] = useState(false);

  // Who created this booking (lazy-loaded on open)
  const [creator, setCreator] = useState(null);
  const [customerReferral, setCustomerReferral] = useState(null);
  const [rewardAmount, setRewardAmount] = useState('');
  const [rewardSubmitting, setRewardSubmitting] = useState(false);
  const [rewardError, setRewardError] = useState(null);

  // Discount tab: same-day related bookings for combined discount application
  const [relatedBookings, setRelatedBookings] = useState([]);
  const [dueHolderSuggestions, setDueHolderSuggestions] = useState([]);
  const [selectedDiscountIds, setSelectedDiscountIds] = useState(new Set()); // includes current booking ID by default

  // Previous due: this customer's outstanding balance from earlier visits (any date),
  // separate from `relatedBookings` (same-day treatments, used by the Discount tab).
  // Pre-selected by default so it's bundled into payment automatically.
  const [previousDueBookings, setPreviousDueBookings] = useState([]);
  const [selectedPreviousDueIds, setSelectedPreviousDueIds] = useState(new Set());

  // This customer's membership wallet, if any — re-fetched every time the
  // Payment tab opens so the balance shown is always current, not cached
  // from whenever this booking was first loaded.
  const [membership, setMembership] = useState(null);

  // Load due-holder name suggestions for the split-payment typeahead.
  useEffect(() => {
    if (!showPaymentModal) return;
    let cancelled = false;
    fetchDueHolderNames(branchId).then(({ data }) => {
      if (!cancelled && Array.isArray(data)) setDueHolderSuggestions(data);
    });
    return () => { cancelled = true; };
  }, [showPaymentModal, branchId]);

  // Pre-select current dentists/chair when booking changes or assign tab opens
  useEffect(() => {
    if (booking) {
      const ids = booking.dentists?.length > 0
        ? booking.dentists.map(t => t.id)
        : (booking.dentist?.id ? [booking.dentist.id] : []);
      setSelectedDentists(ids);
      setSelectedChair(booking.chairId || '');
    }
  }, [booking?.bookingId]);

  // Reset edit state when booking changes
  useEffect(() => {
    setIsEditing(false);
    setEditError(null);
    setActionError(null);
    setDentistSearch('');
    setNewBookingMode(null);
    setNewBookingError(null);
    setNewBookingForm({});
    setNewBookingSubmitting(false);
  }, [booking?.bookingId]);

  // Fetch related unpaid bookings when payment tab opens
  useEffect(() => {
    if ((activeTab === 'payment' || activeTab === 'discount') && booking) {
      const relatedPromise = fetchRelatedUnpaidBookings({
        customerName: booking.customerName,
        date: booking.date,
        excludeBookingId: booking.bookingId,
      });
      const duePromise = (activeTab === 'payment' && booking?.customerPhone)
        ? getCustomerOutstandingBalance({
            customerPhone: booking.customerPhone,
            branchId,
            excludeBookingId: booking.bookingId,
          })
        : Promise.resolve({ data: { bookings: [] } });

      Promise.all([relatedPromise, duePromise]).then(([relatedResult, dueResult]) => {
        const related = relatedResult.data || [];
        setRelatedBookings(related);
        setSelectedDiscountIds(new Set([booking.bookingId]));
        setSelectedApprover('');
        setDiscountSuccess(false);
        setRowDiscountOverrides({});

        if (activeTab === 'payment') {
          // Exclude any booking already shown under "Related Treatments" — a real
          // booking_group_id sibling that's unpaid always also matches
          // getCustomerOutstandingBalance's phone-wide criteria, so without this it would be
          // double-counted in the Grand Total (see BK-20260908-0011/-0012 incident).
          const bookings = excludeRelatedFromPreviousDue(dueResult.data?.bookings, related);
          setPreviousDueBookings(bookings);
          // Auto-bundled by default — staff can uncheck individual items.
          setSelectedPreviousDueIds(new Set(bookings.map(b => b.bookingId)));
        }
      }).catch(err => {
        console.error('[BookingActionModal] related/previous-due bookings fetch failed:', err.message);
        if (activeTab === 'payment') {
          setPreviousDueBookings([]);
          setSelectedPreviousDueIds(new Set());
        }
      });
    } else if (activeTab === 'payment') {
      setPreviousDueBookings([]);
      setSelectedPreviousDueIds(new Set());
    }
    if (activeTab === 'payment' && booking?.bookingId) {
      fetchMembershipForBooking(booking.bookingId).then(result => {
        setMembership(result.data || null);
      });
    } else if (activeTab === 'payment') {
      setMembership(null);
    }
  }, [activeTab, booking?.bookingId, booking?.paymentStatus, booking?.customerPhone, branchId]);

  // Load who created this booking when the modal opens
  useEffect(() => {
    if (isOpen && booking?.bookingId) {
      fetchBookingCreator(booking.bookingId).then(result => setCreator(result.data || null));
    } else {
      setCreator(null);
    }
  }, [isOpen, booking?.bookingId]);

  // Load the customer-to-customer referral attached to this booking (if this is
  // the referred customer's first booking) — distinct from the legacy free-text
  // referredBy field below.
  useEffect(() => {
    if (isOpen && booking?.bookingId) {
      fetchCustomerReferralForBooking(booking.bookingId).then(result => setCustomerReferral(result.data || null));
    } else {
      setCustomerReferral(null);
    }
  }, [isOpen, booking?.bookingId]);

  // Reset the reward picker each time a different booking's pending referral is shown
  useEffect(() => {
    setRewardAmount('');
    setRewardError(null);
  }, [customerReferral?.referralId]);

  const handleResolveReferralReward = async () => {
    if (!customerReferral?.referralId) return;
    setRewardSubmitting(true);
    setRewardError(null);
    try {
      const { error } = await resolveCustomerReferralReward({
        referralId: customerReferral.referralId,
        rewardType: 'wallet',
        rewardAmount: rewardAmount ? Number(rewardAmount) : null,
        rewardCatalogId: null,
      });
      if (error) {
        setRewardError(error.message || 'Failed to save reward. Please try again.');
        return;
      }
      const refreshed = await fetchCustomerReferralForBooking(booking.bookingId);
      setCustomerReferral(refreshed.data || null);
    } catch (err) {
      setRewardError(err?.message || 'Failed to save reward. Please try again.');
    } finally {
      setRewardSubmitting(false);
    }
  };

  // Load eligible approvers the first time the discount tab is opened
  useEffect(() => {
    if (isOpen && activeTab === 'discount' && approvers.length === 0) {
      fetchDiscountApprovers().then(result => setApprovers(result.data || []));
    }
  }, [isOpen, activeTab]);

  // Auto-open rebook form when triggered via Escape fallback
  useEffect(() => {
    if (defaultNewBookingMode && booking) {
      openNewBookingForm(defaultNewBookingMode);
    }
  }, [defaultNewBookingMode, booking?.bookingId]);

  const tabs = [
    { id: 'details', label: 'Details', labelFull: 'Booking Details', icon: 'FileText' },
    { id: 'assign', label: 'Assigned', labelFull: 'Assigned', icon: 'UserCheck' },
    { id: 'discount', label: 'Discount', labelFull: 'Discount', icon: 'Percent' },
    { id: 'payment', label: 'Payment', labelFull: 'Payment', icon: 'CreditCard' }
  ];

  // Treatment preview when editing
  const selectedTreatment = useMemo(() => {
    if (!isEditing || !editForm.treatmentId || !treatments?.length) return null;
    return treatments.find(s => s.id === editForm.treatmentId);
  }, [isEditing, editForm.treatmentId, treatments]);

  // Manual-block overlap warnings (client-side, warn-only): editing the date/time, and the
  // Reschedule/Rebook/Add-treatment form. Both disable their save button while overlapping.
  const currentDurationMin = parseInt(booking?.duration, 10) || 60;
  const bookingDentistIds = (booking?.dentists || []).map((d) => d.id);
  const { message: editBlockMsg } = useBlockOverlap(branchId, {
    date: editForm.date,
    startTime: editForm.startTime,
    durationMinutes: selectedTreatment?.duration_minutes || currentDurationMin,
    dentistIds: bookingDentistIds,
    chairId: booking?.chairId || null,
  }, !!isEditing);
  const newTreatment = (treatments || []).find((t) => t.id === newBookingForm.treatmentId);
  const { message: newBookingBlockMsg } = useBlockOverlap(branchId, {
    date: newBookingForm.date,
    startTime: newBookingForm.startTime,
    durationMinutes: newTreatment?.duration_minutes || currentDurationMin,
    dentistId: newBookingForm.dentistId || null,
    dentistIds: newBookingForm.dentistId ? [newBookingForm.dentistId] : (newBookingMode && newBookingMode !== 'add-treatment' ? bookingDentistIds : []),
    chairId: newBookingForm.chairId || (newBookingMode && newBookingMode !== 'add-treatment' ? booking?.chairId || null : null),
  }, !!newBookingMode);

  // Extend-duration options (same treatment, category, longer duration)
  const [showExtendPanel, setShowExtendPanel] = useState(false);
  const extendPanelRef = useRef(null);
  const [extendError, setExtendError] = useState(null);
  const [extendSubmitting, setExtendSubmitting] = useState(false);
  const [extendChoiceId, setExtendChoiceId] = useState(null);

  const currentTreatmentObj = useMemo(() => {
    if (!booking?.treatmentId || !treatments?.length) return null;
    return treatments.find(s => s.id === booking.treatmentId) || null;
  }, [booking?.treatmentId, treatments]);

  const extendOptions = useMemo(
    () => getExtendOptions(currentTreatmentObj, treatments),
    [currentTreatmentObj, treatments]
  );

  const extendChoice = extendOptions.find((o) => o.id === extendChoiceId) || extendOptions[0] || null; // the radio's value; the first version until one is picked

  // Auto-scroll to the extend panel once it renders, so the option list is
  // immediately visible instead of hidden below the fold.
  useEffect(() => {
    if (showExtendPanel && extendPanelRef.current) {
      extendPanelRef.current.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
  }, [showExtendPanel]);

  // Same auto-scroll for the Add another treatment / Rebook panel.
  const newBookingPanelRef = useRef(null);
  useEffect(() => {
    if (newBookingMode && newBookingPanelRef.current) {
      newBookingPanelRef.current.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
  }, [newBookingMode]);

  const handleExtendTreatment = async (option) => {
    if (!booking || !onEditBooking) return;
    setExtendError(null);
    setExtendSubmitting(true);
    try {
      const result = await onEditBooking(booking.bookingId, { treatmentId: option.id });
      if (result?.error) {
        setExtendError(result.error.message || 'Failed to extend treatment.');
      } else {
        setShowExtendPanel(false);
      }
    } catch (error) {
      setExtendError('An unexpected error occurred.');
    } finally {
      setExtendSubmitting(false);
    }
  };

  const startEditing = () => {
    setEditForm({
      customerName: booking.customerName || '',
      customerPhone: booking.customerPhone || '',
      treatmentId: booking.treatmentId || '',
      date: booking.date || '',
      startTime: booking.startTime ? booking.startTime.slice(0, 5) : booking.time || '',
      specialRequests: booking.specialRequests || '',
      referredBy: booking.referredBy || '',
    });
    setEditError(null);
    setIsEditing(true);
  };

  const cancelEditing = () => {
    setIsEditing(false);
    setEditError(null);
  };

  const handleSaveEdit = async () => {
    if (!booking || !onEditBooking) return;
    setEditError(null);

    if (!editForm.customerName.trim()) {
      setEditError('Customer name is required.');
      return;
    }
    if (editBlockMsg) return;

    setIsLoading(true);
    try {
      const result = await onEditBooking(booking.bookingId, {
        customerName: editForm.customerName.trim(),
        customerPhone: editForm.customerPhone.trim() || null,
        treatmentId: editForm.treatmentId || undefined,
        date: editForm.date || undefined,
        startTime: editForm.startTime ? editForm.startTime + ':00' : undefined,
        specialRequests: editForm.specialRequests.trim() || null,
        referredBy: (editForm.referredBy || '').trim() || null,
      });
      if (result?.error) {
        setEditError(result.error.message || 'Failed to update booking.');
      } else {
        setIsEditing(false);
      }
    } catch (error) {
      setEditError('An unexpected error occurred.');
    } finally {
      setIsLoading(false);
    }
  };

  // ── Time options for new booking forms ──
  const timeOptions = useMemo(() => {
    const [openH] = (branchHours?.openTime || '09:00:00').split(':').map(Number);
    const [closeH, closeM] = (branchHours?.closeTime || '21:00:00').split(':').map(Number);
    const opts = [];
    for (let h = openH; h <= closeH; h++) {
      for (let m = 0; m < 60; m += 15) {
        if (h === closeH && m > closeM) break;
        opts.push(`${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`);
      }
    }
    // Reschedule: the booking's own time is always an option, so the field is prefilled even when it is off the 15-minute grid.
    const cur = (booking?.startTime || booking?.time || '').slice(0, 5);
    if (newBookingMode === 'reschedule' && cur && !opts.includes(cur)) { opts.push(cur); opts.sort(); }
    // Reschedule and Book again can't go back in time. Add a treatment can (something already done today).
    if (newBookingMode === 'reschedule' || newBookingMode === 'rebook') return opts.filter((t) => !isPastSlot(newBookingForm.date, t) || (newBookingMode === 'reschedule' && t === cur && booking?.date === newBookingForm.date)); // the booking's own time stays so the field is prefilled
    return opts;
  }, [branchHours, newBookingMode, booking?.startTime, booking?.time, booking?.date, newBookingForm.date]);

  const format12h = (time24) => {
    const [h, m] = time24.split(':').map(Number);
    const suffix = h >= 12 ? 'pm' : 'am';
    const h12 = h === 0 ? 12 : h > 12 ? h - 12 : h;
    return `${h12}:${String(m).padStart(2, '0')}${suffix}`;
  };

  const openNewBookingForm = (mode) => {
    const today = new Date().toISOString().slice(0, 10);
    const moving = mode === 'reschedule';   // starts on the booking's current time, practitioner and chair
    setNewBookingForm({
      treatmentId: mode === 'add-treatment' ? '' : (booking.treatmentId || ''),
      date: mode === 'rebook' ? '' : (booking.date || today),
      startTime: moving ? (booking.startTime ? booking.startTime.slice(0, 5) : (booking.time || '')) : '',
      dentistId: moving && bookingDentistIds.length === 1 ? bookingDentistIds[0] : '',
      chairId: moving ? (booking.chairId || '') : '',
    });
    setNewBookingError(null);
    setNewBookingSubmitting(false);
    setNewBookingMode(mode);
  };

  // Reschedule MOVES this booking (act_booking_reschedule); Book again and Add a treatment create a new one (createBooking).
  const submitReschedule = async () => {
    if (!newBookingForm.date || !newBookingForm.startTime) { setNewBookingError('Please pick a date and a time.'); return; }
    if (newBookingBlockMsg) return;
    const dId = newBookingForm.dentistId && newBookingForm.dentistId !== bookingDentistIds[0] ? newBookingForm.dentistId : undefined;
    if (isPastSlot(newBookingForm.date, newBookingForm.startTime) && !isSameSlot(booking, { date: newBookingForm.date, startTime: newBookingForm.startTime })) { setNewBookingError(TIME_PASSED); return; }
    if (isSameSlot(booking, { date: newBookingForm.date, startTime: newBookingForm.startTime, dentistId: dId, chairId: newBookingForm.chairId && newBookingForm.chairId !== booking.chairId ? newBookingForm.chairId : undefined })) { setNewBookingError(ALREADY_THERE); return; }
    setNewBookingSubmitting(true);
    setNewBookingError(null);
    try {
      const err = await onRescheduleBooking(booking.bookingId, {
        date: newBookingForm.date, startTime: newBookingForm.startTime,
        dentistId: newBookingForm.dentistId && newBookingForm.dentistId !== bookingDentistIds[0] ? newBookingForm.dentistId : undefined,
        chairId: newBookingForm.chairId && newBookingForm.chairId !== booking.chairId ? newBookingForm.chairId : undefined,
      });
      if (err) setNewBookingError(err); else setNewBookingMode(null);
    } catch (e) {
      setNewBookingError(e?.message || 'Unexpected error. Please try again.');
    } finally {
      setNewBookingSubmitting(false);
    }
  };

  const handleNewBookingSubmit = async () => {
    if (newBookingMode === 'reschedule') { if (booking && onRescheduleBooking) await submitReschedule(); return; }
    if (!booking || !onCreateBooking) return;
    if (!newBookingForm.treatmentId) {
      setNewBookingError('Please select a treatment.');
      return;
    }
    if (!newBookingForm.date) {
      setNewBookingError('Please select a date.');
      return;
    }
    if (!newBookingForm.startTime) {
      setNewBookingError('Please select a time.');
      return;
    }
    if (newBookingMode === 'rebook' && isPastSlot(newBookingForm.date, newBookingForm.startTime)) { setNewBookingError(TIME_PASSED); return; }
    if (newBookingBlockMsg) return;

    setNewBookingSubmitting(true);
    setNewBookingError(null);

    try {
      const result = await onCreateBooking({
        treatmentId: newBookingForm.treatmentId,
        customerName: booking.customerName,
        customerPhone: booking.customerPhone || null,
        bookingDate: newBookingForm.date,
        bookingTime: newBookingForm.startTime,
        dentistId: newBookingForm.dentistId || null,
        chairId: newBookingForm.chairId || null,
      });

      if (result) {
        setNewBookingError(result);
      } else {
        setNewBookingMode(null);
        onClose();
      }
    } catch (err) {
      setNewBookingError(err?.message || 'Unexpected error. Please try again.');
    } finally {
      setNewBookingSubmitting(false);
    }
  };

  const handleAssignDentist = async () => {
    if (!booking) return;

    setIsLoading(true);
    setActionError(null);
    try {
      if (onAssignDentist) {
        await onAssignDentist(booking.bookingId, selectedDentists, notes, selectedChair || null);
      }
      onClose();
    } catch (error) {
      setActionError(error?.message || 'Assignment failed. Please try again.');
    } finally {
      setIsLoading(false);
    }
  };

  // Patient check in / undo (migration 041). The panel stays open on the refreshed booking.
  const handleCheckIn = async (undo = false) => {
    if (!booking || !onCheckIn) return;
    setIsLoading(true);
    setActionError(null);
    try {
      await onCheckIn(booking.bookingId, undo);
      await onRefreshBooking?.(booking.bookingId);
    } catch (error) {
      setActionError(error?.message || 'Check in failed. Please try again.');
    } finally {
      setIsLoading(false);
    }
  };

  const handleStatusUpdate = async (newStatus, reason) => {
    if (!booking) return;
    setIsLoading(true);
    setActionError(null);
    try {
      if (onUpdateStatus) {
        await onUpdateStatus(booking.bookingId, newStatus, reason);
      }
      setPendingStatus(null);
      // Starting the visit drops the doctor straight into the consultation.
      if (newStatus === 'in-progress' && aiConsultationOn && canOpenConsultation(userRole) && orgSlug) {
        onClose();
        navigate(`/${orgSlug}/bookings/${booking.bookingId}/consultation`);
      } else if (variant === 'panel') {
        // The panel stays open on the updated booking instead of closing.
        await onRefreshBooking?.(booking.bookingId);
      } else {
        onClose();
      }
    } catch (error) {
      setActionError(error?.message || 'Status update failed. Please try again.');
    } finally {
      setIsLoading(false);
    }
  };

  const handlePaymentConfirm = async ({ tenders, additionalAllocations, dueHolderName, notes: paymentNotes }) => {
    if (!booking || !onRecordPayment) return { error: { message: 'No payment handler available.' } };
    setPaymentSubmitting(true);
    try {
      const result = await onRecordPayment(booking.bookingId, { tenders, dueHolderName, notes: paymentNotes });
      if (result?.error) return result;

      // Pay each bundled previous-due booking with its own allocated tenders
      // (PaymentModal splits the entered amount across bookings and methods).
      for (const alloc of (additionalAllocations || [])) {
        await onRecordPayment(alloc.bookingId, { tenders: alloc.tenders, notes: paymentNotes });
      }

      // Stay open on the Payment tab (rather than closing the whole modal) so
      // staff immediately see the refreshed status, balance, and — for members —
      // the updated wallet amount, instead of having to reopen the booking.
      setShowPaymentModal(false);
      setSelectedPreviousDueIds(new Set());
      return result;
    } finally {
      setPaymentSubmitting(false);
    }
  };

  // ── Panel variant: dirty guard + overflow menu ───────────────────────────────────────────
  const isPanel = variant === 'panel';
  const [panelConfirm, setPanelConfirm] = useState(null); // { type: 'close' | 'switch', action? }
  const [moreOpen, setMoreOpen] = useState(false);
  const moreRef = useRef(null);
  // Two-column Customer | Treatment layout only when the panel body is >= 520px wide (container-based, not viewport-based).
  const bodyRef = useRef(null);
  const [wideBody, setWideBody] = useState(false);
  // Footer width, to collapse the lowest-priority visible actions into ⋯ so the footer never wraps.
  const footerRef = useRef(null);
  const [footerW, setFooterW] = useState(0);
  useEffect(() => {
    if (!isPanel || !booking) return undefined;
    const ro = new ResizeObserver(() => {
      if (bodyRef.current) setWideBody(bodyRef.current.getBoundingClientRect().width >= 520);
      if (footerRef.current) setFooterW(footerRef.current.getBoundingClientRect().width);
    });
    if (bodyRef.current) ro.observe(bodyRef.current);
    if (footerRef.current) ro.observe(footerRef.current);
    return () => ro.disconnect();
  }, [isPanel, booking?.bookingId]);
  const bookingDentistIdsStr = booking
    ? (booking.dentists?.length > 0 ? booking.dentists.map(t => t.id) : (booking.dentist?.id ? [booking.dentist.id] : [])).slice().sort().join(',')
    : '';
  const isDirty = !!booking && (
    isEditing || !!newBookingMode || showExtendPanel
    || !!String(discountValue || '').trim() || !!String(discountReason || '').trim()
    || (selectedDentists.slice().sort().join(',') !== bookingDentistIdsStr)
    || ((selectedChair || '') !== (booking.chairId || ''))
  );
  useEffect(() => {
    if (!guardRef) return undefined;
    guardRef.current = (action) => {
      if (isPanel && isDirty) setPanelConfirm({ type: 'switch', action });
      else action();
    };
    return () => { guardRef.current = null; };
  });
  useEffect(() => { if (historyMissing && activeTab === 'history') setActiveTab('details'); }, [historyMissing, activeTab]);
  useEffect(() => { setPanelConfirm(null); setMoreOpen(false); if (booking) setActiveTab('details'); }, [booking?.bookingId]);
  useEffect(() => {
    if (!moreOpen) return undefined;
    const onDown = (e) => { if (moreRef.current && !moreRef.current.contains(e.target)) setMoreOpen(false); };
    document.addEventListener('mousedown', onDown);
    return () => document.removeEventListener('mousedown', onDown);
  }, [moreOpen]);
  const requestPanelClose = () => {
    if (isDirty) setPanelConfirm({ type: 'close' });
    else onClose?.();
  };

  if (!isOpen) return null;
  if (!booking) {
    // Panel opens instantly from the card's known data; skeleton rows stand in for the rest while it loads.
    if (!isPanel) return null;
    const pv = previewBooking || {};
    const pvStatusLabel = String(pv.status || '').toLowerCase();
    const pvColors = getBookingStatusColors(pvStatusLabel === 'in-progress' ? 'In-Progress' : pvStatusLabel === 'no show' ? 'No Show' : pvStatusLabel.charAt(0).toUpperCase() + pvStatusLabel.slice(1));
    // Same tree shape as the loaded panel (fragment > SidePanel) so switching bookings doesn't remount/re-animate it.
    return (
      <>
      <SidePanel
        isOpen
        width={BOOKING_PANEL_WIDTH}
        onClose={onClose}
        title={(
          <span className="flex items-center gap-2 min-w-0">
            <span className="truncate">{pv.customerName || 'Booking'}</span>
            {pv.status && <span className="px-2 py-0.5 rounded-full text-[11px] font-medium capitalize shrink-0" style={{ backgroundColor: pvColors.fill, color: pvColors.text }}>{pvStatusLabel.replace('-', ' ')}</span>}
          </span>
        )}
      >
        <div className="p-5 space-y-5" aria-busy="true">
          <div>
            <p className="text-[13px] text-text-primary">{pv.treatmentName || pv.treatment || ''}</p>
            <p className="text-[13px] text-text-secondary mt-0.5">{[pv.date, pv.startTime && pv.endTime ? `${pv.startTime.slice(0, 5)}–${pv.endTime.slice(0, 5)}` : ''].filter(Boolean).join(' · ')}</p>
          </div>
          {[0, 1, 2, 3].map((i) => (
            <div key={i} className="space-y-2 animate-pulse">
              <div className="h-3 w-24 bg-gray-100 rounded-sm" />
              <div className="h-4 w-full bg-gray-100 rounded-sm" />
              <div className="h-4 w-2/3 bg-gray-100 rounded-sm" />
            </div>
          ))}
        </div>
      </SidePanel>
      {null}
      </>
    );
  }

  const flags = getBookingFlags(booking);
  const perm = panelPermissions(userRole, booking, profile?.dentist_id);
  const { isTerminal, isLocked, isSettled, isTreatmentStarted, rebookLabel, primaryStatusTarget } = flags;
  // Role limits (CMD-224) fold into the same flags every button already reads, so no button needs its own role check.
  const isMutationBlocked = flags.isMutationBlocked || !perm.canEdit;
  const isAssignmentBlocked = flags.isAssignmentBlocked || !perm.canEdit;
  const nextStatuses = perm.canStatus ? flags.nextStatuses : [];
  const canPay = flags.canPay && perm.canCollect;
  const canDiscount = flags.canDiscount && perm.canDiscount;
  const discountReadOnly = !perm.canDiscount;

  // Self-service chairs (Jacuzzi/Sauna/Steam) don't need a dentist to start — driven by
  // chairs.requires_dentist, not a hardcoded chair/branch list.
  const selectedChairObj = chairs.find(r => r.id === selectedChair);
  const isDentistOptional = selectedChairObj?.requires_dentist === false;

  const { limitLabel: discountLimitLabel, hardCap: DISCOUNT_HARD_CAP, maxPercent: discountMaxPercent } = getDiscountLimits(userRole);

  // --- Discount tab: per-row resolution ---
  // Every checked booking (current + related) resolves to a discount either from its own
  // rowDiscountOverrides entry (e.g. Facial=10%, Massage=15%, Package=20%), or — when left
  // blank — from the shared discountType/discountValue, prorated across the "pooled"
  // (non-overridden) checked bookings for a fixed NPR amount so the pool's total discount
  // equals discountValue exactly. Percentage needs no pooling: the same % applied to each
  // booking's own base already sums to that % of the combined total.
  const checkedRowIds = [booking.bookingId, ...relatedBookings.map(rb => rb.id)].filter(id => selectedDiscountIds.has(id));
  const rowBases = { [booking.bookingId]: booking.baseAmount || 0 };
  relatedBookings.forEach(rb => { rowBases[rb.id] = Number(rb.base_amount || 0); });
  const { overriddenRowIds, pooledBase, resolveRow: resolveRowDiscount } = resolveDiscountRows({
    checkedRowIds, rowBases, overrides: rowDiscountOverrides, discountType, discountValue,
  });
  const setRowOverride = (id, val) => setRowDiscountOverrides(prev => ({ ...prev, [id]: val }));
  const clearRowOverride = (id) => setRowDiscountOverrides(prev => {
    const next = { ...prev };
    delete next[id];
    return next;
  });

  // Re-read this customer's same-day siblings (after an apply or remove, so the Discount tab shows their new state).
  const reloadRelated = async () => {
    const r = await fetchRelatedUnpaidBookings({ customerName: booking.customerName, date: booking.date, excludeBookingId: booking.bookingId });
    setRelatedBookings(r.data || []);
  };

  const handleApplyDiscount = async () => {
    if (!booking || !onApplyDiscount) return;
    setDiscountError(null);
    setDiscountSuccess(false);

    if (checkedRowIds.length === 0) {
      setDiscountError('Select at least one treatment.');
      return;
    }
    const rowPlans = checkedRowIds.map(id => ({ id, ...resolveRowDiscount(id) }));
    if (rowPlans.some(r => !(r.value > 0))) {
      setDiscountError('Enter a discount value for every selected treatment.');
      return;
    }
    if (!discountReason.trim()) {
      setDiscountError('Reason is required.');
      return;
    }

    // Hard ceiling: staff requests capped at 50%, manager/admin can apply up to 100%.
    const hardCeiling = DISCOUNT_HARD_CAP;
    const maxRowEffPercent = Math.max(...rowPlans.map(r => r.effPercent));
    if (maxRowEffPercent > hardCeiling) {
      setDiscountError(`Discount cannot exceed ${hardCeiling}%.`);
      return;
    }

    // If ANY row exceeds the role's direct-apply limit, the whole batch routes to one approver.
    // TEMPORARY: staff limit raised 15% -> 50%, see the discountMaxPercent note above.
    const maxPercent = discountMaxPercent;
    const exceedsLimit = maxRowEffPercent > maxPercent;

    if (exceedsLimit && !selectedApprover) {
      setDiscountError('Select a manager or admin to send this discount request to.');
      return;
    }

    setIsLoading(true);
    try {
      let lastResult = null;
      let failed = false;

      for (const row of rowPlans) {
        const result = await onApplyDiscount(row.id, {
          discountType: discountType === 'percentage' ? 'percentage' : 'fixed',
          discountValue: discountType === 'percentage' ? row.value : row.amount,
          discountReason: discountReason.trim(),
          requestedTo: exceedsLimit ? selectedApprover : undefined
        });
        lastResult = result;
        if (result?.error) { failed = true; break; }
      }

      if (failed) {
        setDiscountError(lastResult?.error?.message || 'Failed to apply discount.');
      } else if (lastResult?.data?.isPending) {
        setDiscountSuccess('pending');
        setDiscountValue('');
        setDiscountReason('');
        setSelectedApprover('');
        setRowDiscountOverrides({});
      } else {
        setDiscountSuccess('approved');
        setDiscountValue('');
        setDiscountReason('');
        setRowDiscountOverrides({});
      }
      if (!failed) await reloadRelated();
    } catch (error) {
      setDiscountError('An unexpected error occurred.');
    } finally {
      setIsLoading(false);
    }
  };

  const {
    effPercent: discountEffPercent, hasInput: discountHasInput, exceedsCap: discountExceedsCap,
    exceedsLimit: discountExceedsLimit, previewAmount: previewDiscountAmount,
  } = getDiscountSummary({ checkedRowIds, resolveRow: resolveRowDiscount, limits: { hardCap: DISCOUNT_HARD_CAP, maxPercent: discountMaxPercent } });
  const selectedApproverName = approvers.find(a => a.id === selectedApprover)?.fullName || '';

  const inputClasses = 'w-full px-3 py-2 border border-border rounded-spa bg-surface text-text-primary text-sm focus:ring-2 focus:ring-primary focus:border-primary spa-transition-fast';


  // ── Panel variant: header title, primary footer action, overflow menu ─────────────────────
  const statusKey = booking.status === 'in-progress' ? 'In-Progress' : booking.status === 'no show' ? 'No Show' : booking.status.charAt(0).toUpperCase() + booking.status.slice(1);
  const statusColors = getBookingStatusColors(statusKey);
  const formHeader = newBookingMode ? bookingFormHeader(booking, newBookingMode) : null; // Add a treatment / Book again / Reschedule own the whole sheet
  const panelTitle = (
    <span className="block min-w-0">
      <span className="block truncate text-[20px] font-semibold leading-tight">{formHeader ? formHeader.title : booking.customerName}</span>
      <span className="block truncate text-[13px] font-normal text-text-secondary mt-0.5">{formHeader ? formHeader.sub : getPanelSubline(booking)}</span>
    </span>
  );

  const checkInState = getCheckInState(booking);
  const arrival = getArrival(booking);
  // Primary next action for the booking's status; everything else lives in the "⋯" overflow.
  const primaryAction = (() => {
    if (isLocked) return null;
    if (!perm.canStatus && !canPay) return null;
    if (booking.status === 'pending' && perm.canStatus) return { key: 'confirm', label: 'Confirm', run: () => handleStatusUpdate('confirmed') };
    // Pending shows Confirm; Check in appears once it is Confirmed, today, and the patient has not arrived yet (migration 041).
    if (checkInState === 'check-in' && onCheckIn && perm.canCheckIn) return { key: 'checkin', label: 'Check in', run: () => handleCheckIn(false) };
    if (booking.status === 'confirmed' && perm.canStatus) return { key: 'start', label: 'Start', run: () => handleStatusUpdate('in-progress') };
    if (booking.status === 'in-progress' && perm.canStatus) return { key: 'complete', label: 'Complete', run: () => handleStatusUpdate('completed') };
    if (canPay) return { key: 'pay', label: 'Collect payment', run: () => { setActiveTab('payment'); setShowPaymentModal(true); } };
    return null;
  })();
  // Footer order (board CalFrontDeskPanel): primary · Reschedule · Open chart · ⋯. Lower priorities collapse into ⋯ first; disabled ones show only in ⋯.
  const openChart = booking.customerId && orgSlug ? () => navigate(`/${orgSlug}/patients/${booking.customerId}`) : null;
  // Reschedule MOVES this booking, Book again CREATES a new one. On the calendar both start pick-a-time mode (onRebookStart with the mode);
  // where there is no grid (Bookings list, lookup) Book again opens the form, and Reschedule is not offered.
  const bookAgain = onCreateBooking && perm.canEdit && !isEditing ? { key: 'rebook', label: 'Book again', icon: 'CalendarClock', run: () => (onRebookStart ? onRebookStart(booking, 'again') : (setActiveTab('details'), openNewBookingForm('rebook'))) } : null;
  const reschedule = onRescheduleBooking && perm.canEdit && !isEditing && !isTerminal && !isLocked ? { key: 'reschedule', label: 'Reschedule', icon: 'CalendarClock', run: () => (onRebookStart ? onRebookStart(booking, 'reschedule') : (setActiveTab('details'), openNewBookingForm('reschedule'))) } : null;
  const secondaryVisible = [
    aiConsultationOn && booking.status === 'in-progress' && canOpenConsultation(userRole) && orgSlug && !isEditing && { key: 'consult', label: 'Consultation', icon: 'Mic', run: () => navigate(`/${orgSlug}/bookings/${booking.bookingId}/consultation`) },
    reschedule,
    openChart && !isEditing && { key: 'chart', label: 'Open chart', icon: 'FileText', run: openChart },
  ].filter(Boolean);
  // Fit: footer width minus the ⋯ button, the primary action and gaps; each button's width is estimated from its label.
  const primaryW = primaryAction ? 24 + primaryAction.label.length * 7.5 : 0;
  let budget = (footerW || 600) - 36 - 8 - primaryW - 8;
  const shownKeys = [];
  secondaryVisible.forEach((it) => {
    const w = 28 + it.label.length * 7 + 8;
    if (budget >= w) { shownKeys.push(it.key); budget -= w; } else budget = -1; // once one doesn't fit, lower priorities collapse too
  });
  const visibleSecondary = secondaryVisible.filter((it) => shownKeys.includes(it.key));
  const noShowGated = !hasBookingStarted(booking);
  const overflowItems = [
    ...secondaryVisible.filter((it) => !shownKeys.includes(it.key)),
    bookAgain,
    onCreateBooking && perm.canEdit && !isEditing && { key: 'add', label: 'Add a treatment', icon: 'PlusCircle', run: () => { setActiveTab('details'); openNewBookingForm('add-treatment'); } },
    perm.canEdit && !isTerminal && !isLocked && extendOptions.length > 0 && { key: 'extend', label: 'Extend', icon: 'Timer', run: () => { setActiveTab('details'); setShowExtendPanel(true); } },
    onEditBooking && !isMutationBlocked && !isEditing && { key: 'edit', label: 'Edit details', icon: 'Pencil', run: () => { setActiveTab('details'); startEditing(); } },
    onEditBooking && perm.canEdit && isMutationBlocked && !isEditing && !isTerminal && { key: 'edit', label: 'Edit details', icon: 'Pencil', disabled: true, reason: isLocked ? 'Booking is locked (day closed)' : isSettled ? 'Paid bookings can\'t be edited' : 'Locked once treatment has started', run: () => {} },
    canPay && primaryAction?.key !== 'pay' && { key: 'pay', label: 'Collect payment', icon: 'CreditCard', run: () => { setActiveTab('payment'); setShowPaymentModal(true); } },
    // Other status transitions that aren't the primary action (e.g. Pending → Start isn't valid, so only no-show/cancel remain).
    ...nextStatuses
      .filter((st) => st !== 'cancelled' && st !== 'no show' && st !== primaryStatusTarget)
      .map((st) => ({ key: `st-${st}`, label: st === 'in-progress' ? 'Start' : st.charAt(0).toUpperCase() + st.slice(1), icon: 'ArrowRight', run: () => handleStatusUpdate(st) })),
    perm.canStatus && !isTerminal && !isLocked && nextStatuses.includes('no show') && { key: 'noshow', label: 'Mark no-show', icon: 'UserX', disabled: noShowGated, reason: "Available after the booking's scheduled time", run: () => setPendingStatus('no show') },
    perm.canStatus && !isTerminal && !isLocked && nextStatuses.includes('cancelled') && { key: 'cancel', label: 'Cancel booking', icon: 'XCircle', danger: true, run: () => setPendingStatus('cancelled') },
  ].filter(Boolean);

  const primaryBtn = 'h-9 px-4 shrink-0 text-[13px] font-body font-body-medium bg-[#1b1b1b] text-white rounded-spa hover:opacity-90 disabled:opacity-50 spa-transition-fast whitespace-nowrap';
  const panelFooter = panelConfirm ? (
    <div key="confirm" role="alertdialog" aria-label="Unsaved changes" className="flex items-center gap-3">
      <p className="flex-1 min-w-0 text-[13px] text-text-primary">Discard unsaved changes?</p>
      <button type="button" onClick={() => setPanelConfirm(null)} className="h-9 px-3 text-[13px] font-body font-body-medium border border-border rounded-spa hover:bg-background spa-transition-fast whitespace-nowrap">Keep editing</button>
      <button
        type="button"
        onClick={() => { const c = panelConfirm; setPanelConfirm(null); if (c.type === 'switch') c.action?.(); else onClose?.(); }}
        className="h-9 px-3 text-[13px] font-body font-body-medium bg-text-primary text-white rounded-spa hover:opacity-90 spa-transition-fast whitespace-nowrap"
      >
        Discard
      </button>
    </div>
  ) : isPanel && newBookingMode ? (
    <div key="form-actions" className="flex items-center gap-2 flex-nowrap whitespace-nowrap">
      <button type="button" onClick={handleNewBookingSubmit} disabled={newBookingSubmitting || !!newBookingBlockMsg || (newBookingMode !== 'add-treatment' && !(newBookingForm.date && newBookingForm.startTime))} className={primaryBtn}>{bookingFormSubmitLabel(newBookingMode, newBookingForm, format12h)}</button>
      <button type="button" onClick={() => setNewBookingMode(null)} className="h-9 px-3 shrink-0 text-[13px] font-body font-body-medium text-text-primary rounded-spa hover:bg-background spa-transition-fast whitespace-nowrap">Cancel</button>
    </div>
  ) : isPanel && showExtendPanel ? (
    <div key="extend-actions" className="flex items-center gap-2 flex-nowrap whitespace-nowrap">
      <button type="button" onClick={() => extendChoice && handleExtendTreatment(extendChoice)} disabled={extendSubmitting || !extendChoice} className={primaryBtn}>{extendChoice ? `Extend to ${extendChoice.duration_minutes} min` : 'Extend'}</button>
      <button type="button" onClick={() => setShowExtendPanel(false)} className="h-9 px-3 shrink-0 text-[13px] font-body font-body-medium text-text-primary rounded-spa hover:bg-background spa-transition-fast whitespace-nowrap">Cancel</button>
    </div>
  ) : isPanel && activeTab === 'history' ? (
    <div key="history-actions" className="flex items-center gap-2">
      <button type="button" onClick={requestPanelClose} className="h-9 px-3 shrink-0 text-[13px] font-body font-body-medium text-text-primary border border-border rounded-spa hover:bg-background spa-transition-fast whitespace-nowrap">Close</button>
    </div>
  ) : isPanel && activeTab === 'discount' ? (
    <div key="discount-actions" className="flex items-center gap-2 flex-nowrap whitespace-nowrap">
      {(() => {
        const { view } = getDiscountView(booking, relatedBookings);
        const plainBtn = 'h-9 px-3 shrink-0 text-[13px] font-body font-body-medium text-text-primary rounded-spa hover:bg-background spa-transition-fast whitespace-nowrap';
        const neutralBtn = 'h-9 px-3 shrink-0 text-[13px] font-body font-body-medium text-text-primary border border-border rounded-spa hover:bg-background spa-transition-fast whitespace-nowrap';
        if (view === 'closed' || discountReadOnly) return <button type="button" onClick={requestPanelClose} className={neutralBtn}>Close</button>;
        const applyDisabled = isLoading || checkedRowIds.length === 0 || checkedRowIds.some((id) => !(resolveRowDiscount(id).value > 0)) || !discountReason.trim()
          || discountExceedsCap || (discountExceedsLimit && !selectedApprover);
        return (
          <>
            <button type="button" onClick={handleApplyDiscount} disabled={applyDisabled} className={primaryBtn}>{discountExceedsLimit ? 'Send for approval' : (checkedRowIds.length > 1 ? `Apply to ${checkedRowIds.length} treatments` : 'Apply discount')}</button>
            <button type="button" onClick={() => { setDiscountValue(''); setDiscountReason(''); setSelectedApprover(''); setRowDiscountOverrides({}); setDiscountError(null); setActiveTab('details'); }} className={plainBtn}>Cancel</button>
            <span className="flex-1" />
            {!discountExceedsLimit && <span className="text-[12px] text-text-secondary">You can give up to {discountLimitLabel} without approval</span>}
          </>
        );
      })()}
    </div>
  ) : (
    <div key="actions" ref={footerRef} className="flex items-center gap-2 flex-nowrap whitespace-nowrap">
      {isEditing && activeTab === 'details' ? (
        <>
          <div className="flex-1" />
          <Button variant="outline" size="sm" onClick={cancelEditing}>Cancel</Button>
          <button type="button" onClick={handleSaveEdit} disabled={isLoading || !!editBlockMsg} className={primaryBtn}>Save changes</button>
        </>
      ) : (
        <>
          {activeTab !== 'assign' && primaryAction && (
            <button type="button" onClick={primaryAction.run} disabled={isLoading} className={primaryBtn}>{primaryAction.label}</button>
          )}
          {visibleSecondary.map((it) => (
            <button
              key={it.key}
              type="button"
              onClick={it.run}
              className="h-9 px-3 flex items-center gap-1.5 text-[13px] font-body font-body-medium text-text-primary border border-border rounded-spa hover:bg-background spa-transition-fast shrink-0 whitespace-nowrap"
            >
              {it.label}
            </button>
          ))}
          <div className="flex-1" />
          <div className="relative shrink-0" ref={moreRef}>
            <button
              type="button"
              aria-label="More actions"
              aria-haspopup="menu"
              aria-expanded={moreOpen}
              onClick={() => setMoreOpen((v) => !v)}
              disabled={overflowItems.length === 0}
              className="h-9 w-9 flex items-center justify-center border border-border rounded-spa text-text-secondary hover:bg-background spa-transition-fast disabled:opacity-40"
            >
              <Icon name="MoreHorizontal" size={16} />
            </button>
            {moreOpen && (
              <div role="menu" className="absolute bottom-full right-0 mb-1 w-56 bg-surface border border-border rounded-spa-lg shadow-spa-elevated py-1 z-dropdown">
                {overflowItems.map((it) => (
                  <button
                    key={it.key}
                    type="button"
                    role="menuitem"
                    disabled={it.disabled}
                    title={it.disabled ? it.reason : undefined}
                    onClick={() => { setMoreOpen(false); it.run(); }}
                    className={`w-full flex items-center gap-2 px-3 h-9 text-[13px] font-body text-left hover:bg-background disabled:opacity-40 ${it.danger ? 'text-error' : 'text-text-primary'}`}
                  >
                    <Icon name={it.icon} size={14} className={it.danger ? 'text-error' : 'text-text-tertiary'} />
                    <span>{it.label}</span>
                  </button>
                ))}
              </div>
            )}
          </div>
          {activeTab === 'assign' && !isAssignmentBlocked ? (
            <button type="button" onClick={handleAssignDentist} disabled={isLoading || (selectedDentists.length === 0 && !isDentistOptional)} className={primaryBtn}>Save assignment</button>
          ) : null}
        </>
      )}
    </div>
  );

  // Equal-fit tab bar for the panel: never scrolls horizontally.
  // Details · Payment · Discount · History. Dentists is no longer a tab: Practitioner › "change" opens it, and it shows here only while open.
  const panelTabs = [
    { id: 'details', label: 'Details' },
    ...(perm.canSeeMoney ? [{ id: 'payment', label: 'Payment' }, { id: 'discount', label: 'Discount' }] : []),
    ...(historyMissing ? [] : [{ id: 'history', label: 'History' }]),
    ...(activeTab === 'assign' ? [{ id: 'assign', label: 'Practitioner' }] : []),
  ];
  const panelTabsNode = (
    <div className="sticky top-0 z-10 bg-surface border-b border-border">
      <nav className="flex gap-5 px-5" role="tablist" aria-label="Booking sections">
        {panelTabs.map((tab) => (
          <button
            key={tab.id}
            type="button"
            role="tab"
            aria-selected={activeTab === tab.id}
            onClick={() => { setActiveTab(tab.id); setActionError(null); if (tab.id !== 'details') setIsEditing(false); }}
            className={`h-10 inline-flex items-center text-[13px] border-b-2 -mb-px spa-transition-fast whitespace-nowrap ${
              activeTab === tab.id ? 'border-[#1b1b1b] text-text-primary font-semibold' : 'border-transparent text-text-secondary font-medium hover:text-text-primary'
            }`}
          >
            {tab.label}
          </button>
        ))}
      </nav>
    </div>
  );

  const tabsNode = (
    <>
          {/* Tabs - Horizontal scroll on mobile with padding for last item visibility */}
          <div className={isPanel ? 'border-b border-border shrink-0 sticky top-0 z-10 bg-surface' : 'border-b border-border shrink-0'}>
            <nav className={`flex overflow-x-auto scrollbar-hide gap-1 sm:gap-6 ${isPanel ? 'pl-3' : 'pl-4 sm:pl-6'}`}>
              {tabs.map((tab, index) => (
                <button
                  key={tab.id}
                  onClick={() => {
                    setActiveTab(tab.id);
                    setActionError(null);
                    if (tab.id !== 'details') setIsEditing(false);
                  }}
                  className={`flex items-center gap-1.5 sm:gap-2 py-3 sm:py-4 px-3 sm:px-1 border-b-2 spa-transition-fast whitespace-nowrap shrink-0 min-h-touch ${
                    index === tabs.length - 1 ? 'mr-4 sm:mr-6' : ''
                  } ${
                    activeTab === tab.id
                      ? 'border-primary text-primary bg-primary/5 sm:bg-transparent rounded-t-lg sm:rounded-none'
                      : 'border-transparent text-text-secondary hover:text-text-primary'
                  }`}
                >
                  <Icon name={tab.icon} size={16} />
                  {/* Short label on mobile, full on desktop */}
                  <span className="font-body font-body-medium text-sm sm:hidden">{tab.label}</span>
                  <span className="font-body font-body-medium text-sm hidden sm:inline">{tab.labelFull}</span>
                </button>
              ))}
            </nav>
          </div>

    </>
  );

  const ctx = {
    DISCOUNT_HARD_CAP,
    actionError,
    aiConsultationOn,
    approvers,
    booking,
    canDiscount,
    discountReadOnly,
    canCheckIn: perm.canCheckIn,
    canStatus: perm.canStatus,
    canPay,
    chairs,
    checkedRowIds,
    clearRowOverride,
    creator,
    customerReferral,
    dentistSearch,
    dentists,
    discountEffPercent,
    discountError,
    discountExceedsCap,
    discountExceedsLimit,
    discountLimitLabel,
    discountMaxPercent,
    discountReason,
    discountSuccess,
    discountType,
    discountValue,
    editBlockMsg,
    editError,
    editForm,
    extendError,
    extendOptions,
    extendChoice,
    setExtendChoiceId,
    extendPanelRef,
    extendSubmitting,
    format12h,
    handleApplyDiscount,
    handleExtendTreatment,
    handleNewBookingSubmit,
    handleResolveReferralReward,
    handleStatusUpdate,
    inputClasses,
    arrival,
    checkInState,
    handleCheckIn,
    reloadRelated,
    isAssignmentBlocked,
    isDentistOptional,
    isEditing,
    isLoading,
    isLocked,
    isMutationBlocked,
    readOnly: !perm.canEdit,
    isPanel,
    isSettled,
    isTerminal,
    isTreatmentStarted,
    membership,
    navigate,
    newBookingBlockMsg,
    newBookingError,
    newBookingForm,
    newBookingMode,
    newBookingPanelRef,
    newBookingSubmitting,
    nextStatuses,
    noShowGated,
    notes,
    onApplyDiscount,
    onEditBooking,
    orgSlug,
    previewBooking,
    previewDiscountAmount,
    previousDueBookings,
    rebookLabel,
    referredByOpen,
    relatedBookings,
    resolveRowDiscount,
    rewardAmount,
    rewardError,
    rewardSubmitting,
    rowDiscountOverrides,
    selectedApprover,
    selectedChair,
    selectedChairObj,
    selectedDentists,
    selectedDiscountIds,
    selectedPreviousDueIds,
    selectedTreatment,
    setActiveTab,
    setHistoryMissing,
    onRefreshBooking,
    setDentistSearch,
    setDiscountError,
    setDiscountReason,
    setDiscountSuccess,
    setDiscountType,
    setDiscountValue,
    setEditForm,
    setIsLoading,
    setNewBookingForm,
    setNewBookingMode,
    setNotes,
    setPendingStatus,
    setReferredByOpen,
    setRewardAmount,
    setRowOverride,
    setSelectedApprover,
    setSelectedChair,
    setSelectedDentists,
    setSelectedDiscountIds,
    setSelectedPreviousDueIds,
    setShowExtendPanel,
    setShowPaymentModal,
    showExtendPanel,
    startEditing,
    timeOptions,
    treatments,
    userRole,
    variant,
    wideBody,
  };

  const contentNode = (
    <>
          {/* Content - Scrollable area takes remaining space, extra bottom padding on mobile for bottom nav */}
          <div ref={bodyRef} className={isPanel ? 'p-5' : 'p-4 sm:p-6 pb-24 sm:pb-6 overflow-y-auto flex-1'}>
            {isPanel && newBookingMode ? <BookingFormBody ctx={ctx} /> : isPanel && showExtendPanel ? <ExtendBody ctx={ctx} /> : (<>
            {/* Details Tab */}
            {activeTab === 'details' && <DetailsTab ctx={ctx} />}

            {/* Assigned Tab */}
            {activeTab === 'assign' && <AssignTab ctx={ctx} />}

            {/* Discount Tab */}
            {activeTab === 'discount' && <DiscountTab ctx={ctx} />}

            {/* Payment Tab */}
            {activeTab === 'payment' && <PaymentTab ctx={ctx} />}

            {/* History Tab (panel) */}
            {isPanel && activeTab === 'history' && <HistoryTab ctx={ctx} />}

            {!isPanel && <ExtendAndNewBookingPanels ctx={ctx} />}
            </>)}
          </div>

    </>
  );

  const overlays = (
    <>

      {/* Cancel / No Show confirmation */}
      {pendingStatus && (
        <ConfirmDialog
          title={pendingStatus === 'no show' ? 'Mark as No Show' : 'Cancel Booking'}
          message={
            pendingStatus === 'no show'
              ? 'This will mark the booking as a no-show. This cannot be undone.'
              : 'This will cancel the booking. This cannot be undone.'
          }
          confirmLabel={pendingStatus === 'no show' ? 'Mark No Show' : 'Cancel Booking'}
          isSubmitting={isLoading}
          onClose={() => setPendingStatus(null)}
          onConfirm={(reason) => handleStatusUpdate(pendingStatus, reason)}
        />
      )}

      {/* Payment Modal */}
      {showPaymentModal && (
        <PaymentModal
          booking={{
            id: booking.id,
            bookingId: booking.bookingId,
            booking_number: booking.id,
            treatment: booking.treatment,
            base_amount: booking.baseAmount,
            discount_amount: booking.discountAmount,
            final_amount: booking.finalAmount,
            amountPaid: booking.amountPaid,
            dueHolderName: booking.dueHolderName,
          }}
          additionalBookings={[
            ...relatedBookings.map(rb => ({
              bookingId: rb.id,
              treatment: rb.treatment?.name,
              base_amount: rb.base_amount,
              discount_amount: rb.discount_amount,
              final_amount: rb.final_amount,
            })),
            ...previousDueBookings.filter(pb => selectedPreviousDueIds.has(pb.bookingId)),
          ]}
          dueHolderSuggestions={dueHolderSuggestions}
          onConfirm={handlePaymentConfirm}
          onClose={() => setShowPaymentModal(false)}
          isSubmitting={paymentSubmitting}
        />
      )}
    </>
  );

  if (isPanel) {
    return (
      <>
        <SidePanel isOpen={isOpen} width={BOOKING_PANEL_WIDTH} title={panelTitle} onClose={requestPanelClose} footer={panelFooter}>
          {!newBookingMode && panelTabsNode}
          {contentNode}
        </SidePanel>
        {createPortal(overlays, document.body)}
      </>
    );
  }

  // Use Portal to render modal at document body level, escaping any stacking context
  return createPortal(
    <>
      {/* Overlay */}
      <div
        className="fixed inset-0 bg-text-primary/50 backdrop-blur-xs z-modal flex items-end sm:items-center justify-center sm:p-4"
        role="dialog"
        aria-modal="true"
        aria-labelledby="booking-modal-title"
      >
        {/* Modal Container - Bottom sheet on mobile (85vh to clear iOS notch), centered card on desktop */}
        <div className="bg-surface w-full sm:max-w-2xl h-[85vh] sm:h-auto sm:max-h-[90vh] rounded-t-2xl sm:rounded-spa-lg spa-shadow-modal overflow-hidden animate-fade-in flex flex-col">
          {/* Header - Responsive padding */}
          <div className="flex items-center justify-between p-4 sm:p-6 border-b border-border shrink-0">
            <div className="flex items-center space-x-3 min-w-0">
              <div className="w-9 h-9 sm:w-10 sm:h-10 bg-primary/10 rounded-lg flex items-center justify-center shrink-0">
                <Icon name="Calendar" size={18} className="text-primary sm:w-5 sm:h-5" />
              </div>
              <div className="min-w-0">
                <h2 id="booking-modal-title" className="font-heading font-heading-semibold text-base sm:text-lg text-text-primary truncate">
                  Booking Management
                </h2>
                <p className="font-caption font-caption-normal text-xs sm:text-sm text-text-secondary truncate">
                  {booking.id} — {booking.customerName}
                </p>
              </div>
            </div>
            <button
              onClick={onClose}
              className="p-2 rounded-spa hover:bg-background spa-transition-fast min-h-touch min-w-touch flex items-center justify-center shrink-0"
            >
              <Icon name="X" size={20} className="text-text-secondary" />
            </button>
          </div>

          {tabsNode}
          {contentNode}
          {/* Footer - Responsive with safe area padding for iOS */}
          <div className="flex flex-col-reverse sm:flex-row sm:items-center sm:justify-between gap-2 sm:gap-3 p-4 pb-6 sm:p-6 border-t border-border shrink-0">
            {/* Left side — Add another treatment / Rebook */}
            {!isEditing && !newBookingMode && !showExtendPanel && onCreateBooking && perm.canEdit ? (
              <div className="flex items-stretch gap-2">
                <button
                  onClick={() => openNewBookingForm('add-treatment')}
                  className="flex items-center justify-center text-center px-3 py-1.5 text-xs font-body font-body-medium text-primary border border-primary/30 rounded-spa hover:bg-primary/5 spa-transition-fast min-h-[36px]"
                >
                  Add another treatment
                </button>
                <button
                  onClick={() => onRebookStart?.(booking)}
                  className="flex items-center justify-center text-center px-3 py-1.5 text-xs font-body font-body-medium text-text-secondary border border-border rounded-spa hover:bg-background spa-transition-fast min-h-[36px]"
                >
                  {rebookLabel}
                </button>
                {perm.canEdit && !isTerminal && !isLocked && extendOptions.length > 0 && (
                  <button
                    onClick={() => setShowExtendPanel(true)}
                    className="flex items-center justify-center text-center px-3 py-1.5 text-xs font-body font-body-medium text-primary border border-primary/30 rounded-spa hover:bg-primary/5 spa-transition-fast min-h-[36px]"
                  >
                    Extend Treatment
                  </button>
                )}
              </div>
            ) : (
              <div />
            )}

            {/* Right side — action buttons */}
            <div className="flex items-center gap-2">
              {isEditing && activeTab === 'details' ? (
                <>
                  <Button variant="outline" onClick={cancelEditing} className="min-h-touch sm:min-h-0">
                    Cancel
                  </Button>
                  <Button
                    variant="primary"
                    onClick={handleSaveEdit}
                    loading={isLoading}
                    disabled={!!editBlockMsg}
                    className="min-h-touch sm:min-h-0"
                  >
                    Save Changes
                  </Button>
                </>
              ) : (
                <>
                  <Button variant="outline" onClick={onClose} className="min-h-touch sm:min-h-0">
                    Close
                  </Button>
                  {activeTab === 'assign' && !isAssignmentBlocked && (
                    <Button
                      variant="primary"
                      onClick={handleAssignDentist}
                      loading={isLoading}
                      disabled={selectedDentists.length === 0 && !isDentistOptional}
                      className="min-h-touch sm:min-h-0"
                    >
                      Save Assignment
                    </Button>
                  )}
                </>
              )}
            </div>
          </div>
        </div>
      </div>
      {overlays}
    </>,
    document.body
  );
};

export default BookingActionModal;
