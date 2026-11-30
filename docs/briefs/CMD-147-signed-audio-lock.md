# Brief: lock signed-note audio in storage + orphaned files · CMD-147

**Builder:** A · **Lead / QC:** lead session · **SQL:** yes, **migration 026** (025 is CMD-150's; check `supabase/` on `origin/main`
and the open branches before you write the file, and stop if 026 is taken)
**Branch:** `fix/CMD-147-signed-audio-lock` from `origin/main` (worktree `~/Projects/clinic-md-CMD-147`)
**Commit this brief** as `docs/briefs/CMD-147-signed-audio-lock.md` in your first commit. Local DB only; never prod.

## 1. The two gaps (found in CMD-143 QC)

1. **Signed audio can be deleted.** Migration 024's `delete_consultation_recording` refuses a signed note (SIGNED_LOCKED), but the
   storage DELETE policies ("Branch staff delete consultation files", 006; "Practitioner delete own consultation files", 011) do not
   look at `signed_at`. So anyone who may delete before signing can still delete a signed note's audio straight through the Storage API.
2. **Orphaned files.** 024 updates the row first and the client deletes the file after. If that second call fails or the tab closes,
   the file stays in the bucket with no row pointing at it. Uploads that never reach `audio_paths` are the same.

## 2. Step 0: report before you write SQL (SendMessage the lead, then wait)

- Every code path that deletes a `consultation-audio` or `consultation-images` object today, with file:line. Include patient
  **erase** (019, around line 1016: it deletes storage objects through the API before it calls the erase function). Erase must keep
  working on signed notes: say how you'd let it through (e.g. a short-lived erase marker the policy checks), without service_role in
  the client.
- Whether `consultation-images` has the same signed-note gap. Do not fix images until the lead says so.
- For gap 2: how to find orphans (objects whose path is in no consultation's `audio_paths`/image list), and a proposal that needs
  no pg_cron (prod has none, CMD-133). Examples: an admin-only read function that lists them, plus a retry of the client delete.
  Pick the smallest option. The lead decides.

## 3. The build (after the lead answers step 0)

- One **RESTRICTIVE** `FOR DELETE` policy on `storage.objects`: a `consultation-audio` object whose consultation is signed cannot be
  deleted, whoever asks (the erase exception as agreed). Don't touch the existing permissive policies. Never write SQL that deletes
  `storage.objects` rows.
- Gap 2 as agreed in step 0.
- `migration-026-…sql` + `-rollback.sql` (+ `-preflight.sql` if it reads prod data). The header says "NOT applied to production".
  The file carries its own COMMIT, so don't wrap it in BEGIN/ROLLBACK.

## 4. Acceptance checks (the lead re-runs every one)

1. `npm test`, `npm run build` and `npm run test:rls` pass on local. The new cases are in `supabase/tests/`: for staff, manager,
   admin and practitioner, deleting a signed note's audio fails, deleting an unsigned note's audio still works, and patient
   erase on a signed note still removes its files. Another tenant stays blocked.
2. Apply → rollback → re-apply on a freshly bootstrapped local DB, with no errors. 024's delete flow still passes its tests.
3. The consultation page in a browser (local, flag-free): delete a recording on an unsigned note works, and the button is absent or
   refused on a signed note, with the same message as today.

## 5. Hand-back (SendMessage the lead; do not push)

Commits, the outputs of check 1 and 2, the step-0 decisions as built, and a **Not verified** list.

## 6. Not in this ticket

Images (unless the lead adds them at step 0) · any prod apply (the lead writes release scripts) · a scheduled sweep.
