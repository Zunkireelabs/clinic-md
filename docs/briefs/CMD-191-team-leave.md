# Brief: Team Leave screens · CMD-191

**Builder:** B · **Lead / QC:** lead session · **Migration:** 035 (claimed in Plane) · **Branch:** `feature/CMD-191-team-leave` off `8e7423d` (the integration tip).
**Boards (canvas v63, `temp_ss/canvas-project-v63/`):** `TeamLeave` (Waiting for you / Coming up / Balances), `TeamLeaveApprove`, `TeamLeaveDecline`, `TeamLeaveEmpty`, `TeamLeaveRequest` (My work → Request leave). Phone boards are OUT.
**Sibling:** Builder A has Schedule on CMD-185 (migration 034, names `team_week`, `act_team_*`). A owns the route table (`/:orgSlug/team/leave` → my `LeavePage`), `TeamTabs.jsx` and `MyWorkPage.jsx`. I own everything under `src/pages/team/leave/`.

## 1. What this ticket is

028 gave the tables (`leave_request`, `team_rules`, the no-overlap trigger) and ONE write (`act_attendance_mark_leave`, one day). It has no table writes for API roles. This ticket adds every leave write as an `act_*` (permission, validation, one `action_log` row), the reads the Leave screen needs, and the screens.

## 2. Scope decisions (from the lead, 2026-11-29)

| Board says | We build | Why |
|---|---|---|
| Approve modal: "Approve and move 5 bookings", per-row move plan, Follow-up agent paragraph, "Her calendar is blocked…" | Read-only list of the booked patients (count; rows: date and time, patient, treatment) and a plain **Approve**. | Moving bookings and the agent message do not exist. Approved leave does **not** block booking slots today (bookable-inside-shift is a separate ticket), so the modal must not promise it. |
| "· N patients moved" under Coming up | Dropped. | Nothing records a move. |
| Cover lines ("Dr. Ritu Joshi can take 4", "Front desk would be empty 2–5 pm") | Dropped. | No data source. |
| Export (Balances) | Dropped. | Lead. |
| "Balances, 2083/84", "from 1 Shrawan" | Gregorian: "Balances, 2026/27". Footer line kept ("The year runs from {start date}. {n} annual and {n} sick days a year, set in Settings › Team rules."). | No BS converter (follow-up ticket). |
| "Add leave for someone" (button only, no board) | Reuse `RequestLeaveDrawer` with a **Person** select on top; title "Add leave for someone", button "Add leave". Auto-approved, `source = 'manager'`. | No new design. |
| Cancel (no board) | **Cancel leave** row action on pending and upcoming rows, with the existing confirm-dialog pattern. **No board exists for it**: the lead decided the placement. | Needed to undo a mistake. |
| Loading / error / the practitioner's pending and declined display (no boards) | FndStates patterns (skeleton rows, per-section error + Try again). Declined row shows the reason. | Lead. |
| "Sick leave: Today, from 2:00 pm" | Shown as "half day" (part = morning/afternoon). No clock times. | The table has no time column. |

## 3. Data (migration 035)

Writes (all `SECURITY DEFINER`, `search_path = public`, via `_act_resolve` / `_act_finish`, one `action_log` row each, target table `leave_request`). **None can be undone** (`act_undo` has no leave kind).

| Action (RPC) | Who | What |
|---|---|---|
| `act_leave_request(kind, from, to, part, note)` | any signed-in staff person for themselves (staff, practitioner, manager). Not `admin_viewer`. The owner (`admin`) records their own leave with Add leave instead (nobody sits above). | Pending request for the caller's own person (a practitioner login is recorded by `dentist_id`, branch = the dentist's branch; others by `user_id`, branch = their branch). |
| `act_leave_add(user_id, dentist_id, kind, from, to, part, note)` | manager (their branches) or owner | Approved at once, `source='manager'`, decided by the caller. Add for a practitioner uses `dentist_id` (same rule as 028). |
| `act_leave_approve(leave_id)` | manager (their branches) or owner | pending → approved. |
| `act_leave_decline(leave_id, reason)` | same | pending → declined. Reason required, 1–500 chars. |
| `act_leave_cancel(leave_id)` | the requester for their own **pending** leave; manager/owner for **pending or approved leave that has not ended** (`to_date >= today`) in scope | → cancelled. `decided_by` / `decided_at` are cleared (028's `lr_decision` constraint demands it); `action_log` keeps who approved. |

**Who may decide on whom (the main security rule).** Approve, decline, add and cancel-of-other follow one table, decided by the *target person's* role (a practitioner with a login counts as that login's role):

| Target person is | Manager of their branch may | Owner (`admin`) may |
|---|---|---|
| staff / practitioner | yes | yes |
| a manager | **no** (owner only) | yes |
| themselves | **no** (never self-approve, never add own leave; own pending can be cancelled) | yes (add) |
| an owner | no | yes |

`admin_viewer`, agents and service callers: read only (`FORBIDDEN`). A branch outside the caller's scope: `PERSON_NOT_FOUND` / `LEAVE_NOT_FOUND` (nothing about other clinics or branches leaks). Another clinic: same. No auth: refused at the grant (42501).

