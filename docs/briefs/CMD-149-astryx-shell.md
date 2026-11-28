# Brief: Astryx foundation + new app shell · CMD-149

**Builder:** B (clinic-md-02) · **Lead / QC:** lead session · **Epic:** CMD-80 (Phase 3: new shell and Home) · **Blocks:** CMD-76 Home
**SQL:** none · **Branch:** `feature/CMD-149-astryx-shell` from `origin/main` (worktree `~/Projects/clinic-md-CMD-149`)
**Commit this brief** as `docs/briefs/CMD-149-astryx-shell.md` in your first commit.

Read first: `docs/DESIGN-DIRECTION.md` §2, §6, §9, §12 · `docs/SITEMAP.md` §2 · `docs/briefs/CMD-76-home.md` §3, §5 ·
the spike report `git show origin/feature/CMD-77-astryx-spike:docs/spikes/CMD-77-astryx.md` (sections 2–5 are your install
guide; the spike's code is on that branch, copy from it, do not merge it).

## 1. What this ticket is

Today's sidebar and 48 px header are replaced by an Astryx `AppShell` with the target sidebar (SITEMAP §2). It sits behind a
**new build flag, off in production**. Today's screens keep working inside it, unchanged. No new screens, no new data.

Sadin decided (2026-11-27):
1. The sidebar shows the target items now. Each item opens **today's** screens, with tabs where one area gathers several old pages.
2. **Inbox and Agents are hidden** until their screens ship. No placeholders.
3. **Phone:** this ticket uses Astryx's own small-screen menu. The approved bottom bar (4 tabs + More) is a separate ticket that comes next.

## 2. The flag

- `NEW_SHELL_ENABLED = import.meta.env.VITE_ENABLE_NEW_SHELL === 'true'` in `src/lib/featureFlags.js`, with a comment in the
  style of the others. **Do not** add it to `.github/workflows/deploy.yml` or any env file: prod stays off.
- Run locally with `VITE_ENABLE_NEW_SHELL=true npm run start:local`. Never `npm start` (it may point at prod).
- **Flag off = today's app exactly.** Same DOM, same bundle: Astryx code and CSS must not be in a flag-off production build
  (check 7). Put all Astryx imports, including the four CSS imports, in the new-shell module and reach it only through the flag.
  The patient side (`/:org`, `/:org/book`, account pages, `/platform`) must never load Astryx.

## 3. Install (exact versions, no `^`)

React 19.3.1 and Tailwind 4.3.5 are already on `main` (CMD-82), and react-helmet and autoprefixer are already gone. Add only:
```bash
npm install -E @astryxdesign/core@0.7.17 @astryxdesign/theme-neutral@0.7.17 @stylexjs/stylex@0.19.2 @fontsource/noto-sans-devanagari@5.2.8
npm install -D -E @astryxdesign/cli@0.7.17
```
Then `npm ci` must pass (CI and the Dockerfile use it). Use 0.7.17, the version the spike proved. If `npm view @astryxdesign/core version`
shows something newer, write the number in the hand-back. Do not upgrade.

CSS: the layer order line `@layer reset, theme, base, astryx-base, astryx-theme, components, utilities;` must come first. Spike §5.1 says
why: unlayered CSS beats every layer, and `@import`s must come before any `@font-face`. Check that today's screens look the same
with the flag on, because the global reset and layer order now apply to them too (check 5).

Theme: copy `src/theme/clinicTheme.js` from the spike branch (neutral theme + the three agent tokens, light and dark). Try
`npx astryx theme build` for a built theme. If it works, use it. If not, keep the runtime theme and say why in the hand-back.

## 4. Where the change goes

There is **one** shell today: `src/components/ui/AppShell.jsx` (StaffSidebar + AppHeader + content frame). It is used by
`branch-manager-dashboard`, `branch-staff-dashboard`, `consultation` and `patient-chart`. With the flag on, that component
renders the Astryx shell instead of `StaffSidebar` + `AppHeader`. With the flag off it is untouched.

Keep, with the flag on:
- the same props contract (`banner`, `floating`, `aside`, `asideOpen`, `variant="fill"` for the calendar), so no page changes;
- `CommandPaletteProvider` and ⌘K, `useAppScroller` (the scroller ref), and scroll-to-top on view change;
- the content frame's inner look (today's screens keep their own colours and background; only the chrome changes).

Every job the old header does must still be reachable with the flag on: branch switcher (all-branches included),
notifications bell, search/⌘K, the realtime status, the profile menu with sign out, and the Assistant toggle where a page passes
`aside`. **Where each one sits is set by section 5.** Do not choose a place yourself; ask the lead.

## 5. The sidebar (and anything drawn above the page)

Astryx `AppShell` + `SideNav`/`SideNavItem` (badge via `endContent`), `DropdownMenu` for the branch switcher (spike §4 names).
The active item has a grey background, never a colour (design direction §6). Icons: today's `AppIcon` names.

