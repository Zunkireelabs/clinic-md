-- migration-032-rollback (CMD-172): drop agent_activity. Revert the client first (the Activity page and Home's "See all agent activity" link call it). No data is touched. Run as postgres, local first.
BEGIN;
DROP FUNCTION IF EXISTS public.agent_activity(uuid, text, text, text, timestamptz, uuid, int);
DROP INDEX IF EXISTS public.idx_messages_action_id;
DELETE FROM public.schema_migrations WHERE version = '032';
COMMIT;
