# Brief: Home attendance badges and the "has not checked in" card · CMD-163

**Builder:** A · **Lead / QC:** lead session · **Stacked on:** `feature/CMD-180-team-data` (migration 028: `team_day`, `act_attendance_mark_leave`, `users.phone`). **No SQL in this ticket** (033 given back).
**Board:** canvas "ClinicMD Mockups", page 10 Home, manager row (HomeManagerNormal / Error / Paused): staff list badges and the Attendance card.

## What it does
- Manager's Today staff list: badge per person from `team_day`: practitioners "On time"; other staff "Checked in 8:25"; "Running N min late"; "Not checked in"; "On leave". Non-practitioners show "· due 8:30" in the subtitle. No schedule row, a day off or a shift not due yet = no badge; a person with no team row keeps the older attendance badge.
- Needs you: one "Sanjay Rai has not checked in" card per person `team_day` marks `not_checked_in` (past due time + grace, no check-in, no leave). It counts in the "N things need you" line and the badge. Call = `tel:` with `users.phone` (hidden when empty); Mark as leave = action `attendance.mark_leave` (audit row), then the card and the badge refresh.
## Decisions (lead)
No "chair has no assistant" sentence (no data); no Undo on Mark as leave (the action has none); no pronoun in the copy (the board says "He"; we write the first name); the card time (board "8:45 am") is left out (team_day does not return when it became true); `team_day` is read from the client, so `home_today` / `home_needs_you` are untouched. A failing `team_day` drops only the badges and the cards. Managers only (owner and others are not asked).
## Gates
`npm test`, `npm run build`; the screen against local data (seed from CMD-180) in the browser is for the lead's check. Commit, do not push.
