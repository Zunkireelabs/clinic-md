-- migration-025-rollback (CMD-150): undo migration-025. Revert the CLIENT first (src/services/homeApi.js and the Home screen call these functions).
-- Drops the Home read functions and the home_seen table: the "last time each person opened Home" data is LOST (it is UI state only; the next visit
-- starts from 6:00 pm yesterday). The two partial indexes (messages, action_log) are dropped too. No other table is touched. Run as postgres, local first.
BEGIN;
DROP FUNCTION IF EXISTS public.home_mark_seen();
DROP FUNCTION IF EXISTS public.home_agents_status(uuid);
DROP FUNCTION IF EXISTS public.home_done_by_agents(uuid, timestamptz);
DROP FUNCTION IF EXISTS public.home_today(uuid);
DROP FUNCTION IF EXISTS public.home_needs_you(uuid);
DROP FUNCTION IF EXISTS public.home_number(uuid);
DROP FUNCTION IF EXISTS public.home_counts(uuid);
DROP FUNCTION IF EXISTS public._home_my_rows(uuid[], date, int, boolean);
DROP FUNCTION IF EXISTS public._home_pause(uuid);
DROP FUNCTION IF EXISTS public._home_budget(uuid);
DROP FUNCTION IF EXISTS public._home_agent_share(uuid[], timestamptz, timestamptz);
DROP FUNCTION IF EXISTS public._home_share_by_branch(uuid[], timestamptz, timestamptz);
DROP FUNCTION IF EXISTS public._home_scope(uuid);
DROP FUNCTION IF EXISTS public._home_today();
DROP TABLE IF EXISTS public.home_seen;
DROP INDEX IF EXISTS public.idx_messages_org_created_msg;
DROP INDEX IF EXISTS public.idx_action_log_ai_switch;
DELETE FROM public.schema_migrations WHERE version = '025';
COMMIT;
