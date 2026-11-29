# Brief: Team Schedule (week grid, weekly pattern, one-day changes, My schedule) · CMD-185

**Builder:** A · **Lead / QC:** lead session · **Migration:** 034 · **Branch:** `feature/CMD-185-team-schedule` (off 8e7423d) · **Builds on:** 028 (CMD-180)

## Boards (canvas "ClinicMD design direction", Team page)
TeamSchedWeek (grid), TeamSchedPattern (weekly pattern editor), TeamSchedOneOff (one-day change), TeamSchedMine (practitioner / front desk, read only), and the Team tab strip People | Schedule | Leave | Attendance. Tabs whose screen does not exist yet stay hidden, not dead links.

## In scope
- SQL 034: `team_week` (read), `act_team_set_pattern`, `act_team_set_day`, `act_team_clear_day`, `act_team_copy_week` (writes). All writes: role and branch scope checked inside, one `action_log` row, no direct table writes.
- Screens after the functions work (second checkpoint): week grid, pattern editor, one-day change, My schedule.

## Out of scope (named so nobody is surprised)
- Leave (own ticket, Builder B, own migration; 028's leave tables untouched). Leave shows on the grid only as read data from `team_day`-style rules (approved leave cells).
- "Needs a look" gap card (its own ticket: the gap rule is a product decision). The week view leaves a clean slot above the grid; no stub.
- "Ask for a change" on My schedule (needs a request table and a Home card; follow-up). The button is not rendered.
- Chairs-with-a-practitioner row, Export, Nepali (BS) date headers (Gregorian only, follow-up for the whole app), phone boards.
- Enforcing bookable-inside-shift in the booking path.
- **Limit:** people with no login and no practitioner profile (an assistant) are not representable (028), so they are not on the grid.

## Also not built (found while reading the boards)
- "Ask for a change" on My schedule (needs a request table and a Home card): the button is not rendered.
- "N bookings fall outside the new hours / Move to Dr X / Save and move bookings" in the one-day drawer and "No booked patient falls outside the new hours" in the pattern drawer: no rebooking logic exists. Saving never moves a booking.
- Leave cells on the grid (CMD-191 adds them from its own read); the Leave tab and the My-leave card appear only when `pages/team/leave/LeavePage.jsx` and `MyLeaveCard.jsx` exist (`import.meta.glob`, no build break).

## Known limits
- `other_branch` for a person does not clear a one-day change that person already has at their home branch the same day.
- A person without a login or practitioner profile is not on the grid (028).
- A practitioner is addressed by `dentist_id`; passing their login's `user_id` is refused.

## Routes and files
`/:org/team` forwards (manager, owner, viewer to schedule; others to me); `/:org/team/schedule`; `/:org/team/me`. `src/pages/team/` (TeamTabs, TeamEntry, MyWorkPage, teamCopy), `src/pages/team/schedule/` (SchedulePage, PatternDrawer, DayDrawer), `src/services/teamApi.js`. No sidebar item yet (the nav registry is the shell ticket's).

## Rules (decided)
- Person key: `user_id` XOR `dentist_id` (a practitioner with a login is keyed by dentist_id). Weekday 0 = Sunday. Times Asia/Kathmandu.
- Roles: admin (all branches), manager (own branches, may edit their own schedule), `admin_viewer` read only through `team_week` (hours, no override reason), staff / practitioner see only their own row. Agents and every other role are refused writes.
- Pattern edit: `act_team_set_pattern(person, branch, days[], applies_from, every_n_weeks)` replaces that person's pattern at that branch from `applies_from` on (earlier patterns are closed the day before; later ones are removed). A weekday not in `days` is a day off. `applies_from` may not be in the past.
- One-day change: kind `hours | off | extra | other_branch`; the row sits at the branch where the person works that day; reason is visible to managers and the owner only. Not in the past. `act_team_clear_day` goes back to the weekly pattern.
- Copy last week: writes the changes needed so this week resolves like last week at that branch; safe to run twice (second run writes nothing). Past days of the current week are left alone.

## Acceptance (SQL, checkpoint 1)
`npm run test:rls` 3x, rollback round trip, value tests: role matrix (admin, manager own / other branch, staff, practitioner, admin_viewer), cross-org refusal, past-date refusal, pattern replace and day-off, every-2-weeks parity vs `team_day`, copy-last-week idempotency, admin_viewer sees no reason, `team_week` agrees with `team_day` for the same date.

## Gates at handback (tip below)
- Shared local DB with 034 applied: `test:rls` x3 = PASS 3589 each, 0 FAIL. Private-copy rollback round trip: 0 functions after rollback, re-apply ok. `npm test` 616 pass, `npm run build` ok.
- `team_week` timing (rolled-back seed, shared DB): Bright Smile branch-week 42 rows ~1 ms; 56 people with a 6-day pattern each + 10 one-day changes = 392 rows ~2-3 ms.

## Not verified
- **No screen has been opened in a browser.** agent-browser's saved logins do not fit the two-step login form (email, then password), and I would not put a test password on a command line. The grid, both drawers and My work are covered by the build and `teamCopy` tests only. The lead or the owner should open /team/schedule as manager, owner, admin_viewer and /team/me as a practitioner.
- Not compared against the boards pixel by pixel; the cell colours use theme tokens, not the board's exact greys.
- The Astryx Drawer / SegmentedControl props were read from source, not seen rendering.
- Nothing was written through the screens (no click-through of save, clear, copy week); the SQL behind them is tested.
- `other_branch` limit (see Known limits). Booked patients are never moved or counted.
