-- Rollback of 039: put back, byte for byte, the policy text 039 replaced (kept in each changed policy's COMMENT as 'cmd200:{"q":..,"w":..}'), then clear the comment.
-- NOT inside a transaction (commits per table, lock_timeout 3s). Re-running is a no-op. Only policies 039 changed carry the comment.
SET lock_timeout = '3s';
DO $r$
DECLARE tbls text[]; tb text; p record; j jsonb; restored int := 0;
BEGIN
  SELECT array_agg(DISTINCT c.oid::regclass::text ORDER BY c.oid::regclass::text) INTO tbls
    FROM pg_policy pol JOIN pg_class c ON c.oid = pol.polrelid
   WHERE obj_description(pol.oid, 'pg_policy') LIKE 'cmd200:%';
  FOREACH tb IN ARRAY COALESCE(tbls, ARRAY[]::text[]) LOOP
    FOR p IN SELECT pol.polname, pol.oid, obj_description(pol.oid, 'pg_policy') AS cm FROM pg_policy pol
              WHERE pol.polrelid = tb::regclass AND obj_description(pol.oid, 'pg_policy') LIKE 'cmd200:%' ORDER BY pol.polname LOOP
      j := substr(p.cm, 8)::jsonb;
      EXECUTE format('ALTER POLICY %I ON %s%s%s', p.polname, tb,
                     CASE WHEN j ->> 'q' IS NOT NULL THEN ' USING (' || (j ->> 'q') || ')' ELSE '' END,
                     CASE WHEN j ->> 'w' IS NOT NULL THEN ' WITH CHECK (' || (j ->> 'w') || ')' ELSE '' END);
      EXECUTE format('COMMENT ON POLICY %I ON %s IS NULL', p.polname, tb);
      restored := restored + 1;
    END LOOP;
    COMMIT;
  END LOOP;
  RAISE NOTICE 'rollback 039: % policies restored', restored;
END $r$;
DELETE FROM public.schema_migrations WHERE version = '039';
