// Build-time feature flags, baked in via Vite's `import.meta.env.VITE_*` at
// Docker build time (see docker-compose.yml / docker-compose.dev.yml build
// args) — same mechanism as VITE_POSTHOG_KEY in lib/analytics.js.

// Membership (prepaid wallet + tiers) is intentionally OFF in production: the
// DB migrations that create the memberships/membership_tiers/
// membership_transactions tables are deliberately not applied there. ON in
// staging. Every membership entry point in the UI must check this before
// rendering or querying.
export const MEMBERSHIP_ENABLED = import.meta.env.VITE_ENABLE_MEMBERSHIP === 'true';

// Customer-to-customer referral rewards (migration-078). Independent of
// MEMBERSHIP_ENABLED — the referral credit ledger has no dependency on the
// membership tables, so it can ship to production on its own timeline.
export const CUSTOMER_REFERRALS_ENABLED = import.meta.env.VITE_ENABLE_CUSTOMER_REFERRALS === 'true';

// Voucher issue/redeem/balance tracking (migration-071), replacing the manual
// Excel workbook. Independent of the other flags. Gate on this before every
// voucher entry point until the migration has been promoted to production.
export const VOUCHER_ENABLED = import.meta.env.VITE_ENABLE_VOUCHERS === 'true';

// Automated customer outreach (win-back / review-request / etc, migrations
// 102-110) — rules, templates, review queue, message log, provider config.
// Not yet launched anywhere; gate every outreach entry point behind this
// until the schema has been promoted to production.
export const OUTREACH_ENABLED = import.meta.env.VITE_ENABLE_OUTREACH === 'true';

// Platform super-admin area for cross-tenant commission/revenue-share
// configuration (migrations 113-117). Gate all platform-admin routes and
// components behind this flag until schema is promoted to production.
export const PLATFORM_ADMIN_ENABLED = import.meta.env.VITE_ENABLE_PLATFORM_ADMIN === 'true';

// Doctor consultation (voice recording, AI summary, X-ray/photo analysis) on
// In-Progress bookings. Needs the consultations table + consultation-* storage
// buckets and Edge Functions; AI steps also need OPENAI_API_KEY.
export const CONSULTATION_ENABLED = import.meta.env.VITE_ENABLE_CONSULTATION === 'true';

// New app shell (Astryx sidebar + frame) replacing StaffSidebar + AppHeader inside
// components/ui/AppShell.jsx (CMD-149). ON in production: set in deploy.yml and declared as
// an ARG in the Dockerfile (CMD-178). With it off, no Astryx code or CSS is in the build.
// Run locally with VITE_ENABLE_NEW_SHELL=true npm run start:local.
export const NEW_SHELL_ENABLED = import.meta.env.VITE_ENABLE_NEW_SHELL === 'true';

// Patients list demo data (CMD-101): shows the board's lines that no real data feeds yet (the follow-up agent's note in the preview panel) so the screen can be checked against its board.
// OFF unless VITE_PATIENTS_DEMO_DATA=true is set for a local run; never set in deploy.yml or any env file.
export const PATIENTS_DEMO_DATA = import.meta.env.VITE_PATIENTS_DEMO_DATA === 'true';
