-- LOCAL DB ONLY (CMD-189). 1M agent/rule/system action_log rows inside the Activity window (yesterday 00:00 .. now, Kathmandu), spread over the org's branches.
-- Marker: inputs.seed = 'cmd189'. action_log is append-only, so the cleanup file disables the guard triggers for its one DELETE. Take /tmp/clinicmd-localdb.lock first.
-- Run:  psql "$LOCAL_URL" -v ON_ERROR_STOP=1 -f scripts/local-seed-action-log-1m.sql   (about a minute)
BEGIN;
INSERT INTO public.action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, result, ok, error_code, target_table, target_id, created_at)
SELECT b.org_id, b.id,
       (ARRAY['message.send','booking.confirm','booking.remind','conversation.reply'])[1 + (g % 4)],
       (ARRAY['agent','agent','agent','rule','system'])[1 + (g % 5)],
       CASE WHEN g % 5 < 3 THEN (ARRAY['follow_up','reminder'])[1 + (g % 2)] END,
       '{"seed":"cmd189"}', '{}', (g % 20) <> 0, CASE WHEN g % 20 = 0 THEN 'seed_error' END,
       NULL, NULL,
       now() - ((g % 100000) * interval '1 second' * 1.7)
  FROM generate_series(1, 1000000) g
  JOIN (SELECT row_number() OVER (ORDER BY id) - 1 AS n, id, org_id FROM public.branches WHERE org_id = (SELECT id FROM public.organizations WHERE slug = 'bright-smile-dental')) b
    ON b.n = g % (SELECT count(*) FROM public.branches WHERE org_id = (SELECT id FROM public.organizations WHERE slug = 'bright-smile-dental'));
ANALYZE public.action_log;
COMMIT;
