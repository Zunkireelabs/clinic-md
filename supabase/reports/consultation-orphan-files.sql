-- CMD-155: consultation files in Storage that no consultation points at ("orphans"). READ-ONLY: only SELECTs, nothing is changed or deleted.
-- Run it in a read-only session (temp_ss/prod-scripts/cmd155/report-prod.sh does that); deleting anything is a separate, later job through the Storage API.
--
-- An orphan is an object in consultation-audio or consultation-images whose full name (<org_id>/<booking_id>/<file>) is in no consultation's
-- audio_paths, xray_image_paths or photo_image_paths. They come from an upload whose path never reached the row, or a recording delete (024)
-- whose second step (the Storage call) failed.
-- Only objects OLDER THAN 24 HOURS are listed: a file uploaded a moment ago is not in its row yet (the path is saved a little after the upload),
-- so a younger object that no row mentions is normal, not an orphan.
-- Output: 1) every orphan (bucket, name, size, created_at, org_id from the path), 2) a count and size per bucket and org, 3) the total.
-- Names carry organisation and booking ids only, no patient data.

-- the orphan query, kept in a psql variable and used as a CTE below (a TEMP VIEW would not work: the runner's session is read-only)
\set orphans 'SELECT o.bucket_id AS bucket, o.name, (o.metadata ->> ''size'')::bigint AS size_bytes, o.created_at, split_part(o.name, ''/'', 1) AS org_id FROM storage.objects o WHERE o.bucket_id IN (''consultation-audio'', ''consultation-images'') AND o.created_at < now() - interval ''24 hours'' AND NOT EXISTS (SELECT 1 FROM public.consultations c WHERE o.name = ANY (c.audio_paths || c.xray_image_paths || c.photo_image_paths))'

SELECT '== orphan files (older than 24h, in no consultation)' AS section;
WITH orphans AS (:orphans) SELECT bucket, name, size_bytes, created_at, org_id FROM orphans ORDER BY bucket, org_id, created_at, name;

SELECT '== per bucket and org' AS section;
WITH orphans AS (:orphans) SELECT bucket, org_id, count(*) AS files, coalesce(sum(size_bytes), 0) AS bytes FROM orphans GROUP BY bucket, org_id ORDER BY bucket, org_id;

SELECT '== total' AS section;
WITH orphans AS (:orphans) SELECT count(*) AS files, coalesce(sum(size_bytes), 0) AS bytes, pg_size_pretty(coalesce(sum(size_bytes), 0)) AS size FROM orphans;
