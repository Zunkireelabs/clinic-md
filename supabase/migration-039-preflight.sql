-- migration-039-preflight.sql: READ-ONLY. Run before migration-039 (in prod: by the owner). Prints the counts migration 039 expects, then every policy it will change with its text
-- before and after. Nothing is written (the helper function is temporary). Review the 'after' text: the only difference must be (SELECT ...) around the session helpers.
CREATE FUNCTION pg_temp.wrap_policy_text(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT regexp_replace(
    regexp_replace(t, 'ANY \(((?:public\.)?get_user_branch_ids\(\))\)', 'ANY ((SELECT \1)::uuid[])', 'g'),
    '(?<!SELECT )\m((?:public\.)?(?:get_user_role|get_user_org_id|get_user_branch_ids|get_user_branch_id|get_user_dentist_id|can_read_money)\(\)|auth\.uid\(\))',
    '(SELECT \1)', 'g')
$f$;
\echo == EXPECTED COUNTS (this database): policies to change / tables / policies already fully wrapped / policies already carrying a comment
SELECT count(*) FILTER (WHERE c) AS to_change, count(DISTINCT tablename) FILTER (WHERE c) AS tables,
       count(*) FILTER (WHERE NOT c AND (coalesce(qual,'') || coalesce(with_check,'')) ~ 'get_user_|auth\.uid') AS already_wrapped,
       (SELECT count(*) FROM pg_description d JOIN pg_policy p ON p.oid = d.objoid WHERE d.classoid = 'pg_policy'::regclass) AS commented
  FROM (SELECT *, (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check) AS c
          FROM pg_policies WHERE schemaname = 'public') x;
\echo == IDEMPOTENCE: wrapping the wrapped text must change nothing (expect 0)
SELECT count(*) FROM pg_policies WHERE schemaname = 'public'
   AND (pg_temp.wrap_policy_text(pg_temp.wrap_policy_text(qual)) IS DISTINCT FROM pg_temp.wrap_policy_text(qual)
     OR pg_temp.wrap_policy_text(pg_temp.wrap_policy_text(with_check)) IS DISTINCT FROM pg_temp.wrap_policy_text(with_check));
\echo == EVERY CHANGE (table | policy | cmd | USING before -> after | WITH CHECK before -> after)
SELECT schemaname || '.' || tablename || ' | ' || policyname || ' | ' || cmd || E'\n  USING before: ' || coalesce(qual, '-') || E'\n  USING after:  ' || coalesce(pg_temp.wrap_policy_text(qual), '-')
       || E'\n  CHECK before: ' || coalesce(with_check, '-') || E'\n  CHECK after:  ' || coalesce(pg_temp.wrap_policy_text(with_check), '-') AS change
  FROM pg_policies WHERE schemaname = 'public'
   AND (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check)
 ORDER BY schemaname, tablename, policyname;
