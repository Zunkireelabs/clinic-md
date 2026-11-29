-- migration-034-rollback (CMD-185): undo migration-034. Revert the CLIENT first (the Team Schedule screens call these).
-- Drops functions only: schedules, one-day changes and action_log rows already written stay as they are. Run as postgres, local first.
BEGIN;
DROP FUNCTION IF EXISTS public.act_team_copy_week(uuid, date, jsonb);
DROP FUNCTION IF EXISTS public.act_team_clear_day(uuid, uuid, uuid, date, jsonb);
DROP FUNCTION IF EXISTS public.act_team_set_day(uuid, uuid, uuid, date, text, time, time, text, jsonb);
DROP FUNCTION IF EXISTS public.act_team_set_pattern(uuid, uuid, uuid, jsonb, date, int, jsonb);
DROP FUNCTION IF EXISTS public.team_week(uuid, date);
DROP FUNCTION IF EXISTS public._team_sched_check(jsonb, uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public._team_shifts(uuid, uuid[], date, int);
DELETE FROM public.schema_migrations WHERE version = '034';
COMMIT;
