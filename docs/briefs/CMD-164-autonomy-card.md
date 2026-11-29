# Brief: Home autonomy card (manager suggestion) · CMD-164

**Builder:** B · **Lead / QC:** lead session · **Migration:** 031 · **Branch:** `feature/CMD-164-autonomy-card`, on top of `feature/CMD-181-home-details-sql` (chain 165 → 181 → 164).
**Board:** canvas "ClinicMD Mockups" → page 10 Home → manager row, Normal and Error columns. **Follows:** CMD-76 §3 and §6, CMD-150 §2.2.

## Scope (lead, 2026-11-29)
**Suggestion card for the manager only.** The owner "request" card (Allow level 3) is DEFERRED to the Front desk agent ticket: that agent does not exist and no board draws a way to create a request, so there are no request kinds, actions or cards now ("hide what has no feature").

## Design (prod has no pg_cron, CMD-133: no generator job)
- `home_needs_you` computes the suggestion **at read time** (a new manager-only arm, starting from the migration-030 body). For each **enabled clinic-wide playbook at level 1**, whose **agent is on clinic-wide** and whose **ceiling is >= 2**: take its decided drafts in the **last 28 days** across the manager's branches (`approved` against `edited` / `rejected`). Suggest when there are **>= 30 decided**, **>= 90% approved unchanged**, and **no "Not now" for that playbook in the last 14 days**. The constants live in SQL and can be tuned (commented).
- Payload: agent, playbook id / key / name, from 1, to 2, approved, total, window_days. One card per qualifying playbook; clinic-wide (no branch named, as the board's manager card).
- **Move to level 2** = the existing `act_playbook_set_level` (audited, ceiling-checked, undo 24 h). Only mapped in `actions.js` (`playbook.set_level`). Toast "Moved to level 2" with Undo.
- **Not now** = new `act_autonomy_dismiss(playbook)`: writes its audit row only (`action_log`), which the read checks for the 14-day cool-down. No table, no work-item rows, no kind change.
- `action_log` is NOT readable by every manager for a clinic-wide row (policy: staff/manager see only rows of their own branches), so the cool-down is read through a small SECURITY DEFINER helper `_home_autonomy_snoozed(playbook)` that returns a boolean for the caller's own org only. Same store, same pattern as `_home_budget`.
- Copy (board): chips "Follow-up agent" · "{Reminders} playbook · level 1" · "Last 4 weeks"; title "Reminders are ready to send without approval"; body "42 of the last 44 reminders were approved unchanged. At level 2 they send on the fixed template without asking. You can move back to level 1 at any time."; buttons Move to level 2 / Not now. No View scorecard / See the drafts (no screen).
- Owner and front desk and practitioner: no card. admin does not see suggestions on Home.

## Gates
`npm test`, `npm run build`, `npm run test:rls` 3x (shared lock), rollback round trip restoring the 030 body byte for byte, EXPLAIN ANALYZE of `home_needs_you` with a large `agent_work_items`, screenshots at 1440 (manager card, then after Move with the toast) on a throwaway org.
