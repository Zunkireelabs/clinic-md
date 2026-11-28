import React, { useState, useEffect, useCallback, useRef, lazy, Suspense } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import Icon from '../../components/AppIcon';
import Button from '../../components/ui/Button';
import { useAuth } from '../../contexts/AuthContext';
import { useBranch } from '../../contexts/BranchContext';
import { PRACTITIONER_VIEWS, landingView } from '../../navigation/navRegistry';
import AppShell from '../../components/ui/AppShell';
import { fetchBookings, fetchDentists, updateBookingStatus, fetchPendingDiscounts } from '../../services/api';
import { transformBookings, toDbStatus } from '../../services/bookingTransformers';
import { supabase } from '../../lib/supabase';
import { usePersistentNotifications } from '../../hooks/usePersistentNotifications';

// Import all components
import MetricsCard from './components/MetricsCard';
import DentistUtilizationChart from './components/DentistUtilizationChart';
import BookingPipelineChart from './components/BookingPipelineChart';
import RealtimeBookingFeed from './components/RealtimeBookingFeed';
import RevenueAnalyticsChart from './components/RevenueAnalyticsChart';
import DailyOperationalReportPanel from './components/DailyOperationalReportPanel';
import OperationalCalendar from './components/calendar';
import ChairManagementPanel from './components/MasterData/ChairManagementPanel';
import DentistManagementPanel from './components/MasterData/DentistManagementPanel';
import TreatmentManagementPanel from './components/MasterData/TreatmentManagementPanel';
import CategoryManagementPanel from './components/MasterData/CategoryManagementPanel';
import PaymentMethodsPanel from './components/MasterData/PaymentMethodsPanel';
import AuditPanel from './components/Governance/AuditPanel';
import PatientsPage from './components/CRM/PatientsPage';
import BookingsViewPanel from './components/BookingsViewPanel';
import RevenueCards from './components/RevenueCards';
import TodayInsightsPanel from './components/TodayInsightsPanel';
import PeriodFilter from './components/PeriodFilter';
import ReportsLayout from './components/Reports/ReportsLayout';
import { isReportView } from './components/Reports/reportRegistry';
import SettingsLayout from './components/Settings/SettingsLayout';
import AreaTabs from './components/Area/AreaTabs';
import { getAreaForView, getVisibleTabs } from './components/Area/areaTabsRegistry';
import { isSettingsView } from './components/Settings/settingsRegistry';
import AttendanceCalendarPage from '../attendance-calendar';
import { getTodayISO } from '../../utils/periodPresets';
import UtilizationPanel from './components/UtilizationPanel';
import RiskIndicatorsPanel from './components/RiskIndicatorsPanel';
import AttendancePanel from './components/Operations/AttendancePanel';
import DentistPerformancePanel from './components/Performance/DentistPerformancePanel';
import TopPerformersCard from './components/Performance/TopPerformersCard';
import StatusLegend from '../../components/ui/StatusLegend';
import PendingDiscountsPanel from './components/PendingDiscountsPanel';
import DiscountsPanel from './components/DiscountsPanel';
import AttendanceReportPanel from './components/AttendanceReportPanel';
import TransferReportPanel from './components/TransferReportPanel';
import OutstandingReportPanel from './components/Outstanding/OutstandingReportPanel';
import ReferralsReportPanel from './components/Referrals/ReferralsReportPanel';
import CustomerReferralsReportPanel from './components/Referrals/CustomerReferralsReportPanel';
import ReferralWalletPanel from './components/Referrals/ReferralWalletPanel';
import RewardCatalogPanel from './components/Referrals/RewardCatalogPanel';
import TreatmentRevenueReportPanel from './components/TreatmentRevenueReportPanel';
import PayrollPanel from './components/Payroll/PayrollPanel';
import MembershipsPanel from './components/Memberships/MembershipsPanel';
import { MEMBERSHIP_ENABLED, CUSTOMER_REFERRALS_ENABLED, VOUCHER_ENABLED, OUTREACH_ENABLED } from '../../lib/featureFlags';
import MembershipCollectionPanel from './components/Memberships/MembershipCollectionPanel';
import WalletUsagePanel from './components/Memberships/WalletUsagePanel';
import VoucherListPanel from './components/Vouchers/VoucherListPanel';
import VoucherOverviewPanel from './components/Vouchers/VoucherOverviewPanel';
import PackageListPanel from './components/Packages/PackageListPanel';
import PackageOverviewPanel from './components/Packages/PackageOverviewPanel';
import OutreachPanel from './components/Outreach/OutreachPanel';
import StaffBookingForm from '../branch-staff-dashboard/components/StaffBookingForm';
import CheckBookingPanel from '../branch-staff-dashboard/components/CheckBookingPanel';
import { AIAssistantPanel } from '../../components/ui/AIAssistant';
import { useAIAssistant } from '../../contexts/AIAssistantContext';

