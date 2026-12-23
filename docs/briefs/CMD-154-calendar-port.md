# CMD-154 · Calendar port: scope and steps (DRAFT, step 0, no code)

**Status:** draft for Sadin, 2026-12-01 · **Lead:** lead session · **Follows:** `docs/PRODUCT-BRIEF.md` §10,
`docs/DESIGN-DIRECTION.md`, the approved Calendar boards (`tools/mockups/cal.py` 19 desktop, `phone_cal.py` 3 phone = 22).
**Read from `origin/main` (ba32cd5)**: local `main` is behind (no React 19 / Astryx there).
Not verified: nothing was run or opened in a browser; this is a read of code and generators only.

## 0. The one finding that shapes everything

The booking panel on the calendar is **not** `pages/booking-details-assignment-modal`. That folder is a legacy
standalone page (route `/:org/booking-details/:id`, four panels, ~1,800 lines) that the calendar does not use.
The real panel is **`src/components/ui/BookingActionModal.jsx` (2,681 lines, `variant="panel"`)**, opened from
`calendar/index.jsx` and also used by `BookingsList` and `BookingLookupPanel` (staff dashboard) and `bookingTransformers.js`.
It already holds: status flow, edit, extend, add treatment, rebook, assign dentist/chair, discount with approvers,
payment (PaymentModal, previous dues, membership), consultation entry, "⋯" overflow, unsaved-changes guard.
So step 1 is **a re-skin and re-shape of a working 2.7k-line panel, not a build**. The risk is regression, not size.

bookX reference (`~/Projects/bookX`, `origin/stage`) only matters as a behaviour check; the boards, not bookX, are the spec.

## 1. What exists vs the boards

| Board | Current component | Gap |
|---|---|---|
| FrontDeskDay | `calendar/index.jsx` + `CalendarGrid` (1,677) + `CalendarToolbar` + `CalendarBookingCard` | Needs-attention strip, agent marks on cards, running-late column note, legend: all missing. Grid itself is close. |
| Hover | `BookingHoverCard` | Board adds agent marks / chart alerts line. Small. |
| **Panel (Details)** | `BookingActionModal` details tab | Board: chart-alerts block, "Before the visit" (Scribe summary), agent "Confirmed by" chip, key-value rows, booked-by line, footer Check in / Reschedule / Open chart / ⋯. Today: 4 tabs (Details, Dentists, Discount, Payment), no alerts, no summary, no check in. |
| **Panel (Messages)** | none | New tab. Thread is per patient+address (`conversations`), not per booking. Needs a read. |
| **Panel (History)** | none | New tab. `action_log` has `target_id` + index, SELECT granted. Needs a read RPC and Undo wiring (012 already stores `undo`). |
| New booking (suggested times) | `QuickCreatePanel` (1,259) | Board adds suggested-times cards, patient chips, SMS-confirmation switch. Needs a slot-suggestion read. Separate step. |
| Empty slot menu | `EmptySlotChoiceMenu` | Wording/layout only. |
| Assign (unassigned) | `DentistAssignmentPanel` (legacy) / assign tab | Board shows reasons per person (lunch, hours). Needs availability read. |
| Running late + sent | none | New: attention strip + agent draft dialog. Depends on Follow-up agent (CMD-95) hand-off. |
| Empty / Loading / Error / Paused | partly (toasts) | Four states missing as designed screens. |
| 4-Day / Week / Month | `CalendarGrid` 4-day; no Week, no Month | Week (one practitioner) and Month (fill level) are new. |
| Bookings list | `BookingsList` (staff dashboard) | Restyle. |
| Practitioner day | grid filtered by dentist | "My column" + next-patient card are new. |
| Phone agenda / sheet / owner day | none (CMD-173 only fixed the phone calendar) | New agenda mode and bottom sheet. |

## 2. Proposed steps

Rule for every step: **flag-gated or behind the new-shell flag, old path stays until the step is accepted.**

