-- migration-026 (CMD-147): the files of a SIGNED consultation cannot be deleted through the Storage API.
--
-- NOT applied to production. Requires 006 (consultation_object_booking, the buckets) and 020 (signed_at). Rollback: migration-026-rollback.sql.
-- Apply to prod BEFORE any code that relies on it reaches main (there is none: this only closes a gap). Local DB first.
--
-- The gap: 024 refuses to delete a recording from a signed note, but the storage DELETE policies (006 "Branch staff delete consultation files",
-- 011 "Practitioner delete own consultation files") never look at signed_at, so anyone who may delete before signing could still delete a
-- signed note's audio or image straight through the Storage API.
--
-- The fix: ONE RESTRICTIVE FOR DELETE policy on storage.objects. It narrows the two permissive policies and does not touch them. An object in
-- consultation-audio or consultation-images is locked when its name is in the audio_paths, xray_image_paths or photo_image_paths of a SIGNED
-- consultation of the booking in its path (<org>/<booking>/<file>). Nothing else is locked: a draft's own file on a booking that also has a
-- signed note, and a file that is in no row at all, stay deletable. Unsigning (020, within 15 minutes) clears signed_at, so it lifts the lock.
--
-- service_role (patient erase 019 / patient-erase edge function, recording retention 020 / consultation-retention) bypasses RLS, so the lock
-- does not reach them: erase and retention keep working on signed notes. No marker and no service_role in the client.
-- The check is a SECURITY DEFINER helper, so it sees every consultation of the booking whatever the caller's own row visibility is.
-- This file never deletes storage.objects rows. Gap 2 of the brief (orphaned files) is NOT part of this migration.

BEGIN;

CREATE OR REPLACE FUNCTION public.consultation_file_locked(p_bucket text, p_name text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
    AS $$
  SELECT p_bucket IN ('consultation-audio', 'consultation-images')
     AND (storage.foldername(p_name))[1] = public.get_user_org_id()::text   -- boolean only, and only about the caller's own organisation
     AND EXISTS (SELECT 1 FROM public.consultations c
                 WHERE c.booking_id = public.consultation_object_booking(p_name)
                   AND c.signed_at IS NOT NULL
                   AND p_name = ANY (c.audio_paths || c.xray_image_paths || c.photo_image_paths));
$$;
REVOKE ALL ON FUNCTION public.consultation_file_locked(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.consultation_file_locked(text, text) TO authenticated;

DROP POLICY IF EXISTS consultation_files_signed_lock ON storage.objects;
CREATE POLICY consultation_files_signed_lock ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
  USING (NOT public.consultation_file_locked(bucket_id, name));

INSERT INTO public.schema_migrations (version, name) VALUES ('026', 'signed-audio-lock') ON CONFLICT DO NOTHING;

COMMIT;
