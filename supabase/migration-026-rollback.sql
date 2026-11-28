-- migration-026-rollback (CMD-147): undo migration-026. Files already protected simply become deletable again by the roles that could delete
-- before. Nothing is deleted or restored. Run as postgres, local first.
BEGIN;
DROP POLICY IF EXISTS consultation_files_signed_lock ON storage.objects;
DROP FUNCTION IF EXISTS public.consultation_file_locked(text, text);
DELETE FROM public.schema_migrations WHERE version = '026';
COMMIT;