| Step | What | Exit test | Stays untouched |
|---|---|---|---|
| **1 Appointment panel** | Rebuild `BookingActionModal` panel to the Panel / History boards + the 13 step-1 action boards (§3), on Astryx. Messages moves to step 5. | Front desk can open, view, edit, check in, collect payment, cancel, no-show, open consultation from a card with the old panel's behaviours unchanged (see §3 test plan). `npm test`, `npm run build`, `test:rls` green; lead QC in browser, all four roles. | Grid, drag-and-drop, blocks, transfers, QuickCreate. |
| **2 Grid + chrome** | Toolbar, attention strip, legend, cards with agent marks, hover card, four states (empty, loading, error, paused). | Same bookings render on the same slots as before (screenshot diff on seeded day); no change to drag positions. | `useCalendarDnd`, block/transfer panels. |
| **3 New booking, assign, views** | QuickCreate with suggested times, Assign with reasons, Week and Month, bookings list. | Suggested times match a manual check of hours, chairs, lunch, length on 3 seeded cases. | DnD, transfers. |
| **4 Drag-and-drop, blocks, transfers** | Restyle only (cards, ghost, dialogs) to the boards. | Drag, reschedule, reassign confirm, block add/edit/scope, transfer from calendar all pass the existing manual script. Highest regression risk, so last on desktop. | Data functions (`act_booking_reschedule`). |
| **5 Running late + agent drafts** | Late strip and approve-and-send dialog. | Draft appears only when the agent is live; Not now sends nothing. Depends on CMD-95 messaging being live. | |
| **6 Phone** | Agenda, columns toggle, booking sheet, owner day. | Opens as agenda on a real phone; sheet actions work with 44 px targets. | Desktop paths. |

Steps 1 and 2 can overlap only if one builder owns `calendar/index.jsx` at a time. Step 4 should not start before 1–3 are accepted.

## 3. Step 1 in detail: the appointment panel (FINAL, CMD-216; Sadin approved 2026-12-01)

**Ticket:** CMD-216 (child of CMD-154). Branch `feature/CMD-216-calendar-panel`, worktree `~/Projects/clinic-md-CMD-154`, from the
stack tip 16ec3d1 (rebase onto `main` after the Thursday release). Commit 1 = the split, done as 8e56968, awaiting lead QC.

**Tabs in step 1:** Details · Payment · Discount · History. **Messages is out** (step 5; it then sits between Details and Payment).

**Boards (canvas "ClinicMD Mockups", page 12 Calendar, row 2; generator `tools/mockups/cal.py` + `cal_panel.py`)**

| Board | Spec for |
|---|---|
| `CalFrontDeskPanel` | Details tab, footer **Check in · Reschedule · Open chart · ⋯** (⋯ = Book again, Add a treatment, Extend, Cancel, No-show) |
| `CalFrontDeskHistory` | History tab |
| Money boards `MoneyCollect*` | Payment tab and the collect flow (look only; `PaymentModal`/`useCollectPayment` stay) |
| `CalPanelDiscount` | Discount tab, within the user's limit: shared Percent/NPR + value, ticked same-day unpaid treatments, per-row "Own rate", reason (required), totals, **Apply discount** |
| `CalPanelDiscountApproval` | Any row above the role limit: yellow note + **Send to** approver picker, button **Send for approval** |
| `CalPanelDiscountWaiting` | Request sent and not yet decided: full amount still due |
| `CalPanelDiscountApplied` | Applied rows with **Remove** per row |
| `CalPanelDiscountClosed` | Fully paid, day closed, cancelled or no-show: no form, refund link to Money › Receipts |
| `CalPanelExtend` | Extend: longer variants from `getExtendOptions`, radio + **Extend to N min**; the overlap note is static text |
| `CalPanelAddTreatment` / `…Blocked` / `…Error` | Add a treatment form (treatment, date, time every 15 min within hours, practitioner, chair); `useBlockOverlap` message disables the button; save error inline, nothing saved |
| `CalBookAgainPlace` / `…Failed` / `…Done` | Book again pick-and-place: dark bar over the attention strip with Cancel, dashed ghost at the hovered slot, floating card at the cursor; refusal = red toast and the mode stays on; success = toast with **Open** |
| `CalBookAgainForm` | Book again form (Esc in pick mode, or from BookingsList / BookingLookupPanel where there is no grid) |

Copy on the boards is final. Values (names, prices, limits) are examples: the limit shown is the live role limit from `DISCOUNT_LIMITS`.

**Behaviour: unchanged except these three (all approved by Sadin):**
1. **Check in** (new): `bookings.arrived_at timestamptz NULL` + `act_booking_check_in(p_booking)` + `act_booking_check_in_undo(p_booking)`.
   "Arrived" is derived (Confirmed + `arrived_at` set). No enum change; money, reports and dues are untouched. Not staff attendance (CMD-196).
2. **Reschedule now moves the booking.** Today "Reschedule" on an active booking runs the rebook flow and creates a **second** booking
   (`useCalendarPanels.js` 187–213), leaving the original. Step 1: footer **Reschedule** = the same pick-a-time mode, but placing calls
   `act_booking_reschedule` (012, already used by drag-and-drop, via `actions.js`) on the same booking; Esc opens a form that also reschedules.
   **Book again** (⋯ menu, any status incl. done/cancelled/no-show) keeps today's create-a-new-booking behaviour, as drawn. Unit-test both paths.
