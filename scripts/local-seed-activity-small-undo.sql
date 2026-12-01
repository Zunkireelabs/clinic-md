-- LOCAL DB ONLY (CMD-187): removes what scripts/local-seed-activity-small.sql added (marker inputs.seed = 'cmd187s'; its conversations have addresses +977980399xxxx). Needs the lock.
-- Replica role skips the FK cascades, so the messages go first, by conversation.
BEGIN;
SET LOCAL session_replication_role = replica;
DELETE FROM public.messages WHERE conversation_id IN (SELECT id FROM public.conversations WHERE address LIKE '+977980399%');
DELETE FROM public.conversations WHERE address LIKE '+977980399%';
DELETE FROM public.action_log WHERE inputs ->> 'seed' = 'cmd187s';
COMMIT;
