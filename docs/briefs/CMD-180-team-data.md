# Brief: Team data (schedule, leave, staff phone), no screens · CMD-180

**Builder:** A · **Lead / QC:** lead session · **Migration:** 028 · **Branch:** `feature/CMD-180-team-data` · **Blocks:** CMD-163 (Home attendance badges and card), CMD-76

## Why
Sadin 2026-11-29: no stopgap `due_time` columns. Build the real Team data from the approved Team boards (canvas page Team: Schedule = weekly pattern per person per branch plus one-day changes; Leave = leave for any staff) and add `users.phone` (dummy numbers in the LOCAL seed only). CMD-163 then reads "who is due when" and "who is on leave today" from it.

## Scope (lead's cut, 2026-11-29)
In 028: `users.phone`; `team_rules` (annual 18, sick 12, year start 17 July, late grace 10); `staff_shift_pattern`, `staff_shift_override`, `leave_request` (one person key: user_id XOR dentist_id, composite FKs inside the org, CHECKs, no two approved leaves of one person overlap); RLS (read only, no direct writes); `team_day(branch, date)`; ONE write, mark leave, as an action (`act_attendance_mark_leave`, audit row in `action_log`; undo only if the act layer gives it cheaply: it does not, so none).
Deferred to the Team screens ticket (not built): writes for schedules, leave requests and decisions, leave balances, who-is-on-leave lists, every screen, people with no login and no practitioner profile.

## Decisions (answers to the step-0 questions)
1. No-login people: deferred (key by user_id | dentist_id; a practitioner with a login is keyed by dentist_id).
2. Branch per row; "other branch" = a row at that branch.
3. Year start stored as Gregorian month/day (17 July default).
4. The boards win: everyone with a login reads their own schedule, leave and attendance rows; "front desk: no Team" means no access to others' rows.
5. No plain table writes for now; the one write is an `act_` function.
6. Old `attendance` and `dentist_attendance` stay untouched (team_day only reads them).
7. No schedule row = no badge, no card. Local seed: full weekly schedules for the Bright Smile test staff, one person on leave today, one not checked in.
8. Late grace comes from `team_rules` (default 10 minutes).

## Gates
`npm test`, `npm run build`, `npm run test:rls` 3 runs in a row on the shared local DB (lock `/tmp/clinicmd-localdb.lock`), rollback round trip (apply, rollback, apply), value tests (parity, override, half day, overlap refused, other branch, role matrix, 42501), `EXPLAIN ANALYZE` of `team_day`. Commit, do not push. Hand back SHA plus a Not verified list.