3. **Extend** asks for a choice then a button (today one click applies). Same `onEditBooking({ treatmentId })` call.

**Reuse (Astryx first):** `Heading, Text, Badge, Button, Card, Stack, Toast, Theme` already used in Home; add Astryx Tabs,
side sheet and form controls (check the installed 0.7.17 list before writing a custom one). Keep, wrapped not rewritten:
`PaymentModal`, `ConfirmDialog`, `MembershipWalletCard`, `useCollectPayment`, `useBlockOverlap`, `AlertsBlock`, `SidePanel` until Astryx's sheet is proven.

**Data and functions**

| Need | Plan |
|---|---|
| Status change, cancel, no-show | Reuse `act_booking_set_status` (012). |
| Reschedule (move) | Reuse `act_booking_reschedule` (012). |
| Book again, Add a treatment | Reuse `createBooking` as today. |
| Payment, discount | Reuse `recordPayment`, `useCollectPayment`, `onApplyDiscount`, `fetchDiscountApprovers`. |
| **Check in** | **Migration 041** (claimed on CMD-154): column + the two functions. |
| **History** | **Migration 041**: read function `booking_history(p_booking)` over `action_log`, tenant + branch scoped, practitioners only for their own bookings; Undo calls the existing undo path. |
| Chart alerts, Scribe summary | Read only; hidden when empty. Check front desk can read alert fields under 019's RESTRICTIVE policies (risk). |
| Consultation link | Reuse, gated by `canOpenConsultation`. |

041 rules: SECURITY DEFINER, tenant + branch scoped like the other `act_booking_*`; staff/manager/admin execute (not admin_viewer for the
writes, not anon); rollback file; test:rls cases for every role + cross-tenant; local round trip via `with-dblock.sh`; **applied to prod
before the code reaches `main`**. The panel hides Check in and History if the functions are absent.

**Order of commits:** (1) split, no behaviour change [done, in QC] → (2) 041 + rollback + RLS tests → (3) restyle Details/footer/Payment
with Check in → (4) Discount tab boards → (5) Extend, Add a treatment, Book again, Reschedule-moves → (6) History tab. Lead QC after (1), (2) and at the end.

**Risks**
1. Regression in a panel the front desk uses all day (payment, discount approvals, locked/settled days). Split first, pure-logic tests.
2. Reschedule semantics change: front desk used to get a copy. Toast on success says "Moved to …".
3. RLS on chart alerts for front desk; history visibility for practitioners.
4. Shared callers (`BookingsList`, `BookingLookupPanel`) get the restyle and the Book again form (no grid there), no new tabs.
5. Panel must work in both shells until the new-shell flag is removed.

**Test plan:** unit tests for status/no-show gating, button sets, discount math and both rebook/reschedule paths; RLS cases for 041;
manual script on a seeded day: open from card, edit, check in then undo, reschedule (moves), book again (copies), add a treatment with and
without a blocked time, extend, collect cash and QR, partial pay, discount within limit / over limit / remove, cancel, no-show before/after
start, consultation link, locked day, unsaved-changes guard. Browser pass with agent-browser on `:4029`, four roles. Phone width not in step 1.

## 4. Decisions (Sadin, 2026-12-01)

1. Check in = nullable `arrived_at` + functions in migration **041** (040 is CMD-101). Not a new status.
2. The lead drew Discount, Extend, Add a treatment and Book again (13 boards, canvas v68); approved.
3. Messages tab out of step 1 (step 5).
4. Reschedule moves the booking; Book again creates a new one.

## 5. Step 2 in detail: grid + chrome (CMD-222; APPROVED by Sadin 2026-12-01 with the step-0 decisions; Builder C)

**Spec = boards** `tools/mockups/cal.py`: CalFrontDeskDay, CalFrontDeskHover, CalFrontDeskEmpty, CalFrontDeskLoading,
CalFrontDeskError (+ the toolbar/legend/attention parts of every Calendar board). Behind the new-shell flag; old path unchanged.
**Branch** `feature/CMD-222-calendar-grid` from A's tip (`feature/CMD-216-calendar-panel`), worktree `~/Projects/clinic-md-CMD-222`.
Rebase onto A's later commits when A reports; never edit A's files.