**Chrome as drawn on the approved Home boards: step 0, before you build §5.** Read the canvas "ClinicMD Mockups"
(https://claude.ai/artifact/DDYuBuT3fvosAvUBBzRtmz, page "home", 20 boards; Artifact tool, action `read`) and any Foundations
(FND) boards that draw the shell. Send the lead (SendMessage `clinic-md-18`) a short report, quoting exact text and naming the boards:
- the sidebar from top to bottom on the owner Normal and front-desk Normal boards: clinic name or logo, the branch switcher's text,
  the items in order with their icons and badges, where Settings sits, and what the user row shows;
- whether there is a top bar above the page, and where (if anywhere) search/⌘K, the bell, the Ask or tell bar, a realtime status,
  the profile menu and a collapse control appear;
- the sidebar width, content max width and page padding, if readable.
The lead turns your report into this section. Build §2–§4 and §6 while you wait; do not place the §4 jobs until the lead answers.

### Items and what they open (today's `?view=` URLs, so every old link keeps working)

| Item | Opens | Tabs (an `AREAS` entry in `areaTabsRegistry.js`, existing `AreaTabs`) |
|---|---|---|
| Home | `dashboard` | none (Home replaces it in CMD-76) |
| Calendar | `calendar` | Calendar · then today's Bookings tabs in their order: All bookings, New booking, Check booking, Collect payment, New membership\*, New voucher\* |
| Patients | `customers` | none |
| Money | `package-overview` | All packages · Issued · then Memberships\* (All memberships, Collection, Wallet usage) · Vouchers\* (All vouchers, Issued) |
| Team | `dentists` | {staff label, e.g. Dentists} · Attendance · Payroll |
| Reports | `all-reports` | none (Reports keeps its own navigation) |
| **Settings** (footer) | `settings` | Settings keeps its own navigation; **Outreach**\*\* is added as the last tab |

\* only when its flag is on (as today). \*\* only when `OUTREACH_ENABLED`, admin only (as today).
Inbox and Agents: not shown. Leave a one-line `shortcut:` comment where they will go.

**Roles: no one gains or loses access to any page.** An item shows when the role can see at least one of its tabs under
today's rules (`roles`, `overallHidden` in `navRegistry.js` / `areaTabsRegistry.js`). A tab shows under the same rule. Do
not copy the target role table from CMD-76 §3: where it differs from today's rules (e.g. the practitioner has no Home, Team,
Reports or Settings today), today's rules win. List every difference in the hand-back.

The old Bookings, Packages, Memberships, Vouchers, Staff, Attendance, Payroll and Outreach items disappear from the sidebar
**only with the flag on**. Their URLs keep working and highlight their new parent item. The flag-off sidebar is unchanged.
Make the new mapping **data**, not JSX: one registry the sidebar, the tabs, ⌘K and the active-item logic all read
(⌘K must still find every old page by its old name).

## 6. Phone (below Astryx's breakpoint)

Astryx `AppShell`'s own collapsed menu (the hamburger, spike §7). No bottom bar in this ticket. Today's floating bottom nav and
its `pb-24` spacing must not show with the flag on. No horizontal page scroll at 390 px.

## 7. Acceptance checks (the lead re-runs every one)

1. `npm test` and `npm run build` pass. A new Vitest test covers the mapping: for each role (staff, manager, admin,
   admin_viewer, practitioner) × {one branch, all branches}, the visible items and tabs, compared with today's per-view rules
   (a view visible today is reachable with the new shell, and nothing new is reachable).
2. `npm ci` passes on the final lockfile; `npm ls` shows no invalid peers.
3. Flag on, `npm run start:local`: sign in as admin, manager, staff and practitioner (agent-browser saved logins). The sidebar
   matches §5 and the boards for each role, and every item and tab opens its page with no console errors.
4. Flag on: every job in §4 works (switch branch including All branches, ⌘K finds "Payroll" and "Bookings", the bell opens,
   sign out, the Assistant panel opens on a page that has it, and the calendar (`variant="fill"`) still fills and scrolls itself).
5. Flag on vs flag off, screenshots at 1440 of the content area for Dashboard, Calendar (Day), Bookings, Patients, a patient
   chart, Packages, Staff, Reports, Settings and the consultation page: the content is the same apart from the chrome. This
   also closes CMD-82's open item, "no every-screen pass after the Tailwind 4 upgrade": also look at those screens flag-off and
   list anything broken (fixing them is a new ticket, not this one).
6. Flag on at 390 px: the menu opens and closes, every item is reachable, no horizontal scroll, and nothing hides behind a bottom nav.
7. Flag off: `npm run build`, then `grep -r -l "astryx\|--color-agent" build/` finds nothing, and the main JS/CSS sizes are within
   1 kB of `origin/main`'s. Flag on: record the sizes of the main JS/CSS and of any Astryx chunk, and confirm the patient booking
   flow (`/:org/book`) loads no Astryx file (network tab).
8. Keyboard: Tab reaches every sidebar item and the branch switcher, Enter opens them, and focus is visible (design direction §9).
9. No raw hex in the new shell code: colours come from Astryx tokens or the theme file.

## 8. Hand-back (SendMessage to the lead by name; do not push)

Commit list, test and build output, the screenshots (`docs/qa/CMD-149/`), the sizes from check 7, the role differences
from §5, the Astryx version note, the theme-build result, and a **Not verified** list.

## 9. Not in this ticket

Home screen (CMD-76) · phone bottom bar (next ticket) · Inbox/Agents screens · restyling today's screens or the brand purple ·
dark mode (not looked at) · renaming the seven `--color-*` names that collide with Astryx's (zero `var()` uses today, spike §5.2;
re-grep and report if that changed) · react-router upgrade.
