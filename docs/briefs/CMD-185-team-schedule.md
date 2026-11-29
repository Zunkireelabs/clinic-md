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

## Rules (decided)
- Person key: `user_id` XOR `dentist_id` (a practitioner with a login is keyed by dentist_id). Weekday 0 = Sunday. Times Asia/Kathmandu.
- Roles: admin (all branches), manager (own branches, may edit their own schedule), `admin_viewer` read only through `team_week` (hours, no override reason), staff / practitioner see only their own row. Agents and every other role are refused writes.
- Pattern edit: `act_team_set_pattern(person, branch, days[], applies_from, every_n_weeks)` replaces that person's pattern at that branch from `applies_from` on (earlier patterns are closed the day before; later ones are removed). A weekday not in `days` is a day off. `applies_from` may not be in the past.
- One-day change: kind `hours | off | extra | other_branch`; the row sits at the branch where the person works that day; reason is visible to managers and the owner only. Not in the past. `act_team_clear_day` goes back to the weekly pattern.
- Copy last week: writes the changes needed so this week resolves like last week at that branch; safe to run twice (second run writes nothing). Past days of the current week are left alone.

## Acceptance (SQL, checkpoint 1)
`npm run test:rls` 3x, rollback round trip, value tests: role matrix (admin, manager own / other branch, staff, practitioner, admin_viewer), cross-org refusal, past-date refusal, pattern replace and day-off, every-2-weeks parity vs `team_day`, copy-last-week idempotency, admin_viewer sees no reason, `team_week` agrees with `team_day` for the same date.

## Not verified (to be filled at handback)
