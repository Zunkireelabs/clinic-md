-- migration-036-activity-needs-look (CMD-187): Agents -> Activity v2. Needs 033 (agent_activity with the NOT MATERIALIZED base, the action_log policy fix) and 013 (messages events).
-- agent_activity gets two more parameters, p_from / p_to (timestamptz, default NULL = "yesterday 00:00 until now" as before; wider than 62 days back or p_to before p_from raises 22023),
-- and a new p_filter value 'needs_look'. DROP + CREATE: the 7-argument overload goes away, so the Activity page changes in the same commit (named-parameter calls only).
-- FAILED (one definition for the chip count, the 'failed' rows, the summary and the badge): the action failed OR its outgoing message failed, and the row is not undone. went_through = every other row.
-- "Needs a look" (lead-approved rule): not undone AND (the action failed OR its message failed OR its conversation was handed to a person after the row and not handed back since).
--   It is a superset of Failed, so the chip counts overlap. counts gains 'needs_look'. Unconfirmed-booking arm is NOT in (product decision, needs bookings + a time rule).
-- Each row gains: message_id, conversation_id, customer_id (an id, never the phone: the page reads the phone from customers on a Call click, under the patient record's own rules),
--   replied_at (first inbound message in that conversation after the row's message was sent), handed_to_person, took_over_by_name (NULL where RLS on users hides the name), needs_look.
-- Not here: "Signed" (no clean action_log link: the Scribe draft writes no row, and consultation.sign is a person row), "Paused" (the page uses Home's _home_pause), Export.
-- Read-only on data. SECURITY INVOKER, same role gate and grants as 032. Not in prod yet.
-- Rollback: migration-036-rollback.sql (back to 033's function).

BEGIN;

DROP FUNCTION public.agent_activity(uuid, text, text, text, timestamptz, uuid, int);

CREATE FUNCTION public.agent_activity(
  p_branch uuid DEFAULT NULL, p_filter text DEFAULT 'all', p_agent text DEFAULT NULL, p_search text DEFAULT NULL,
  p_before_at timestamptz DEFAULT NULL, p_before_id uuid DEFAULT NULL, p_limit int DEFAULT 50,
  p_from timestamptz DEFAULT NULL, p_to timestamptz DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id();
  v_def timestamptz := (((public._home_today() - 1)::timestamp) AT TIME ZONE 'Asia/Kathmandu');
  v_from timestamptz := COALESCE(p_from, (((public._home_today() - 1)::timestamp) AT TIME ZONE 'Asia/Kathmandu'));
  v_to timestamptz := COALESCE(p_to, 'infinity'::timestamptz);
  v_t0 timestamptz := ((public._home_today()::timestamp) AT TIME ZONE 'Asia/Kathmandu');
  v_lim int := least(greatest(COALESCE(p_limit, 50), 1), 100);
  v_q text := NULLIF(btrim(COALESCE(p_search, '')), '');
  v_res jsonb;
BEGIN
  IF v_role NOT IN ('staff', 'manager', 'admin', 'admin_viewer') THEN RAISE EXCEPTION 'agent_activity: not available for your role' USING ERRCODE = '42501'; END IF;
  IF COALESCE(p_filter, 'all') NOT IN ('all', 'needs_look', 'failed', 'undone') THEN RAISE EXCEPTION 'agent_activity: unknown filter' USING ERRCODE = '22023'; END IF;
  IF v_from < v_def - interval '62 days' OR v_to < v_from THEN RAISE EXCEPTION 'agent_activity: bad date range' USING ERRCODE = '22023'; END IF;

  WITH fm AS ( -- action ids whose outgoing message failed
    SELECT m.action_id AS id FROM public.messages m
     WHERE m.org_id = v_org AND m.status = 'failed' AND m.action_id IS NOT NULL AND m.created_at >= v_from
  ), ho AS ( -- action ids whose conversation was handed to a person after the row, and not handed back since
    SELECT om.action_id AS id FROM public.messages e
      JOIN public.messages om ON om.conversation_id = e.conversation_id AND om.action_id IS NOT NULL AND om.created_at >= v_from AND om.created_at < e.created_at
     WHERE e.org_id = v_org AND e.kind = 'event' AND e.event_type IN ('handoff', 'took_over') AND e.created_at >= v_from
       AND NOT EXISTS (SELECT 1 FROM public.messages hb WHERE hb.conversation_id = e.conversation_id AND hb.kind = 'event' AND hb.event_type = 'handed_back' AND hb.created_at > e.created_at)
  ), base AS NOT MATERIALIZED (
    SELECT l.id, l.created_at, l.ok, l.undone_by_action, ((NOT l.ok OR l.id IN (SELECT id FROM fm)) AND l.undone_by_action IS NULL) AS failed,
           ((NOT l.ok OR l.id IN (SELECT id FROM fm) OR l.id IN (SELECT id FROM ho)) AND l.undone_by_action IS NULL) AS needs_look
      FROM public.action_log l
     WHERE l.org_id = v_org AND l.actor_kind IN ('agent', 'rule', 'system') AND l.created_at >= v_from AND l.created_at < v_to
       AND (l.branch_id = ANY (v_scope) OR (p_branch IS NULL AND l.branch_id IS NULL AND v_role IN ('admin', 'admin_viewer')))
       AND (p_agent IS NULL OR l.actor_agent = p_agent)
       AND (v_q IS NULL OR l.action ILIKE '%' || replace(replace(v_q, '%', '\%'), '_', '\_') || '%'
            OR COALESCE(CASE l.target_table
                 WHEN 'bookings' THEN (SELECT b.customer_name FROM public.bookings b WHERE b.id = l.target_id)
                 WHEN 'conversations' THEN (SELECT cu.full_name FROM public.conversations c JOIN public.customers cu ON cu.id = c.customer_id WHERE c.id = l.target_id)
                 WHEN 'customers' THEN (SELECT cu.full_name FROM public.customers cu WHERE cu.id = l.target_id) END, '')
               ILIKE '%' || replace(replace(v_q, '%', '\%'), '_', '\_') || '%')
  ), cnt AS (
    SELECT jsonb_build_object('actions', count(*), 'went_through', count(*) FILTER (WHERE NOT failed), 'failed', count(*) FILTER (WHERE failed), 'undone', count(*) FILTER (WHERE undone_by_action IS NOT NULL),
                              'needs_look', count(*) FILTER (WHERE needs_look)) AS c,
           jsonb_build_object('actions', count(*) FILTER (WHERE created_at >= v_t0), 'went_through', count(*) FILTER (WHERE NOT failed AND created_at >= v_t0), 'failed', count(*) FILTER (WHERE failed AND created_at >= v_t0)) AS t
      FROM base
  ), pg AS ( -- one page, plus one row to know whether there is a next page
    SELECT b.id, b.created_at, b.needs_look FROM base b
     WHERE (COALESCE(p_filter, 'all') = 'all' OR (p_filter = 'needs_look' AND b.needs_look) OR (p_filter = 'failed' AND b.failed) OR (p_filter = 'undone' AND b.undone_by_action IS NOT NULL))
       AND (p_before_at IS NULL OR (b.created_at, b.id) < (p_before_at, COALESCE(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)))
     ORDER BY b.created_at DESC, b.id DESC LIMIT v_lim + 1
  )
  SELECT jsonb_build_object('since', v_from, 'has_more', (SELECT count(*) FROM pg) > v_lim, 'counts', cnt.c, 'today', cnt.t,
    'rows', COALESCE((SELECT jsonb_agg(x.j ORDER BY x.created_at DESC, x.id DESC) FROM (
      SELECT a.id, a.created_at, jsonb_build_object(
          'action_id', a.id, 'action', a.action, 'actor_kind', a.actor_kind, 'actor_agent', a.actor_agent, 'created_at', a.created_at,
          'branch_id', a.branch_id, 'branch_name', br.name, 'target_table', a.target_table, 'target_id', a.target_id,
          'patient_name', CASE a.target_table
               WHEN 'bookings' THEN (SELECT bk.customer_name FROM public.bookings bk WHERE bk.id = a.target_id)
               WHEN 'conversations' THEN (SELECT cu.full_name FROM public.conversations c JOIN public.customers cu ON cu.id = c.customer_id WHERE c.id = a.target_id)
               WHEN 'customers' THEN (SELECT cu.full_name FROM public.customers cu WHERE cu.id = a.target_id) END,
          'inputs', a.inputs, 'ok', a.ok, 'error_code', a.error_code, 'error_message', a.result #>> '{error,message}',
          'message_status', mm.status, 'message_id', mm.id, 'conversation_id', mm.conversation_id, 'customer_id', cv.customer_id,
          'replied_at', (SELECT min(i.created_at) FROM public.messages i WHERE i.conversation_id = mm.conversation_id AND i.direction = 'in' AND i.kind = 'message' AND i.created_at > COALESCE(mm.sent_at, mm.created_at)),
          'handed_to_person', (EXISTS (SELECT 1 FROM public.messages e WHERE e.conversation_id = mm.conversation_id AND e.kind = 'event' AND e.event_type IN ('handoff', 'took_over') AND e.created_at > a.created_at
               AND NOT EXISTS (SELECT 1 FROM public.messages hb WHERE hb.conversation_id = e.conversation_id AND hb.kind = 'event' AND hb.event_type = 'handed_back' AND hb.created_at > e.created_at))),
          'took_over_by_name', (SELECT u.full_name FROM public.messages e JOIN public.users u ON u.id = e.author_user_id WHERE e.conversation_id = mm.conversation_id AND e.kind = 'event' AND e.event_type = 'took_over' AND e.created_at > a.created_at
               AND NOT EXISTS (SELECT 1 FROM public.messages hb WHERE hb.conversation_id = e.conversation_id AND hb.kind = 'event' AND hb.event_type = 'handed_back' AND hb.created_at > e.created_at) ORDER BY e.created_at DESC LIMIT 1),
          'needs_look', k.needs_look,
          'approved', a.approved_by IS NOT NULL, 'approved_by_name', (SELECT u.full_name FROM public.users u WHERE u.id = a.approved_by), -- the name is NULL for a front desk reading someone else's approval: RLS on users shows staff only themselves
          'undone_by_name', (SELECT u.full_name FROM public.action_log ua JOIN public.users u ON u.id = ua.actor_user_id WHERE ua.id = a.undone_by_action),
          'undone', a.undone_by_action IS NOT NULL, 'undone_reason', a.undone_reason,
          'undo_available', (a.undo IS NOT NULL AND a.undone_by_action IS NULL AND (a.undo ->> 'expires_at')::timestamptz > now()
             AND CASE v_role WHEN 'admin' THEN true
                             WHEN 'manager' THEN (a.undo ->> 'kind') IS DISTINCT FROM 'restore' OR (a.undo ->> 'min_role') = 'manager'
                             WHEN 'staff' THEN (a.undo ->> 'kind') IS DISTINCT FROM 'restore'
                             ELSE false END)) AS j
        FROM (SELECT p.id, p.needs_look FROM pg p ORDER BY p.created_at DESC, p.id DESC LIMIT v_lim) k
        JOIN public.action_log a ON a.id = k.id LEFT JOIN public.branches br ON br.id = a.branch_id
        LEFT JOIN LATERAL (SELECT m.id, m.status, m.conversation_id, m.sent_at, m.created_at FROM public.messages m WHERE m.action_id = a.id ORDER BY m.created_at LIMIT 1) mm ON true
        LEFT JOIN public.conversations cv ON cv.id = mm.conversation_id) x), '[]'::jsonb))
  INTO v_res FROM cnt;
  RETURN v_res;
END $$;

REVOKE ALL ON FUNCTION public.agent_activity(uuid, text, text, text, timestamptz, uuid, int, timestamptz, timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.agent_activity(uuid, text, text, text, timestamptz, uuid, int, timestamptz, timestamptz) TO authenticated;

INSERT INTO public.schema_migrations (version, name) VALUES ('036', 'activity-needs-look') ON CONFLICT DO NOTHING;

COMMIT;
