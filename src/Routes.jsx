import React from "react";
import { BrowserRouter, Routes as RouterRoutes, Route, useLocation, useParams, Navigate } from "react-router-dom";
import ScrollToTop from "components/ScrollToTop";
import ErrorBoundary from "components/ErrorBoundary";
import ProtectedRoute from "components/ProtectedRoute";
import { TenantProvider } from "contexts/TenantContext";
import { useAuth, getDashboardPath } from "contexts/AuthContext";
import { useAiConsultationEnabled } from "hooks/useAiConsultationEnabled";
import CustomerBookingFlowV2 from "pages/customer-booking-flow-v2";
import StaffLoginAuthentication from "pages/login";
import BranchStaffDashboard from "pages/branch-staff-dashboard";
import BookingDetailsAssignmentModal from "pages/booking-details-assignment-modal";
import BranchManagerDashboard from "pages/branch-manager-dashboard";
import AttendanceCalendarPage from "pages/attendance-calendar";
import ConsultationPage from "pages/consultation";
import PatientChart from "pages/patient-chart";
const AgentActivityPage = React.lazy(() => import("pages/agents/ActivityPage"));
const TeamSchedulePage = React.lazy(() => import("pages/team/schedule/SchedulePage"));
const TeamMyWorkPage = React.lazy(() => import("pages/team/MyWorkPage"));
const TeamAttendancePage = React.lazy(() => import("pages/team/attendance/AttendancePage"));
const TeamAttendanceMonthPage = React.lazy(() => import("pages/team/attendance/MonthPage"));
const PatientsPage = React.lazy(() => import("pages/patients/PatientsPage"));
const TeamShell = React.lazy(() => import("pages/team/TeamShell"));
const TeamEntry = React.lazy(() => import("pages/team/TeamEntry"));
import { AGENTS_ROLES, TEAM_MANAGE_ROLES, TEAM_ME_ROLES } from "navigation/teamRoutes";
const TeamLeavePage = React.lazy(() => import("pages/team/leave/LeavePage"));
const TeamPeoplePage = React.lazy(() => import("pages/team/people/PeoplePage"));
const TeamPersonPage = React.lazy(() => import("pages/team/people/PersonPage"));
import PhoneEntry from "pages/consultation/PhoneEntry";
import PhoneGate from "pages/consultation/PhoneGate";
import PhonePair from "pages/consultation/PhonePair";
import PhoneUnlockPrompt from "pages/consultation/components/PhoneUnlockPrompt";
import OrgFinder from "pages/org-finder";
import CustomerLoginAuthentication from "pages/customer-login";
import CustomerSignup from "pages/customer-signup";
import CustomerAccount from "pages/customer-account";
import NotFound from "pages/NotFound";
import { PlatformAuthProvider } from 'contexts/PlatformAuthContext';
import ProtectedPlatformRoute from 'components/ProtectedPlatformRoute';
import PlatformLogin from 'pages/platform/PlatformLogin';
import PlatformDashboard from 'pages/platform/PlatformDashboard';
import PlatformOrgDetail from 'pages/platform/PlatformOrgDetail';
import { PLATFORM_ADMIN_ENABLED, CONSULTATION_ENABLED, NEW_SHELL_ENABLED } from 'lib/featureFlags';
import BrandWordmark from 'components/ui/BrandWordmark';

// Wrapper component that provides tenant context
const TenantWrapper = ({ children }) => (
  <TenantProvider>
    {children}
  </TenantProvider>
);

// Loading component
const LoadingScreen = () => (
  <div className="min-h-screen bg-background flex items-center justify-center">
    <div className="flex flex-col items-center space-y-4">
      <BrandWordmark size="md" className="animate-pulse" />
      <p className="font-body font-body-normal text-sm text-text-secondary">
        Loading...
      </p>
    </div>
  </div>
);

