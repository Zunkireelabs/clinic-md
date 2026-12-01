-- migration-039-rls-initplan (CMD-200): speed. Wrap every per-row session lookup in an RLS policy as a scalar subselect, so Postgres runs it ONCE per query (an InitPlan)
-- instead of once per row. The helpers are SECURITY DEFINER SQL/plpgsql functions, STABLE, zero arguments: they cannot be inlined, so per row each call was a separate query.
-- Same rule as 033 did for action_log_read. NO CHANGE OF WHO SEES WHAT: the expression is the same, only evaluated once.
--   get_user_role()  get_user_org_id()  get_user_branch_ids()  get_user_branch_id()  get_user_dentist_id()  can_read_money()  auth.uid()
-- `= ANY (get_user_branch_ids())` becomes `= ANY ((SELECT get_user_branch_ids())::uuid[])` (the cast keeps it an array, not a subquery-ANY), as in 033.
-- Left alone on purpose (they take a row column, so they must run per row): branch_in_my_org, is_my_booking, is_my_booking_row, is_my_patient, consultation_*, hub_*, manual_block_scope_ok.
--
-- HOW: reads pg_policies, so it adapts to whatever policy text this database has (prod may differ from local) and needs no hand-copied text. It never double-wraps and never touches a
-- call that is already inside (SELECT ...). The OLD text of every policy it changes is kept in that policy's COMMENT ('cmd200:{"q":..,"w":..}') so the rollback restores it exactly.
-- ALTER POLICY keeps the roles and the command. No table, no data, nothing PostgREST can see.
-- NOT DONE HERE: the 8 policies on storage.objects (owned by supabase_storage_admin: ALTER POLICY is refused to the postgres role, 'must be owner of relation objects'). Follow-up ticket; no privilege escalation.
-- RUN: psql -v ON_ERROR_STOP=1 -f supabase/migration-039-rls-initplan.sql   (NOT inside a transaction: it commits per table).
-- ALTER POLICY takes ACCESS EXCLUSIVE on its table until commit, so: one table per transaction, lock_timeout 3s (a busy table fails fast, nothing half-done), run at a quiet hour.
-- Re-running is a no-op (a wrapped policy is skipped). If it stops on a lock timeout, just run it again.
-- Preflight (read-only, prints every before/after): migration-039-preflight.sql. Rollback: migration-039-rollback.sql.
-- Order: AFTER 033-036 (release 7). Any later migration that writes a policy must write it already wrapped (or be followed by a re-run of this file).

SET lock_timeout = '3s';

-- keep identical in migration-039-preflight.sql and tests/tenant-isolation.sql (3u)
CREATE FUNCTION pg_temp.wrap_policy_text(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT regexp_replace(
    regexp_replace(t, 'ANY \(((?:public\.)?get_user_branch_ids\(\))\)', 'ANY ((SELECT \1)::uuid[])', 'g'),
    '(?<!SELECT )\m((?:public\.)?(?:get_user_role|get_user_org_id|get_user_branch_ids|get_user_branch_id|get_user_dentist_id|can_read_money)\(\)|auth\.uid\(\))',
    '(SELECT \1)', 'g')
$f$;

DO $m$
DECLARE
  tbls text[]; tb text; s text; n text; p record; v_oid oid; nq text; nw text; changed int := 0; left_over int;
BEGIN
  SELECT array_agg(DISTINCT schemaname || '.' || tablename ORDER BY schemaname || '.' || tablename) INTO tbls
    FROM pg_policies
   WHERE schemaname = 'public'
     AND (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check);
  FOREACH tb IN ARRAY COALESCE(tbls, ARRAY[]::text[]) LOOP
    s := split_part(tb, '.', 1); n := split_part(tb, '.', 2);
    FOR p IN SELECT * FROM pg_policies WHERE schemaname = s AND tablename = n ORDER BY policyname LOOP
      nq := pg_temp.wrap_policy_text(p.qual); nw := pg_temp.wrap_policy_text(p.with_check);
      CONTINUE WHEN nq IS NOT DISTINCT FROM p.qual AND nw IS NOT DISTINCT FROM p.with_check;
      SELECT oid INTO v_oid FROM pg_policy WHERE polrelid = format('%I.%I', s, n)::regclass AND polname = p.policyname;
      IF obj_description(v_oid, 'pg_policy') IS NOT NULL THEN
        RAISE EXCEPTION 'policy % on % already has a comment; not overwriting it (rollback keeps the old text there)', p.policyname, tb;
      END IF;
      EXECUTE format('COMMENT ON POLICY %I ON %I.%I IS %L', p.policyname, s, n, 'cmd200:' || jsonb_build_object('q', p.qual, 'w', p.with_check)::text);
      EXECUTE format('ALTER POLICY %I ON %I.%I%s%s', p.policyname, s, n,
                     CASE WHEN nq IS NOT NULL THEN ' USING (' || nq || ')' ELSE '' END,
                     CASE WHEN nw IS NOT NULL THEN ' WITH CHECK (' || nw || ')' ELSE '' END);
      changed := changed + 1;
    END LOOP;
    COMMIT; -- one table per transaction: its lock is released here
  END LOOP;
  SELECT count(*) INTO left_over FROM pg_policies WHERE schemaname = 'public'
     AND (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check);
  IF left_over > 0 THEN RAISE EXCEPTION 'migration 039: % policies still call a session helper per row', left_over; END IF;
  RAISE NOTICE 'migration 039: % policies changed on % tables; none left unwrapped', changed, COALESCE(array_length(tbls, 1), 0);
END $m$;

INSERT INTO public.schema_migrations (version, name) VALUES ('039', 'rls-initplan') ON CONFLICT DO NOTHING;