// CMD-79: the only ?view= values a practitioner can reach.
const PRACTITIONER_VIEWS = ['calendar', 'customers', 'more']; // 'more' is the phone More page (CMD-151)

// CMD-76: with the new-shell flag on, the dashboard view is Home. Inline env test so a flag-off build drops the chunk (same trick as components/ui/AppShell.jsx).
const HomePage = import.meta.env.VITE_ENABLE_NEW_SHELL === 'true' ? lazy(() => import('../home/HomePage')) : null;

const BranchManagerDashboard = () => {
  const { profile, user } = useAuth();
  const { branchId, branchName, isOverall } = useBranch();
  const { items: persistentNotifs, markRead: markPersistentRead, markAllRead: markAllPersistentRead } = usePersistentNotifications(user?.id);
  const { isOpen: isAssistantOpen, toggleAssistant } = useAIAssistant();
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();

  const [period, setPeriod] = useState(() => ({ key: 'daily', from: getTodayISO(), to: getTodayISO() }));
  // practitioner (CMD-79) sees Calendar and Patients only: any other ?view= (Dashboard, Reports, Settings, Payroll, packages...) falls back
  // to the Calendar, and the URL is rewritten below. The data behind those views is also blocked by RLS; this keeps the screens out of reach.
  const isPractitioner = profile?.role === 'practitioner';
  const requestedView = searchParams.get('view');
  const viewMode = isPractitioner
    ? (PRACTITIONER_VIEWS.includes(requestedView) ? requestedView : (requestedView ? 'calendar' : landingView('practitioner')))
    : (requestedView || landingView(profile?.role));
  const [bookings, setBookings] = useState([]);
  const [loading, setLoading] = useState(true);
  const [newBookingNotification, setNewBookingNotification] = useState(null);
  const [notifications, setNotifications] = useState([]);
  const [discountNotifs, setDiscountNotifs] = useState([]);
  const [readDiscountIds, setReadDiscountIds] = useState(() => new Set());
  const [realtimeStatus, setRealtimeStatus] = useState('connecting'); // 'connecting' | 'connected' | 'disconnected'

  const managerData = {
    name: profile?.full_name || 'Manager',
    role: profile?.role === 'admin' ? 'Admin' : 'Branch Manager',
    branch: branchName || profile?.branches?.name || 'Main Branch',
    avatar: 'https://images.unsplash.com/photo-1472099645785-5658abf4ff4e?w=150',
    email: profile?.email || ''
  };

  // Load live data
  const loadData = useCallback(async () => {
    if (!branchId) return;
    setLoading(true);
    const today = new Date().toISOString().split('T')[0];
    const result = await fetchBookings(branchId, { date: today });
    if (result.data) {
      setBookings(transformBookings(result.data));
    }
    setLoading(false);
  }, [branchId]);

  useEffect(() => { loadData(); }, [loadData]);

  // Pending discount approvals routed to the current user → notification feed
  const loadDiscountNotifs = useCallback(async () => {
    if (!branchId) { setDiscountNotifs([]); return; }
    const { data } = await fetchPendingDiscounts(branchId);
    setDiscountNotifs(
      (data || []).map((d) => ({
        id: `discount-${d.bookingId}`,
        type: 'discount',
        bookingId: d.bookingId,
        bookingNumber: d.bookingNumber,
        customerName: d.customerName,
        discountPercent: d.discountPercent,
        discountAmount: d.discountAmount,
        requestedByName: d.requestedByName,
      }))
    );
  }, [branchId]);

  useEffect(() => {
    loadDiscountNotifs();
    const onChange = () => loadDiscountNotifs();
    window.addEventListener('pending-approvals-changed', onChange);
    const interval = setInterval(loadDiscountNotifs, 60000);
    return () => {
      window.removeEventListener('pending-approvals-changed', onChange);
      clearInterval(interval);
    };
  }, [loadDiscountNotifs]);

  // Real-time subscription for booking changes
  useEffect(() => {
    // Overall is a read-only org-wide aggregate — no single branch to subscribe to.
    if (!branchId || isOverall) return;

    const handleRealtimeUpdate = (payload) => {
      // Small delay to ensure DB triggers (booking_number generation, end_time calculation) complete
      setTimeout(() => {
        loadData();

        // Show notification for new bookings not for today
        if (payload.eventType === 'INSERT' && payload.new) {
          const newBooking = payload.new;
          const today = new Date().toISOString().split('T')[0];
          const isToday = newBooking.date === today;

          // Add every new booking to the header notification feed (deduped by id)
          setNotifications((prev) =>
            prev.some((n) => n.id === newBooking.id)
              ? prev
              : [
                  {
                    id: newBooking.id,
                    bookingNumber: newBooking.booking_number,
                    customerName: newBooking.customer_name,
                    date: newBooking.date,
                    createdAt: new Date(),
                    read: false,
                  },
                  ...prev,
                ].slice(0, 30)
          );

          if (!isToday && newBooking.date) {
            const bookingDate = new Date(newBooking.date);
            const formattedDate = bookingDate.toLocaleDateString('en-GB', {
              weekday: 'short',
              day: 'numeric',
              month: 'short'
            });
            setNewBookingNotification({
              message: `New booking received for ${formattedDate}`,
              customerName: newBooking.customer_name,
              date: newBooking.date,
              bookingNumber: newBooking.booking_number
            });

            // Auto-dismiss after 8 seconds
            setTimeout(() => setNewBookingNotification(null), 8000);
          }
        }
      }, 150);
    };

    const channel = supabase
      .channel(`bookings-manager-${branchId}`)
      .on('postgres_changes', {
        event: '*',
        schema: 'public',
        table: 'bookings',
        filter: `branch_id=eq.${branchId}`
      }, handleRealtimeUpdate)
      .subscribe((status) => {
        if (status === 'SUBSCRIBED') {
          setRealtimeStatus('connected');
        } else if (status === 'CLOSED' || status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
          setRealtimeStatus('disconnected');
        }
      });

    return () => { supabase.removeChannel(channel); };
  }, [branchId, isOverall, loadData]);

  useEffect(() => {
    if (isPractitioner && requestedView && !PRACTITIONER_VIEWS.includes(requestedView)) navigate('?view=calendar', { replace: true });
  }, [isPractitioner, requestedView, navigate]);

  // Overall is read-only: redirect away from booking-creation / per-branch write views.
  useEffect(() => {
    const writeOnlyViews = ['new-booking', 'check-booking', 'attendance', 'chairs', 'treatments', 'categories'];
    if (isOverall && writeOnlyViews.includes(viewMode)) {
      navigate('?view=dashboard', { replace: true });
    }
  }, [isOverall, viewMode, navigate]);

  // Compute live metrics from real bookings
  const totalBookings = bookings.length;
  const paidBookings = bookings.filter(b => b.paymentStatus === 'paid');
  const dailyRevenue = paidBookings.reduce((sum, b) => sum + b.finalAmount, 0);
  const cancelledCount = bookings.filter(b => b.status === 'cancelled').length;
  const cancellationRate = totalBookings > 0 ? ((cancelledCount / totalBookings) * 100).toFixed(1) : '0.0';
  const unpaidCount = bookings.filter(b => b.paymentStatus === 'unpaid' && ['confirmed', 'in-progress', 'completed'].includes(b.status)).length;

  const metricsData = [
    {
      title: "Today's Bookings",
      value: String(totalBookings),
      change: '',
      changeType: 'neutral',
      icon: 'Calendar',
      currency: false
    },
    {
      title: 'Daily Revenue',
      value: dailyRevenue.toLocaleString('en-IN'),
      change: '',
      changeType: 'neutral',
      icon: 'IndianRupee',
      currency: true
    },
    {
      title: 'Cancellation Rate',
      value: `${cancellationRate}%`,
      change: '',
      changeType: 'neutral',
      icon: 'XCircle',
      currency: false
    },
    {
      title: 'Unpaid Bookings',
      value: String(unpaidCount),
      change: '',
      changeType: unpaidCount > 0 ? 'negative' : 'positive',
      icon: 'AlertCircle',
      currency: false
    }
  ];

  // Handle viewing a booking from the new booking notification
  const handleViewNewBooking = () => {
    setNewBookingNotification(null);
    navigate('?view=bookings');
  };

  // Header notification feed — pending approvals, decision updates, then new bookings
  const feedNotifications = [
    ...discountNotifs.map((n) => ({ ...n, read: readDiscountIds.has(n.id) })),
    ...persistentNotifs,
    ...notifications,
  ];
  const unreadNotifications = feedNotifications.filter((n) => !n.read).length;
  const markAllNotificationsRead = () => {
    setNotifications((prev) => prev.map((n) => ({ ...n, read: true })));
    setReadDiscountIds(new Set(discountNotifs.map((n) => n.id)));
    markAllPersistentRead();
  };
  const handleNotificationClick = (n) => {
    if (n.type === 'discount') {
      setReadDiscountIds((prev) => new Set(prev).add(n.id));
      navigate(`?view=dashboard&highlight=${n.bookingId}`);
      return;
    }
    if (n.type === 'discount_approved' || n.type === 'discount_declined') {
      markPersistentRead(n.id);
      navigate('?view=bookings');
      return;
    }
    setNotifications((prev) => prev.map((x) => (x.id === n.id ? { ...x, read: true } : x)));
    navigate('?view=bookings');
  };

  const handleQuickStatusUpdate = async (bookingId, newStatus) => {
    const dbStatus = toDbStatus(newStatus);
    const result = await updateBookingStatus({ bookingId, newStatus: dbStatus });
    if (!result.error) {
      await loadData();
    }
  };

  const renderDashboardView = () => (
    <div className="space-y-3 sm:space-y-4 lg:space-y-6">
      {/* Revenue Intelligence Cards */}
      <RevenueCards branchId={branchId} period={period} />

      {/* Today's Insights - sales by payment method, membership/voucher activity, staff utilization */}
      <TodayInsightsPanel branchId={branchId} period={period} />

      {/* Utilization & Capacity Intelligence */}
      <UtilizationPanel branchId={branchId} period={period} />

      {/* Risk Indicators */}
      <RiskIndicatorsPanel branchId={branchId} date={period.to} />

      {/* Pending Discount Approvals */}
      <PendingDiscountsPanel branchId={branchId} highlightBookingId={searchParams.get('highlight')} />

      {/* Key Metrics Row - Responsive grid */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-2 sm:gap-3 lg:gap-4">
        {loading ? (
          <div className="col-span-2 lg:col-span-4 text-center py-6 sm:py-8">
            <div className="animate-spin w-6 h-6 sm:w-8 sm:h-8 border-2 border-blue-600 border-t-transparent rounded-full mx-auto mb-2 sm:mb-3" />
            <p className="text-xs sm:text-sm text-gray-500">Loading metrics...</p>
          </div>
        ) : (
          metricsData.map((metric, index) => (
            <MetricsCard
              key={index}
              title={metric.title}
              value={metric.value}
              change={metric.change}
              changeType={metric.changeType}
              icon={metric.icon}
              currency={metric.currency}
            />
          ))
        )}
      </div>

      {/* Status Legend - Hide on mobile, show on sm+ */}
      <div className="hidden sm:block bg-white border border-gray-200 rounded-lg px-3 sm:px-4 py-2 sm:py-2.5">
        <StatusLegend showPayment />
      </div>

      {/* Main Dashboard Grid - Responsive: 1 col mobile, 2 cols tablet+ */}
      <div className="grid grid-cols-1 md:grid-cols-2 gap-3 sm:gap-4 lg:gap-6">
        <DentistUtilizationChart branchId={branchId} period={period} />
        <BookingPipelineChart branchId={branchId} period={period} />
        <TopPerformersCard branchId={branchId} period={period} />
        <RealtimeBookingFeed
          bookings={bookings}
          branchId={branchId}
          onQuickStatusUpdate={handleQuickStatusUpdate}
        />
      </div>

      {/* Revenue Analytics */}
      <RevenueAnalyticsChart branchId={branchId} period={period} />
    </div>
  );

  const renderCalendarView = () => (
    <OperationalCalendar branchId={branchId} />
  );

  const renderReportsView = () => (
    <DailyOperationalReportPanel branchId={branchId} />
  );

  // Tabbed areas (Bookings, Packages, plus flagged Memberships / Vouchers) and single pages (Dentists, Attendance, Payroll): each tab is an existing view; the panels keep their own role / Overall guards.
  const areaForView = getAreaForView(viewMode);
  // New shell: the calendar sits in the Calendar area's tab row, but a role with no other Calendar tab (practitioner) keeps the bare calendar.
  const showArea = areaForView && !(viewMode === 'calendar' && getVisibleTabs(areaForView, { role: profile?.role, isOverall }).length < 2);
  const renderAreaView = (view) => {
    switch (view) {
      case 'calendar': return renderCalendarView();
      case 'bookings': return <BookingsViewPanel branchId={branchId} />;
      case 'new-booking': return !isOverall ? <StaffBookingForm onBookingCreated={loadData} /> : null;
      case 'check-booking': return !isOverall ? <CheckBookingPanel branchId={branchId} /> : null;
      case 'dentists': return <DentistManagementPanel branchId={branchId} readOnly={isOverall} />;
      case 'attendance': return !isOverall ? <AttendancePanel branchId={branchId} /> : null;
      case 'payroll': return profile?.role === 'admin' ? <PayrollPanel branchId={branchId} isOverall={isOverall} /> : null;
      case 'package-overview': return ['manager', 'admin'].includes(profile?.role) ? <PackageOverviewPanel /> : null;
      case 'packages': return ['manager', 'admin'].includes(profile?.role) ? <PackageListPanel /> : null;
      case 'memberships': return MEMBERSHIP_ENABLED && ['manager', 'admin'].includes(profile?.role) ? <MembershipsPanel branchId={branchId} /> : null;
      case 'membership-collection': return MEMBERSHIP_ENABLED && ['manager', 'admin'].includes(profile?.role) ? <MembershipCollectionPanel /> : null;
      case 'wallet-usage': return MEMBERSHIP_ENABLED && ['manager', 'admin'].includes(profile?.role) ? <WalletUsagePanel /> : null;
      case 'voucher-overview': return VOUCHER_ENABLED && ['manager', 'admin'].includes(profile?.role) ? <VoucherOverviewPanel /> : null;
      case 'vouchers': return VOUCHER_ENABLED && ['manager', 'admin'].includes(profile?.role) ? <VoucherListPanel /> : null;
      default: return null;
    }
  };

  // The Settings area: same idea as Reports; the panels keep their own role / Overall guards.
  const isSettingsViewActive = isSettingsView(viewMode);
  const renderSettingView = (view) => {
    switch (view) {
      case 'chairs': return !isOverall ? <ChairManagementPanel branchId={branchId} /> : null;
      case 'treatments': return !isOverall ? <TreatmentManagementPanel /> : null;
      case 'categories': return !isOverall ? <CategoryManagementPanel /> : null;
      case 'payment-methods': return profile?.role === 'admin' ? <PaymentMethodsPanel /> : null;
      case 'reward-catalog': return CUSTOMER_REFERRALS_ENABLED && ['manager', 'admin'].includes(profile?.role) ? <RewardCatalogPanel /> : null;
      case 'outreach': return OUTREACH_ENABLED && profile?.role === 'admin' ? <OutreachPanel /> : null; // new shell: Outreach is a Settings page
      case 'audit': return <AuditPanel branchId={branchId} initialRecordId={searchParams.get('recordId') || ''} />;
      default: return null;
    }
  };

  // The Reports area: the layout frames each report; the panels themselves are unchanged.
  const isReportsView = isReportView(viewMode);
  const renderReportView = (view) => {
    switch (view) {
      case 'reports': return renderReportsView();
      case 'treatment-revenue': return <TreatmentRevenueReportPanel branchId={branchId} />;
      case 'discounts': return <DiscountsPanel branchId={branchId} />;
      case 'outstanding': return <OutstandingReportPanel branchId={branchId} />;
      case 'performance': return <DentistPerformancePanel branchId={branchId} />;
      case 'attendance-report': return <AttendanceReportPanel branchId={branchId} />;
      case 'attendance-calendar': return <AttendanceCalendarPage embedded />;
      case 'transfer-report': return <TransferReportPanel />;
      case 'referrals': return <ReferralsReportPanel branchId={branchId} />;
      case 'customer-referrals': return CUSTOMER_REFERRALS_ENABLED ? <CustomerReferralsReportPanel branchId={branchId} /> : null;
      case 'referral-wallet': return CUSTOMER_REFERRALS_ENABLED ? <ReferralWalletPanel branchId={branchId} /> : null;
      default: return null;
    }
  };

  return (
    <>
      {/* React 19 hoists <title>/<meta> into <head> (replaces react-helmet) */}
        <title>Branch Manager Dashboard - ClinicMD</title>
        <meta name="description" content="Comprehensive branch management dashboard for ClinicMD managers with analytics, staff oversight, and operational controls." />

      <AppShell
        variant={viewMode === 'calendar' || viewMode === 'customers' || isReportsView || isSettingsViewActive || areaForView ? 'fill' : 'page'}
        sidebar={{ userRole: 'manager', userName: managerData.name, branchName: managerData.branch }}
        header={{
          realtimeStatus,
          leftExtra: viewMode === 'dashboard' && !HomePage ? <PeriodFilter value={period} onChange={setPeriod} /> : null,
          onToggleAssistant: toggleAssistant,
          assistantOpen: isAssistantOpen,
          notifications: feedNotifications,
          unreadCount: unreadNotifications,
          onMarkAllRead: markAllNotificationsRead,
          onItemClick: handleNotificationClick,
        }}
        banner={
          viewMode === 'dashboard' && !loading && bookings.length > 0 && bookings.some(b => b.isLocked) && (
            <div className="bg-amber-50 border-b border-amber-200 px-4 sm:px-6 lg:px-8 py-2">
              <div className="flex items-center space-x-2 text-amber-700">
                <Icon name="Lock" size={16} />
                <span className="font-body font-body-medium text-sm">
                  This day is closed. Financial records are locked.
                </span>
              </div>
            </div>
          )
        }
        floating={
          newBookingNotification && (
            <div className="fixed top-16 sm:top-20 left-4 right-4 sm:left-auto sm:right-6 z-toast bg-primary text-white px-4 sm:px-5 py-3 rounded-lg shadow-lg animate-fade-in sm:max-w-sm">
              <div className="flex items-start space-x-3">
                <div className="shrink-0 mt-0.5">
                  <Icon name="CalendarPlus" size={20} />
                </div>
                <div className="flex-1 min-w-0">
                  <p className="font-body font-body-medium text-sm">{newBookingNotification.message}</p>
                  {newBookingNotification.customerName && (
                    <p className="font-caption text-xs text-white/80 mt-0.5 truncate">
                      {newBookingNotification.customerName}
                      {newBookingNotification.bookingNumber && ` - ${newBookingNotification.bookingNumber}`}
                    </p>
                  )}
                </div>
                <div className="flex items-center space-x-2 shrink-0">
                  <button
                    onClick={handleViewNewBooking}
                    className="px-2.5 py-1.5 bg-white/20 hover:bg-white/30 rounded-sm text-xs font-body font-body-medium transition-colors min-h-[32px]"
                  >
                    View
                  </button>
                  <button
                    onClick={() => setNewBookingNotification(null)}
                    className="hover:opacity-80 text-white/80 hover:text-white p-1 min-h-[32px]"
                  >
                    <Icon name="X" size={16} />
                  </button>
                </div>
              </div>
            </div>
          )
        }
        aside={<AIAssistantPanel />}
        asideOpen={isAssistantOpen}
      >
        {viewMode === 'dashboard' && (HomePage ? <Suspense fallback={null}><HomePage /></Suspense> : renderDashboardView())}
        {viewMode === 'calendar' && !showArea && renderCalendarView()}
        {isReportsView && <ReportsLayout view={viewMode} renderReport={renderReportView} />}
        {isSettingsViewActive && <SettingsLayout view={viewMode} renderSetting={renderSettingView} />}
        {showArea && <AreaTabs area={areaForView} view={viewMode}>{renderAreaView(viewMode)}</AreaTabs>}
        {viewMode === 'customers' && <PatientsPage branchId={branchId} readOnly={isOverall} />}
        {OUTREACH_ENABLED && viewMode === 'outreach' && !isSettingsViewActive && profile?.role === 'admin' && <OutreachPanel />}
      </AppShell>
    </>
  );
};

export default BranchManagerDashboard;
