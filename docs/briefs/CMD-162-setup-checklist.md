# Brief: Home Setup checklist for a new clinic · CMD-162

**Builder:** B · **Lead / QC:** lead session · **Migration:** 029 · **Branch:** `feature/CMD-162-setup-checklist`
**Board:** canvas "ClinicMD Mockups" → page 10 Home → owner row, Empty column (`HomeOwnerEmpty`). **Follows:** CMD-76 §4 (Empty, owner), CMD-150 §2.3.

## What it is
The owner's Setup card on Home. Each step reads real state; the card disappears when every step is done. No dismiss (the board draws none).

## Decisions (lead, 2026-11-29)
1. **5 steps, "x of 5".** Hidden because no feature exists yet: *Pick a specialty pack*, *Teach the clinic brain the basics*, *Import patients* (CMD-150: hide what has no feature, no stubs). A code comment names them so they return with packs, brain and import.
2. `admin` sees the card with buttons; `admin_viewer` sees it read-only (no buttons). Manager, front desk and practitioner never see it.
3. Show whenever any step is undone. Needs you comes first when it has items; with none, Setup takes its place. Hidden when all are done.
4. Owner Empty only: Today shows "No bookings yet" + New booking, Done by agents shows "Agents are not on yet" (board copy).
5. Clinic creation: no code path in the repo creates organizations or seeds hours or treatments (only the 018 trigger seeding agent rows), so steps 2 and 3 are honest: done only when real rows exist.
6. Leave out the "Copilot can guide you" callout (no copilot). One hours range per branch ("Lalitpur · 9:00 to 6:00"; no per-weekday hours exist).
7. Buttons only to routes that exist. Connect channels has no new-shell screen: no button. "Turn on" uses the existing 016 actions. No dismiss.

## How "done" is read (home_setup(), migration 029, no new table, SECURITY INVOKER, owner only, 42501 otherwise)
| Step | Done when |
|---|---|
| Branches and hours | every active branch has open_time and close_time |
| Services and prices | at least one active treatment |
| Team | at least one active dentist and at least two active logins; detail counts logins linked to a dentist |
| Connect channels | one `channel_accounts` row with status `connected` |
| Turn on confirmations and reminders | clinic-wide `follow_up` agent on AND `booking_confirmation` or `day_before_reminder` on |
"Turn on" runs `act_agent_set_enabled('follow_up')` then `act_playbook_set_enabled` for each off playbook (each audited and undoable; stops at the first refusal).

## Acceptance
`npm test`, `npm run build`, `npm run test:rls` (0 FAIL), migration 029 rollback round trip, EXPLAIN ANALYZE, screenshots at 1440 (fresh org, mid-setup) in `docs/qa/CMD-162/`.

## Step-0 evidence: what the board draws
Header "x of 8 done" with a 6 px progress bar and 8 rows (pack, hours, services, team done; channels, brain, import, reminders undone). The board draws hours, services and team only as done rows, so the undone wording for those three is ours (plain, flagged to the lead).
