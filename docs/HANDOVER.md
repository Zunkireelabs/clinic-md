# Handover: feature/CMD-226-handover (2026-12-23)

One branch with all the unreleased ClinicMD work, so another developer can continue from it.
Ticket state lives in Plane (project ClinicMD, key `CMD`). This page only explains what the branch holds.

## Do not merge this branch into `main` as it is
`main` deploys to production on every push. This branch needs database migrations 033 to 041, which (per the lead's
2 December notes) are not in production, and it switches the new layout on (CMD-178). Use it to run, read and build
on. Release through the open PRs below, in order.

## Start here
1. `git fetch && git switch feature/CMD-226-handover && npm ci`
2. Read `CLAUDE.md`, `docs/DESIGN-DIRECTION.md` and `supabase/LOCAL_DEV.md`.
3. Local database: `supabase start`, then `./scripts/local-db-bootstrap.sh`. It applies every migration in the repo.
   Get `.env.localdb` values from your own `supabase status`. Never use production keys for local work.
4. `VITE_ENABLE_NEW_SHELL=true VITE_CALENDAR_DEMO_DATA=true VITE_PATIENTS_DEMO_DATA=true npm run start:local` (port 4029)
5. New work: branch from here as `feature/CMD-<n>-short-name`.

## What is in it

| Ticket | What | State on 2 December |
|---|---|---|
| CMD-162 to 164, 172, 178, 180, 181, 185, 187, 189, 191, 209 | Home cards, agent Activity, Team Schedule and Leave, launch polish, new layout on | PRs #53 to #64, approved by Anish |
| CMD-195, CMD-196 | Team People and Attendance (migrations 037, 038) | PRs #65, #66, need Anish's review |
| CMD-216 | New booking panel, check in, history (migration 041) | QC accepted, no PR |
| CMD-224 | Panel is read-only by role | QC accepted, no PR |
| CMD-222, CMD-223 | Calendar grid and toolbar to the boards | Measured (`docs/qa/CMD-222/measure-table.md`), Sadin has not signed it off |
| CMD-226 | Sidebar and booking panel to the boards | Partly measured, see below |
| CMD-101 | Patients list, preview, duplicates (migration 040) | Built, not QC accepted, not measured |
| CMD-166 | Home groups "Done by agents" | PR #43; conflicts resolved here |
| CMD-227 | Impeccable UI check (`docs/IMPECCABLE.md`) | Sadin has not decided how it may run |
| CMD-200 | RLS speed (migration 039) | Parked. Brief: `docs/briefs/CMD-200-rls-initplan.md` |
| OPS-80 | PR check for a ticket id in the branch name | PR #10 |

**Not in it:** money data, CMD-115 (PR #29, branch `feature/CMD-115-money-data`). It must not be merged until Sadin
signs off the Nepali calendar dates, and it conflicts with the later database tests.

## Known gaps
- **CMD-226, not measured:** Discount (form, Applied, Waiting), History, Assign, Extend, Add treatment, Book again,
  loading skeleton. Payment has no board.
- **CMD-101:** no measured comparison yet; phone 390 px not compared; owner "Overall" with several branches, more than
  50 patients and non-default merge picks not clicked through.
- **CMD-224:** the read-only panel has no board. The drag rule for practitioners on others' bookings is a
  `TODO(CMD-224)` in `CalendarBookingCard.jsx`.

## Waiting on Sadin
- Sidebar: the boards show Inbox and Agents, but those pages do not exist.
- Duplicates tab for front desk and read-only: the boards show it, the server refuses it.
- Whether practitioners should see "New booking" on the calendar.
- CMD-229: which snap rule drag-to-create uses.

## Rules that catch people out
- "Matches the board" means measured: board CSS (`tools/mockups/*.py`) against computed values in the app, in a table.
- Migrations are applied to production by hand, by Sadin, **before** the code that needs them reaches `main`.
- Release order: 033 to 036, then PRs #54 to #64 one at a time; then 037 and 038, then #65 and #66; then #53. The
  production scripts are with Sadin.
- Demo flags (`VITE_CALENDAR_DEMO_DATA`, `VITE_PATIENTS_DEMO_DATA`) stay off in production.
- This repo is public. No secrets, patient data or production details in commits.

## How the branches were combined
Base `feature/CMD-226-shell-boards`, then merged: `main`, CMD-224, CMD-101, CMD-227, CMD-178, OPS-80, CMD-200, CMD-166.
Conflict choices: the new calendar toolbar was kept, with the keyboard focus rings from `main` (CMD-156); panel sizes
came from CMD-226 and permission rules from CMD-224; database test blocks were all kept. The original branches are unchanged.

## Checked on this combined branch, 23 December
- `npm test`: 837 of 837 pass. `npm run build`: passes with the new layout off and on.
- `npm run test:rls` on a clean database with every migration in the repo (001 to 041): 4,484 pass, 0 fail, 12 warnings.
- Secret scan of every commit that was not on GitHub before: nothing found.

**Not checked:** the combined branch has not been opened in a browser, nothing was run against production data, and
migrations 033 to 041 were not compared with what production has.
