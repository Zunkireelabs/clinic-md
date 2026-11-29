-- LOCAL DB ONLY (CMD-189): removes the rows scripts/local-seed-action-log-1m.sql added. Needs the lock; uses the superuser, with session_replication_role = replica
-- (skips the append-only guard and the self-FK check: action_log.undone_by_action has no index, so a normal 1M-row DELETE would scan the table once per row).
BEGIN;
SET LOCAL session_replication_role = replica;
DELETE FROM public.action_log WHERE inputs ->> 'seed' = 'cmd189';
COMMIT;
VACUUM ANALYZE public.action_log;