// Legacy dashboard redirect - redirects old URLs to org-scoped URLs
const LegacyDashboardRedirect = () => {
  const { user, profile, loading } = useAuth();

  if (loading) {
    return <LoadingScreen />;
  }

  // Not logged in - redirect to org finder
  if (!user || !profile) {
    return <Navigate to="/login" replace />;
  }

  // Get org slug from profile
  const orgSlug = profile?.organizations?.slug;
  if (!orgSlug) {
    // No org slug found - something is wrong, go to org finder
    return <Navigate to="/login" replace />;
  }

  // Redirect to org-scoped dashboard
  return <Navigate to={`/${orgSlug}/dashboard`} replace />;
};

// Unified Dashboard - renders appropriate dashboard based on role
const UnifiedDashboard = () => {
  const { profile } = useAuth();
  // practitioner (CMD-79) uses the registry-driven shell too, but BranchManagerDashboard limits it to Calendar and Patients.
  const isManagerOrAdmin = ['manager', 'admin', 'admin_viewer', 'practitioner'].includes(profile?.role);

  if (isManagerOrAdmin) {
    return <BranchManagerDashboard />;
  }

  return <BranchStaffDashboard />;
};

// Consultation page: only for clinics whose AI switch is on. Waits for the flag to be read, then renders the page or quietly
// sends the user to the same home they land on after login (no error toast).
const AiConsultationGate = ({ children }) => {
  const { profile, aiLoading } = useAuth();
  const enabled = useAiConsultationEnabled();
  if (aiLoading) return null;
  if (!enabled) return <Navigate to={getDashboardPath(profile?.role, profile?.organizations?.slug)} replace />;
  return children;
};