**Files C owns:** `CalendarToolbar.jsx`, `CalendarBookingCard.jsx`, `BookingHoverCard.jsx`, `CalendarGrid.jsx` (rendering only:
headers, now line, off-hours shading, lunch/blocks look), a new `AttentionStrip.jsx`, a new `CalendarLegend.jsx`, new state components.
**`calendar/index.jsx` and `hooks/*` belong to A until A reports commit 6.** C may add at most the mount points there AFTER that,
in one small commit the lead reviews. **Never touch:** `useCalendarDnd`, drag ghost/positions, block/transfer panels, QuickCreate, bookingPanel/.

**What to build (board → data rule):**
1. Toolbar: Today · ‹ › · date title (picker) · grouping dd · practitioner filter · view segment · ⋯ · New booking (role-gated; admin_viewer
   sees "View only"). View segment shows **only the views that exist today (Day, 4 days)**; Week/Month are step 3. Keep every keyboard shortcut.
2. Needs attention strip, from data we already load, no new queries: **unassigned** (count + first name/time → Assign opens the existing
   assign path), **not confirmed today** (Pending count → "See who" filters/scrolls; drop the "agent asked twice" wording unless that data exists).
   **Running late item: hidden** (no data until step 5). Nothing to show → the one-line "Nothing needs attention" state.
3. Cards to the board: name, time–time · treatment, status line, chips. **Alert chip** from the patient's alert data if a short label exists;
   otherwise keep today's notes icon (say which in the report). **New** from `isNewCustomer`. **Agent mark: hidden** (no source field yet).
   Faded done, selected/hover border+shadow, short-card one-line layout. "Running over" hatch only if derivable from status + now; else hidden.
4. Column headers: avatar initials, name, chair · hours. "Running late" chip hidden (step 5). Unassigned column header "Unassigned" + count.
5. Hover card to the board: name + status chip, time · treatment, dentist · chair, alert chips (if data), price · paid/not paid, Open chart,
   booking no. + hint line. Agent line hidden.
6. Legend row: only the entries whose marks can actually show (alert, New, running over if built); shortcuts hint.
7. States: Loading skeleton (aria-busy), Error with Try again (refetch) + Open bookings list, Empty/closed day with Go to next open day.
   "Agents paused" banner: out (no data).

**Exit test (from §2):** on a seeded day, the same bookings render in the same columns and slots as before (old-vs-new screenshots,
same date); drag still lands on the same slot; click still opens A's panel; all shortcuts work. Roles: admin, manager, staff, admin_viewer
(view only), practitioner (own column). `npm test`, `npm run build`, `test:rls` green (C adds no SQL; if it thinks it needs any, ask first).
Unit tests for any new logic (attention counts, label/format helpers).

**Order:** step 0 = read-only (map today's toolbar/card/hover/grid props and the alert/new data actually available; list board
items with no data) → report → lead OK → build 1, 3, 5 (no index.jsx needed) → 2, 6, 7 after A's commit 6. Report per checkpoint
with screenshots vs boards, differences, Not verified. Browser checks only when the lead switches :4029 to C's branch.

**Step-0 decisions (lead, after C's read, 2026-12-01):**
- Toolbar: restyle today's Dentist/Chair toggle and position filter (no new practitioner dropdown; that needs index.jsx). "⋯" holds the
  existing shortcuts content only. "View only" chip when `onNewBooking` is absent.
- `api.js` getCalendarBookings may change in two places only: add `arrived_at` to the select (cards show Arrived); add ONE batched
  `patient_alerts` read (`customer_id in ids`, `removed_at is null`), fail-open like the notes lookup (undefined on error → show nothing).
  Chip text = alert `text`, truncated; danger/caution = red. Fall back to the notes icon only when a patient has notes but no alerts.
  C proves staff/manager/admin_viewer can read it on local (019 policy: any role in the org) and adds a unit test for the mapping.
- No data → hidden: column chair · hours, per-dentist off-hours shading, Lunch (unless a manual block), closed-day copy, Week/Month.
- Assign (strip) = opens the booking panel (`onBookingClick`). See who = scroll to the first Pending card and ring it 2 s.
- Open chart (hover) = the same handler the panel's Open chart uses; grid carries `customerId`. Hidden where the panel hides it.
- Empty day = slim "No bookings on <date>" note above the grid, grid stays (drag-create still works). "Go to next day with bookings"
  only if the existing day-count cache gives it without a new query; else omitted.
- Error: restyle the existing error card; its 1-day refetch in 4-day view is a pre-existing bug → separate ticket, not fixed here.
- Attention strip mounts in index.jsx (C5, after A's commit 6), not inside the grid.
