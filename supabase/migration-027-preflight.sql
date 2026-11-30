-- migration-027-preflight (CMD-175): READ ONLY. Patients erased before 027 whose consultations still list X-ray / photo files.
-- Those files are still in Storage and still shown in the chart. 027 does not touch them: clean them with scripts/cleanup-erased-images.mjs.
-- Counts only, no names, no paths. Run as postgres.
SELECT 'erased patients with image paths' AS check,
       count(DISTINCT c.customer_id) AS patients,
       count(*) AS consultations,
       coalesce(sum(cardinality(c.xray_image_paths) + cardinality(c.photo_image_paths)), 0) AS image_paths
  FROM public.consultations c
  JOIN public.customers cu ON cu.id = c.customer_id
 WHERE cu.erased_at IS NOT NULL
   AND (cardinality(c.xray_image_paths) > 0 OR cardinality(c.photo_image_paths) > 0);

-- (a) erase attempts that failed for a reason other than a normal refusal. Before 027 an erase of a patient with a SIGNED note deleted the files,
-- then failed in SQL (SIGNED_LOCKED, SQLSTATE 42501) and rolled back: the patient is NOT erased and their rows point at files that are gone.
-- Re-running the fixed erase (after 027 and the new edge function) is the cleanup; it succeeds when files are already missing.
SELECT l.error_code, count(*) AS attempts, count(DISTINCT l.target_id) AS patients, array_agg(DISTINCT l.target_id) AS customer_ids
  FROM public.action_log l
 WHERE l.action = 'patient.erase' AND NOT l.ok
   AND l.error_code NOT IN ('FORBIDDEN', 'PATIENT_NOT_FOUND', 'ALREADY_ERASED', 'REQUEST_FILE_MISSING', 'NAME_MISMATCH', 'AUDIO_FILES_REMAIN', 'IMAGE_FILES_REMAIN')
   AND NOT EXISTS (SELECT 1 FROM public.customers cu WHERE cu.id = l.target_id AND cu.erased_at IS NOT NULL)   -- not erased since
 GROUP BY l.error_code;

-- (b) dangling paths: a consultation lists a file (audio, X-ray, photo) that is not in storage.objects.
SELECT 'dangling paths' AS check,
       count(*) FILTER (WHERE k = 'audio') AS audio,
       count(*) FILTER (WHERE k = 'xray') AS xray,
       count(*) FILTER (WHERE k = 'photo') AS photo
  FROM (SELECT 'audio' AS k, p FROM public.consultations c, unnest(c.audio_paths) p
        UNION ALL SELECT 'xray', p FROM public.consultations c, unnest(c.xray_image_paths) p
        UNION ALL SELECT 'photo', p FROM public.consultations c, unnest(c.photo_image_paths) p) x
 WHERE NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = CASE WHEN x.k = 'audio' THEN 'consultation-audio' ELSE 'consultation-images' END AND o.name = x.p);
