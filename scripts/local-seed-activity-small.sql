-- LOCAL DB ONLY (CMD-187): about 20 agent/rule rows for the Agents -> Activity screenshots (needs a look, failed, undone, replied, handed to a person, a failed message).
-- Marker: inputs.seed = 'cmd187s'. Replica role skips the append-only guard and the message triggers. Take /tmp/clinicmd-localdb.lock first; undo with scripts/local-seed-activity-small-undo.sql.
BEGIN;
SET LOCAL session_replication_role = replica;
DO $s$
DECLARE o uuid := '00000000-0000-0000-0000-000000000001'; b uuid := '00000000-0000-0000-0000-000000000101'; mgr uuid; cust uuid[]; i int; aid uuid; conv uuid; uid uuid; kind text;
  mstat text[] := ARRAY['delivered','delivered','delivered','read','delivered','sent','failed','failed','failed','delivered','sent','sent'];
BEGIN
  SELECT id INTO mgr FROM public.users WHERE role = 'manager' AND org_id = o LIMIT 1;
  SELECT array_agg(id) INTO cust FROM (SELECT id FROM public.customers WHERE org_id = o ORDER BY full_name LIMIT 12) c;
  FOR i IN 1..12 LOOP -- message rows: 1..12
    INSERT INTO public.conversations (org_id, branch_id, channel, address, state, customer_id) VALUES (o, b, 'sms', '+977980399' || lpad(i::text, 4, '0'), 'agent', cust[1 + (i % array_length(cust, 1))]) RETURNING id INTO conv;
    INSERT INTO public.action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at)
      VALUES (o, b, 'message.send', 'agent', (ARRAY['follow_up','front_desk','collections'])[1 + (i % 3)], jsonb_build_object('seed','cmd187s'), true, now() - (i * interval '41 minutes')) RETURNING id INTO aid;
    INSERT INTO public.messages (org_id, conversation_id, direction, kind, body, author_kind, status, action_id, sent_at, created_at, error)
      VALUES (o, conv, 'out', 'message', 'Hello, a reminder about your visit.', 'agent', mstat[i], aid, now() - (i * interval '41 minutes'), now() - (i * interval '41 minutes'), CASE WHEN mstat[i] = 'failed' THEN 'Number not reachable' END);
    IF i IN (1, 2, 5) THEN INSERT INTO public.messages (org_id, conversation_id, direction, kind, body, author_kind, status, created_at) VALUES (o, conv, 'in', 'message', 'Thanks, I will come.', 'patient', 'delivered', now() - (i * interval '41 minutes') + interval '9 minutes'); END IF;
    IF i = 11 THEN INSERT INTO public.messages (org_id, conversation_id, direction, kind, event_type, body, author_kind, status, created_at) VALUES (o, conv, 'out', 'event', 'handoff', 'Handed to a person', 'system', 'delivered', now() - (i * interval '41 minutes') + interval '4 minutes'); END IF;
    IF i = 12 THEN INSERT INTO public.messages (org_id, conversation_id, direction, kind, event_type, body, author_kind, author_user_id, status, created_at) VALUES (o, conv, 'out', 'event', 'took_over', 'Took over', 'person', mgr, 'delivered', now() - (i * interval '41 minutes') + interval '4 minutes'); END IF;
  END LOOP;
  FOR i IN 1..2 LOOP -- action failed
    INSERT INTO public.action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, error_code, result, created_at)
      VALUES (o, b, 'message.send', 'agent', 'follow_up', jsonb_build_object('seed','cmd187s'), false, 'NO_CONSENT', jsonb_build_object('error', jsonb_build_object('message', 'The patient has not agreed to service messages on this channel.')), now() - ((i + 13) * interval '37 minutes'));
  END LOOP;
  FOR i IN 1..3 LOOP -- plain successes, one by a rule
    INSERT INTO public.action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at)
      VALUES (o, b, 'booking.confirm', CASE WHEN i = 3 THEN 'rule' ELSE 'agent' END, CASE WHEN i = 3 THEN NULL ELSE 'front_desk' END, jsonb_build_object('seed','cmd187s'), true, now() - ((i + 20) * interval '33 minutes'));
  END LOOP;
  FOR i IN 1..2 LOOP -- undone: the undo is its own person row
    INSERT INTO public.action_log (org_id, branch_id, action, actor_kind, actor_user_id, inputs, ok, created_at) VALUES (o, b, 'undo', 'person', mgr, jsonb_build_object('seed','cmd187s'), true, now() - ((i + 24) * interval '29 minutes')) RETURNING id INTO uid;
    INSERT INTO public.action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, undone_by_action, undone_reason, created_at)
      VALUES (o, b, 'booking.confirm', 'agent', 'front_desk', jsonb_build_object('seed','cmd187s'), true, uid, 'Patient asked to keep the old time', now() - ((i + 25) * interval '29 minutes'));
  END LOOP;
END $s$;
COMMIT;
