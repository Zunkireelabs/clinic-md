# CMD-200: wrap RLS session helpers in (SELECT ...) — PARKED 2026-12-01 (not for the 3 Dec release)

State: built and rehearsed locally on the shared DB, never applied anywhere else. Back to Todo.

- Migration 039 (provisional number): `supabase/migration-039-rls-initplan.sql`, `-preflight.sql` (read-only, prints before/after of every policy), `-rollback.sql`.
  Dynamic: reads pg_policies, wraps get_user_role / get_user_org_id / get_user_branch_ids / get_user_branch_id / get_user_dentist_id / can_read_money / auth.uid() as (SELECT ...),
  `= ANY (get_user_branch_ids())` -> `= ANY ((SELECT ...)::uuid[])`. Never double-wraps, skips calls already in (SELECT ...). Commits per table, lock_timeout 3s, re-run is a no-op.
  Old text of each changed policy is stored in that policy's COMMENT ('cmd200:{...}'); rollback restores it exactly.
- Scope done: 195 public policies on 73-ish tables. NOT done: the 8 policies on storage.objects: ALTER POLICY is refused to the postgres role ("must be owner of relation objects"). Follow-up ticket.
  Row-argument helpers (branch_in_my_org, is_my_booking, is_my_patient, consultation_*, hub_*) are left alone on purpose.
- Proof run locally: test:rls x3 = 3918 PASS / 12 WARN / 0 FAIL with 039 applied; new block 3u (same access) 4737 cells (visible / update / delete / insert own / insert other, every caller x seeded table),
  0 differ, in both directions; OWN lines identical before/after; apply -> rollback gives identical md5 of all policy text (230 policies); re-apply and re-rollback are no-ops.
- NOT DONE: EXPLAIN ANALYZE before/after at 1M rows in a scratch DB (bookings, customers, payments); a prod preflight; a negative test showing 3u fails when meaning changes.
- Order: runs AFTER 033-036. 037/038 and anything later must write policies already wrapped (or be followed by a re-run of 039).
