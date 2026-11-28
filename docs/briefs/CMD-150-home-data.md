# Brief: Home data (read functions + last view) · CMD-150

**Builder:** C (clinic-md-bb) · **Lead / QC:** lead session · **Epic:** CMD-80 Phase 3, part A · **Blocks:** CMD-76 Home screen
**Migration:** 025 (claimed in Plane) · **Branch:** `feature/CMD-150-home-data` from `origin/main` (worktree `~/Projects/clinic-md-CMD-150`)
**Commit this brief** as `docs/briefs/CMD-150-home-data.md` in your first commit. Your step-0 inventory is the evidence base;
section numbers like "inv §2" point to it. Paste it into `docs/briefs/CMD-150-inventory.md` in the same commit.

## 1. What this ticket is

The SQL reads (plus one small write) that the Home screen will call, with tests, and a thin client service. **No screen.**
Groundwork first: the Home screen (CMD-76) is built only after this is accepted.

## 2. Decisions (Sadin 2026-11-27, and the lead's)

**Sadin:**
1. **"Handled by agents"** = of the patient conversations active in the window, the share that **never needed a person**.
   Window: the last 7 days (rolling, Asia/Kathmandu); the badge compares with the 7 days before. Definitions in §4.2.
2. **Hide what has no feature yet.** Home v1 has no Collections batch, Scribe style suggestion, autonomy suggestion or
   request, morning briefing, pre-visit summaries, walk-ins, staff due time or "running late", "AI service not responding"
   state, or "cash/QR reconciled". Return nothing for them; no stubs, no nulls pretending to be data.
3. **No Setup checklist in v1.** It comes with specialty packs (Phase 3 part B).

**Lead (settled; do not reopen without asking):**
| Question (inv §4) | Decision |
|---|---|
| Patients today | distinct `customer_id` among today's bookings, status not Cancelled |
| Confirmed | status in (Confirmed, In-Progress, Completed) |
| Not confirmed | an **open `booking_flags` row, kind `not_confirmed`** (the agent's flag after two reminders), grouped by booking date |
| Notes to sign | own consultations with `ai_drafted_at` not null and `signed_at` null, any date, oldest first |
| Notes signed the same day | own consultations whose visit date is in the last 7 full days (yesterday back): share signed on the visit's Kathmandu date. Previous 7 days for the badge. No visits → null |
| Practitioner clinical hand-offs | `practitioner_id = get_user_dentist_id()` on top of RLS |
| Double booking | same `chair_id`, overlapping times, neither Cancelled nor No Show, today through today + 7 |
| Chairs in use % | booked minutes of today's non-cancelled bookings ÷ (active chairs × the branch's open minutes today). Unknown hours → null |
| Collected / expected | sum of today's `payments` (Kathmandu date) ÷ sum of `final_amount` of today's non-cancelled bookings. Money rule `can_read_money` (no practitioner) |
| Budget numbers | owner only (admin, admin_viewer). A manager gets the paused reason, never the amounts (as the boards) |
| Agents paused | `AI_OFF` (clinic AI switch off) or `BUDGET_USED_UP`, with the time it began where it can be derived; else null. Per-agent `AGENT_OFF` is not a Home pause |
| Done by agents window | later of the user's last Home view and 6:00 pm yesterday (Kathmandu) |
| Done by agents rows | `action_log` rows with `actor_kind` in (agent, rule) and `ok`, raw, newest first, max 50, with an `undo_available` flag (inv §2 rule). **No sentences and no grouping in SQL**: the screen writes them (CMD-76) |
| Last Home view | new table + a plain write function, **not** an action and not in `action_log` (it is UI state, logged on every visit it would flood the log) |
| Owner "My patients" | only if an admin can carry a `dentist_id` today (check 011 `set_user_access`). If not, leave it out and say so |
| Greeting / "Dr." | client side, not here |
| All branches | `p_branch uuid DEFAULT NULL`: NULL = every branch the caller may see; a branch outside the caller's scope raises `42501` |

## 3. Functions (names are final unless a clash; tell the lead)

Each section of Home gets **its own** function, so one failing section does not take the others down (CMD-76 §4).
All `STABLE`, `SET search_path = public`, times in Asia/Kathmandu (use the 016 convention).