const AppRoutes = () => {
  const location = useLocation();
  const aiConsultationOn = useAiConsultationEnabled();
  return (
    <>
      <ErrorBoundary key={location.pathname}>
      <ScrollToTop />
      <RouterRoutes>
        {/* Root redirects to org finder */}
        <Route path="/" element={<Navigate to="/login" replace />} />

        {/* ==================== ORG-SCOPED STAFF ROUTES ==================== */}

        {/* Org-scoped login */}
        <Route path="/:orgSlug/login" element={
          <TenantWrapper>
            <StaffLoginAuthentication />
          </TenantWrapper>
        } />

        {/* Org-scoped unified dashboard (role determines view) */}
        <Route path="/:orgSlug/dashboard" element={
          <TenantWrapper>
            <ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'admin_viewer', 'practitioner']}>
              <UnifiedDashboard />
            </ProtectedRoute>
          </TenantWrapper>
        } />

        {/* Attendance calendar now lives inside the Reports area; the old URL redirects (bookmarks keep working) */}
        <Route path="/:orgSlug/attendance-calendar" element={<AttendanceCalendarRedirect />} />

        {/* Org-scoped booking details */}
        <Route path="/:orgSlug/bookings/:bookingId" element={
          <TenantWrapper>
            <ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'admin_viewer']}>
              <BookingDetailsAssignmentModal />
            </ProtectedRoute>
          </TenantWrapper>
        } />

        {/* Patients list (CMD-101): the new shell only; without the flag Patients is still the old CRM view (?view=customers). */}
        {NEW_SHELL_ENABLED && (
          <Route path="/:orgSlug/patients" element={
            <TenantWrapper><ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'admin_viewer', 'practitioner']}><React.Suspense fallback={null}><TeamShell><PatientsPage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
          } />
        )}

        {/* Patient chart: full record (visits, treatments, notes, billing) for one patient. */}
        <Route path="/:orgSlug/patients/:customerId" element={
          <TenantWrapper>
            <ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'admin_viewer', 'practitioner']}>
              <PatientChart />
            </ProtectedRoute>
          </TenantWrapper>
        } />

        {/* Agents -> Activity (CMD-172), reached from Home's "See all agent activity". Practitioners are refused here and in the database (42501). */}
        <Route path="/:orgSlug/agents/activity" element={
          <TenantWrapper>
            <ProtectedRoute allowedRoles={AGENTS_ROLES}>
              <React.Suspense fallback={null}><TeamShell><AgentActivityPage /></TeamShell></React.Suspense>
            </ProtectedRoute>
          </TenantWrapper>
        } />

        {/* Team (CMD-185): Schedule for managers, the owner and read-only viewers; My work for everyone. /team forwards to the right one. Leave (CMD-191) is for managers, the owner and viewers; everyone else reaches it through My leave on My work. */}
        <Route path="/:orgSlug/team" element={
          <TenantWrapper><ProtectedRoute allowedRoles={TEAM_ME_ROLES}><React.Suspense fallback={null}><TeamEntry /></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        {/* People (CMD-195): managers, the owner and viewers see the list; staff and practitioners get a short "Team is for managers" page with a link to My work. */}
        <Route path="/:orgSlug/team/people" element={
          <TenantWrapper><ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'admin_viewer', 'practitioner']}><React.Suspense fallback={null}><TeamShell><TeamPeoplePage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        <Route path="/:orgSlug/team/people/:key" element={
          <TenantWrapper><ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'admin_viewer', 'practitioner']}><React.Suspense fallback={null}><TeamShell><TeamPersonPage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        <Route path="/:orgSlug/team/schedule" element={
          <TenantWrapper><ProtectedRoute allowedRoles={TEAM_MANAGE_ROLES}><React.Suspense fallback={null}><TeamShell><TeamSchedulePage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        <Route path="/:orgSlug/team/leave" element={
          <TenantWrapper><ProtectedRoute allowedRoles={TEAM_MANAGE_ROLES}><React.Suspense fallback={null}><TeamShell><TeamLeavePage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        <Route path="/:orgSlug/team/attendance" element={
          <TenantWrapper><ProtectedRoute allowedRoles={['manager', 'admin', 'admin_viewer']}><React.Suspense fallback={null}><TeamShell><TeamAttendancePage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        <Route path="/:orgSlug/team/attendance/month" element={
          <TenantWrapper><ProtectedRoute allowedRoles={['manager', 'admin', 'admin_viewer']}><React.Suspense fallback={null}><TeamShell><TeamAttendanceMonthPage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />
        <Route path="/:orgSlug/team/me" element={
          <TenantWrapper><ProtectedRoute allowedRoles={TEAM_ME_ROLES}><React.Suspense fallback={null}><TeamShell><TeamMyWorkPage /></TeamShell></React.Suspense></ProtectedRoute></TenantWrapper>
        } />

        {/* Doctor consultation for a booking (flag-gated). admin_viewer is read-only, so excluded. */}
        {CONSULTATION_ENABLED && (
          <>
            <Route path="/:orgSlug/bookings/:bookingId/consultation" element={
              <TenantWrapper>
                <ProtectedRoute allowedRoles={['staff', 'manager', 'admin', 'practitioner']}>
                  <AiConsultationGate>
                    <ConsultationPage />
                  </AiConsultationGate>
                </ProtectedRoute>
              </TenantWrapper>
            } />
            {/* Short address used by the Doctor home-screen icon: forwards to the clinic's phone page. */}
            <Route path="/phone" element={<PhoneEntry />} />
            {/* QR landing page: signs the phone in with a one-time code (public route). */}
            <Route path="/phone/pair" element={<PhonePair />} />
            {/* Doctor phone: stays open on the phone and follows consultations started on the computer. */}
            <Route path="/:orgSlug/phone" element={
              <TenantWrapper>
                <PhoneGate />
              </TenantWrapper>
            } />
          </>
        )}

        {/* ==================== PLATFORM ADMIN ROUTES (flag-gated) ==================== */}
        {PLATFORM_ADMIN_ENABLED && (
          <>
            <Route path="/platform/login" element={
              <PlatformAuthProvider><PlatformLogin /></PlatformAuthProvider>
            } />
            <Route path="/platform/dashboard" element={
              <PlatformAuthProvider>
                <ProtectedPlatformRoute><PlatformDashboard /></ProtectedPlatformRoute>
              </PlatformAuthProvider>
            } />
            <Route path="/platform/dashboard/:orgId" element={
              <PlatformAuthProvider>
                <ProtectedPlatformRoute><PlatformOrgDetail /></ProtectedPlatformRoute>
              </PlatformAuthProvider>
            } />
          </>
        )}

        {/* ==================== LEGACY STAFF ROUTES (REDIRECTS) ==================== */}

        {/* Legacy /login - shows org finder for non-logged-in, redirects logged-in users */}
        <Route path="/login" element={<OrgFinder />} />

        {/* Legacy staff dashboard - redirect to org-scoped URL */}
        <Route path="/branch-staff-dashboard" element={<LegacyDashboardRedirect />} />

        {/* Legacy manager dashboard - redirect to org-scoped URL */}
        <Route path="/branch-manager-dashboard" element={<LegacyDashboardRedirect />} />

        {/* Legacy booking details modal (no booking ID) - redirect to dashboard */}
        <Route path="/booking-details-assignment-modal" element={<LegacyDashboardRedirect />} />

        {/* Legacy booking details with ID - redirect to org-scoped URL */}
        <Route path="/booking-details/:bookingId" element={<LegacyBookingRedirect />} />

        {/* ==================== CUSTOMER-FACING ROUTES ==================== */}

        {/* Customer booking flow — v2 (side-by-side treatment + booking panel) is now the
            live default; v1 (pages/customer-booking-flow) stays in the repo, unrouted, in
            case of a fast rollback. */}
        <Route path="/:orgSlug/book" element={<TenantWrapper><CustomerBookingFlowV2 /></TenantWrapper>} />
        <Route path="/:orgSlug/manage" element={<ManageRedirect />} />

        {/* Customer login / signup / account */}
        <Route path="/:orgSlug/customer-login" element={<TenantWrapper><CustomerLoginAuthentication /></TenantWrapper>} />
        <Route path="/:orgSlug/signup" element={<TenantWrapper><CustomerSignup /></TenantWrapper>} />
        <Route path="/:orgSlug/account" element={<TenantWrapper><CustomerAccount /></TenantWrapper>} />

        {/* ==================== CATCH-ALL ==================== */}

        {/* Org slug without explicit path - treat as customer booking (existing behavior) */}
        <Route path="/:orgSlug" element={<TenantWrapper><CustomerBookingFlowV2 /></TenantWrapper>} />

        <Route path="*" element={<NotFound />} />
      </RouterRoutes>
      </ErrorBoundary>
      {/* Shows the doctor's phone-unlock code on whatever screen is open on the computer. */}
      {aiConsultationOn && <PhoneUnlockPrompt />}
    </>
  );
};

// Booking self-service search moved to staff-only "Check Booking" — send anyone
// still hitting the old public /:orgSlug/manage URL back to the booking flow.
const ManageRedirect = () => {
  const { orgSlug } = useParams();
  return <Navigate to={`/${orgSlug}/book`} replace />;
};

// Old standalone Attendance Calendar route -> the Reports area
const AttendanceCalendarRedirect = () => {
  const { orgSlug } = useParams();
  return <Navigate to={`/${orgSlug}/dashboard?view=attendance-calendar`} replace />;
};

// Legacy booking redirect - redirects old /booking-details/:bookingId to org-scoped URL
const LegacyBookingRedirect = () => {
  const { user, profile, loading } = useAuth();
  const location = useLocation();

  if (loading) {
    return <LoadingScreen />;
  }

  // Not logged in - redirect to org finder
  if (!user || !profile) {
    return <Navigate to="/login" replace />;
  }

  // Get org slug from profile
  const orgSlug = profile?.organizations?.slug;
  if (!orgSlug) {
    return <Navigate to="/login" replace />;
  }

  // Extract booking ID from path
  const bookingId = location.pathname.split('/').pop();

  // Redirect to org-scoped booking details
  return <Navigate to={`/${orgSlug}/bookings/${bookingId}`} replace />;
};

const Routes = () => (
  <BrowserRouter>
    <AppRoutes />
  </BrowserRouter>
);

export default Routes;
