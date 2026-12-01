# CMD-195 Team People: brief (lead, 2026-12-01)

Builder B. Base: `e04460f` (CMD-191 tip). Branch `feature/CMD-195-team-people`. Migration **037** + rollback.
Boards (final): `temp_ss/canvas-project-v63/TeamPeople*`, `TeamPerson*`, `TeamAdd`, `TeamDeactivate`, `TeamPin`, `TeamFrontDeskLink`. Desktop only; phone is CMD-194.

## Sadin's decisions (2026-12-01)
- **Split.** This ticket: People list, person page, add a person **without a login**, deactivate, reset PIN.
  Email invite, change access and sign out other devices (the service-role edge functions) go to a new ticket with its own security review.
- **Owner only** (role `admin`) may deactivate, reactivate and reset PINs. Managers see their branches' people, add people (no login) and edit profiles.
  admin_viewer sees everything read-only, with no buttons. Staff and practitioner don't get People: they land on `/team/me` (TeamFrontDeskLink copy).

## Lead's scope calls (the boards leave them open; each cut is a follow-up ticket via the PM)
| Q | Call |
|---|---|
| Q1 person with no login and no practitioner profile | A `dentists` row with `is_treatment_staff=false` (the existing Support type). No new table. |
| Q3 email / NMC / job title | Not in this ticket. The title is `dentists.position` (profile) or the access level (login only). Hide the NMC and email rows. → follow-up |
| Q4 several branches | Show the home branch only. → follow-up |
| Q6 invite states | Out (split). The login chip shows `Active` / `No login` only. |
| Q8 Treatments row | Hide it. → follow-up |
| Q9 "Tell the patients" | Leave the checkbox out. |
| Q10 last working day | Deactivate takes effect now. No future date. |
| Q11 temporary PIN | Keep the 022 behaviour. Fix the copy: drop "works once, then she picks her own". → follow-up for a must-change flag |
| Q12 / deactivate with future bookings | **Blocked** while the person has future bookings. The sheet lists them, each linking to the booking, and Deactivate stays disabled until the count is 0. The same rule applies to turning off "takes bookings". No reassign action in this ticket. |
| Free after 2 pm tile, Message button, Performance tab | Hide them. Three tiles from team_day. → follow-up |
| Export | Client CSV of the loaded list. |

## Must (security)
- **A deactivated login must lose access at once, in the DB.** Today `get_user_role()` (and the org/branch helpers) read `users` without `is_active`,
  so a live session keeps full access after deactivate. In 037, make the helpers return NULL for an inactive user, and prove it in test:rls:
  deactivated staff, manager and admin each see 0 rows and can write nothing. Keep the helpers zero-argument, STABLE and SECURITY DEFINER, with search_path set (CMD-200, migration 039, wraps them next).
- All writes go through the 012 action layer (`act_team_*`), one action_log row each. Owner-only checks live in the function, not just the UI. Every function is org-scoped.
- New policies use the wrapped form `(SELECT fn())` (CMD-200 convention).
- The PIN never lands in action_log, any table, or any log.

## Parts
1. **Data (037)**, no screens. `team_people(p_branch)`: one call for the list (person, kind login/profile, access, branch, active, today state via team_day's rule, not copied). A person's future bookings read. `act_team_add_person`, `act_team_update_profile`, `act_team_deactivate` / `act_team_reactivate`; the helpers' is_active fix. Rollback, test block (3u). Gate before part 2: test:rls x3 under the lock, plus the rollback round trip.
2. **Screens**: list (6 states) → person page (3 roles, tabs link to Schedule/Leave; Attendance/Pay hidden until 196/197) → Add → Deactivate → PIN → FrontDeskLink; the People tab replaces the old "Practitioners" entry.

## Acceptance
A1 Manager sees only their branches; owner sees all, with a branch filter; admin_viewer sees all with no buttons. Staff and practitioner go to /team/me.
A2 Add (manager or owner) creates a no-login person who shows on the list as `No login`. One action_log row.
A3 Deactivate and reactivate: owner only (DB-enforced). Blocked while future bookings exist. Afterwards a deactivated login sees nothing and can write nothing (test:rls).
A4 Reset PIN: owner only. Shown once. Not stored or logged in plain text. The lock after 5 tries is unchanged.
A5 Other org: can't read or change anything (test:rls).
A6 npm test, npm run build, test:rls x3 green; the rollback round trip is clean.
A7 Every board state checked in the browser at 1440 with screenshots; cut items are hidden, not dead.
A8 The handoff ends with a "Not verified" list.
