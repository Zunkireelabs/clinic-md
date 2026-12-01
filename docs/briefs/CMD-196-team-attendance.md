# CMD-196 Team Attendance: brief (lead, 2026-12-01)

Builder C. Base: `e04460f` (CMD-191 tip). Branch `feature/CMD-196-team-attendance`. Migration **038** + rollback.
Boards (final): `temp_ss/canvas-project-v63/TeamAttToday.dc.html`, `TeamAttMonth.dc.html`. Desktop only (phone is CMD-194).

## Sadin's decisions (2026-12-01, "lead's defaults")
- Month view = the **Gregorian calendar month** for now (Nepali BS dates come later, CMD-193). Headers show Gregorian dates; no BS converter in this ticket.
- **Mark someone** = mark present **and** mark leave.
- Managers (own branches) and the owner may edit **today and the past 7 days**. Older days are read-only. Every change: one action_log row, undoable.
- **Add note** is allowed on any row, even with no check-in.
- Month grid: **late = present with a late marker**; **L = leave only**. P / late-dot / L / S (sick) / A / day off.
- Someone working at another branch appears under the branch **where they worked**.
- admin_viewer: read-only, no phones. Staff and practitioner: no Attendance tab.

## Lead's calls
- The source ("desk PIN" / "phone" / "manager") and "marked by" are new nullable columns. Old rows show no source. **Trace every attendance inserter** (PIN desk flow, phone, manager) and set the source in each one. List them in the handoff.
- `team_month(p_branch, p_from, p_to)` shares the state rule with `team_day` (one definition, called by both). Don't copy it.
- Export = a client CSV of the loaded rows.
- New policies use the wrapped `(SELECT fn())` form (CMD-200 convention). Writes go through the 012 action layer (`act_attendance_mark_present`, `act_attendance_add_note`, plus undo), the same path as mark_leave.

## Parts
1. **Data (038)**: columns, team_month, the actions, rollback, test block. Gate before part 2: test:rls x3 under the lock, plus the rollback round trip.
2. **Day screen**: reuse `homeApi.getTeamDay`; source/marked-by/note, Mark someone, Export, empty/loading/error states.
3. **Month screen**: team_month, legend, working days so far.

## Acceptance
A1 Day state and late minutes equal team_day for the same date. Home badges are unchanged (asserted).
A2 Month state per person per day equals team_day for that date (check on a seeded week).
A3 Edits: manager (own branches) and owner only, today through the past 7 days. Older days are refused in the DB. admin_viewer, staff and other orgs are refused (test:rls). Undo works.
A4 Timing (scratch DB from a schema dump): team_month for 1 branch with 60 people × 31 days under 300 ms; owner across all branches (3×60) under 800 ms; EXPLAIN ANALYZE in the handoff. Seed: 60 people, 12 months of attendance, 200 leave rows. Clinics today are far smaller; this is headroom.
A5 npm test, npm run build, test:rls x3 green; the rollback round trip is clean.
A6 Both boards checked in the browser at 1440 with screenshots, every state.
A7 The handoff ends with a "Not verified" list.
