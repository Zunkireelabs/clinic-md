-- migration-029-rollback (CMD-162): drops home_setup(). Nothing else changed in 029 and no data is lost.
BEGIN;
DROP FUNCTION IF EXISTS public.home_setup();
DELETE FROM public.schema_migrations WHERE version = '029';
COMMIT;