| Function | Returns | For |
|---|---|---|
| `home_counts(p_branch)` | jsonb: `patients_today`, `bookings_today`, `branches` (owner), practitioner: `my_patients_today`, `my_seen_today` (Completed), `notes_to_sign` | the count line |
| `home_number(p_branch)` | jsonb: `kind` (`agent_share` or `same_day_notes`), `value`, `previous` (both 0–100 or null) and, for the owner with `p_branch` NULL, `by_branch` [{branch_id, value}] | the header number + badge |
| `home_needs_you(p_branch)` | rows: `kind`, `urgent`, `created_at`, `ref` jsonb (ids), `payload` jsonb (what the card needs: patient name and phone, channel, agent, title, summary, proposal and sources, booking names…). Kinds v1: `handoff`, `approval`, `exception` (from `work_queue`), `not_confirmed` (one row per date, the bookings in `payload`), `note_to_sign`, `double_booking`, `budget` (owner: warn or used up), `waiting_for_person` (only while paused: count of `needs_person` conversations). Sorted urgent first, then newest. Role filter per CMD-76 §3 | Needs you; the badge = row count |
| `home_today(p_branch)` | jsonb shaped by role: `rows` (front desk: branch schedule; practitioner: own column, with alert chips from `patient_alerts` and a `new_patient` flag) · `tiles` + `staff` (manager: the four tiles, and staff rows: name, role, today's bookings, chair, check-in state; **no due time, no lateness**) · `branches` (owner: per branch bookings, confirmed, collected, agent share) + `my_patients` (if §2 allows) · and the evening numbers the Empty boards show (seen, no-shows, tomorrow total and confirmed) | Today |
| `home_done_by_agents(p_branch)` | rows from `action_log` per §2, plus `since` (the window start) | Done by agents |
| `home_agents_status(p_branch)` | jsonb: `paused` (null, `AI_OFF`, `BUDGET_USED_UP`), `since`, and for the owner only the budget numbers (spent, amount, pct, month) | the paused banner |
| `home_mark_seen()` | the previous `seen_at` | write: called when Home is opened |

Table `public.home_seen (user_id uuid PK, org_id uuid NOT NULL, seen_at timestamptz NOT NULL)`, RLS: a user reads and
writes only their own row. `home_mark_seen` upserts for `auth.uid()`.

**Security.** Default `SECURITY INVOKER`: RLS is the net **and** every query scopes org and branch itself (CLAUDE.md).
Use `SECURITY DEFINER` only where the data is not readable by RLS (`ai_budget_status`, `_ai_block_reason`, `home_mark_seen`),
and then check the role yourself first, as 014 does. Grants: `REVOKE ALL … FROM PUBLIC, anon; GRANT EXECUTE … TO authenticated`.
Nothing goes on the anon allow-list. Run the 009 sweep and the FUNC section of `tenant-isolation.sql`; both must stay clean.

**Speed.** Run `EXPLAIN ANALYZE` on each function against the local seed and paste the timings. Add an index only if a
function does a sequential scan on bookings or action_log. Name it in the hand-back.

## 4. Definitions to implement exactly

1. "Active in the window": a conversation with a message in the window.
2. "Needed a person": the conversation reached `needs_person` (any `conversation.handoff` in `action_log` for it), or a
   person took it over or was assigned it (`conversation.take_over`, `conversation.assign`), at any time up to the window's
   end. Share = (active − needed) ÷ active × 100, rounded to a whole number. No active conversations → null (the screen hides
   the number; never show 0% for "no data"). If the real column/action names differ from these, use the real ones and list them.
3. The same rule per branch for the owner's rows.

## 5. Files

- `supabase/migration-025-home-data.sql`: BEGIN … COMMIT, ends with the `schema_migrations` row `('025','home-data')`.
- `supabase/migration-025-rollback.sql`: drops the functions and the table (says that `home_seen` data is lost), removes the row.
- `supabase/schema.sql`: the consolidated file updated the way 023/024 did it (check how they did; ask if unsure).
- `supabase/tests/tenant-isolation.sql`: a new section (§6).
- `src/services/homeApi.js`: one function per SQL function, returning `{ data, error }` and never throwing. Branch argument from
  `BranchContext` (`OVERALL_BRANCH_ID` → NULL). Plus `homeApi.test.js` (mocked supabase): argument mapping and the error shape.
- Not `actions.js`: approve, reject, take over, assign and undo are wired by CMD-76.

## 6. Acceptance checks (the lead re-runs every one)

1. `npm test`, `npm run build` pass. `npm run test:rls` on LOCAL (shared lock, plain mkdir): 0 FAIL.
2. Migration applies clean to a freshly bootstrapped local DB (001–024 as `local-db-bootstrap.sh` does), rollback then reapply works.
3. Isolation matrix in `tenant-isolation.sql`, each function called as: admin of the other org (sees 0), staff and manager of
   branch A (nothing of branch B), practitioner 1 vs practitioner 2 in the same branch (nothing of each other's notes, patients or
   clinical hand-offs), front desk (no `note_to_sign`, no money), practitioner (no money: collected, expected, budget), manager (no
   budget amounts), anon (denied), a branch outside scope (`42501`).
4. Value tests on seeded rows, with the expected numbers written in the test: agent share (incl. the null case and a take-over
   counted as "needed"), same-day notes %, chairs in use %, a double booking found and a back-to-back pair **not** found, not
   confirmed grouped by date, the done-by-agents window (last view vs 6 pm yesterday), and `undo_available` false once expired.
5. Hidden items (§2.2, §2.3) return nothing; grep shows no stub data.
6. `EXPLAIN ANALYZE` timings for every function in the hand-back.

## 7. Hand-back (SendMessage clinic-md-18; do not push)

Commits, the test/build/test:rls output, the timings, the real names you mapped §4 onto, any §2 item you could not do as written,
and a **Not verified** list. Apply nothing to prod. The lead writes the prod scripts (release 4).

## 8. Not in this ticket

The Home screen, its sentences and grouping (CMD-76) · Setup checklist · every hidden item in §2.2 · Ask or tell · phone ·
wiring the approve/reject/take-over/assign actions into `actions.js`.