**Rules.** `kind ∈ annual|sick|unpaid|other`; `part ∈ full|morning|afternoon`, half day = one date; request `from_date >= today` (Kathmandu); span ≤ 366 days; add may start up to 31 days back (a manager records a sick day after the fact). A request that overlaps the person's own pending or approved leave is refused `LEAVE_OVERLAP`. **Race:** approve and add run the 028 trigger; `23P01` comes back as `LEAVE_OVERLAP` and the request stays pending (clean failure, no half state). Approving or declining an already decided row: `ALREADY_DECIDED`. Days: calendar days, 0.5 for a half day. **Shortcut:** weekly days off are counted (upgrade when 034's schedule is the source). No balance check: a request over the balance is allowed and the screen shows "over by N"; the manager decides.

Reads (STABLE, `SECURITY DEFINER`, scope inside the function like `team_day`; `authenticated` only):

- `leave_list(p_branch)` → pending, today and upcoming approved (and the caller's own history for My work): person, kind, dates, part, days, note, status, source, who decided and when, decline reason, `patients_booked`, and for pending the balance left after. Manager/owner/viewer: their scope. Everyone else: **own rows only**.
- `leave_bookings(p_leave)` → date, start time, patient name, treatment for the leave's person and days (practitioner leave only; statuses Pending, Confirmed, In-Progress).
- `leave_balances(p_branch, p_date)` → per person: annual left of total, sick left of total, unpaid taken, leave-year label ("2026/27"), year start and end. Year from `team_rules` (defaults 18 / 12 / 17 July). Counts **approved** leave only, clipped to the year; `other` counts against nothing. Everyone else sees their own row only.

**Not here:** leave on the Schedule grid (A's later pass reads my list), booking blocking, patient moves, Home "Needs you" arm for requests ("it shows here and on your Home": a follow-up, because it rewrites `home_needs_you` again), notifications to the requester, BS dates, a Settings › Team rules screen.

## 4. Screens (`src/pages/team/leave/`)

- `LeavePage.jsx` (default export; route is A's). Header "{Branch} · leave requests and balances", **Add leave for someone** (manager/owner only; hidden for `admin_viewer`), A's `TeamTabs` with the Leave badge = pending count.
  - **Waiting for you**: rows with Decline / Approve (hidden for `admin_viewer`, and for a request from a manager when the viewer is a manager: the row shows "Only the owner can decide this" in place of the buttons). Empty = `TeamLeaveEmpty` copy.
  - **Coming up**: Approved / Today chips, "Approved by {name}" / "Marked by {name} at {time}", row action Cancel leave.
  - **Balances, {year}**: table; footer line from `team_rules`.
  - Approve modal (read-only bookings list + Approve), Decline modal (reason required, "Tell {name} why", "{She} sees this on her phone." copy kept as on the board, with the person's name only).
  - Loading, per-section error with Try again, empty.
- `MyLeaveCard.jsx` (no props): "Leave this year" annual X of 18, sick Y of 12, rows pending / approved / declined-with-reason (+ Cancel on pending), **Request leave** button. A mounts it on `MyWorkPage` below the weekly-schedule card.
- `RequestLeaveDrawer.jsx`: `{ isOpen, onClose, onDone, forPerson? }`. Fields as the board: Kind, From, To, Part of a day, Note for your manager; live line "2 days. You will have 10 of 18 annual days left. 3 patients are booked with you then." (the board's "{manager} moves them…" clause is dropped). With `forPerson` mode "add": Person select first (the manager's branches; owner all), title "Add leave for someone", button "Add leave", no "booked with you" wording.
- Actions registered in `src/services/actions.js`: `leave.request`, `leave.add`, `leave.approve`, `leave.decline`, `leave.cancel`. Reads through a small `src/pages/team/leave/leaveApi.js`.

## 5. Acceptance checks

1. `npm run test:rls` (local, 3 runs): value tests for every action × role (staff, practitioner, manager of the branch, manager of another branch, owner, admin_viewer, other clinic's owner, anon, agent via service) incl. the matrix in §3, one `action_log` row per call (ok and refused), a manager cannot approve/add/cancel own or another manager's leave, owner can; overlap race on approve leaves the request pending; decline needs a reason; cancel clears `decided_*`; reads show own-only to non-managers; balances value-checked across a year boundary and for half days; `public` grants (no anon, no `authenticated` write on the table).
2. `npm test`, `npm run build` clean; component tests for the drawer live line, the approve/decline modals and the role-dependent buttons.
3. Rehearsal of 035 on a prod-schema copy (preflight, apply without yes, apply, verify, rollback, re-apply) is the lead's release step; I deliver `migration-035-team-leave.sql` + `-rollback.sql` and say it is not applied anywhere but local.

## 6. Risks

**Known limits (accepted by the lead):** days are calendar days (weekly days off included; `shortcut:` in `_leave_days`, upgrade to scheduled days via `_team_shifts` once 034 lands); no balance check (over-balance shows "over by N"); the owner cannot request leave, only add it; no undo for leave actions; leave does not block booking slots; test block is `3t` (A's 034 block is `3s`, 185 merges first).

- 035 must run after 028 (needs `leave_request`, `team_rules`); independent of 034 (A) and of 029–032.
- `tests/tenant-isolation.sql` is appended by A and by me: expect a text merge.
- No weekly-off awareness in day counts (shortcut above).
- "Only the owner can decide this" row copy for a manager's request is mine (no board).
