-- migration-032-agent-activity (CMD-172): the read behind Agents -> Activity (/:org/agents/activity), reached from Home's "See all agent activity". Needs 012 (action_log),
-- 013 (messages), 025 (_home_scope, _home_today). Read-only: no table, no data touched. Not in prod yet.
--
-- agent_activity(p_branch, p_filter, p_agent, p_search, p_before_at, p_before_id, p_limit) -> jsonb
--   { since, rows: [...], has_more, counts: {actions, went_through, failed, undone}, today: {actions, went_through, failed} }
-- Window: yesterday 00:00 Asia/Kathmandu until now ("Today and yesterday", the only range drawn). Rows: action_log rows whose actor_kind is agent, rule or system, newest first,
-- keyset paging on (created_at, id): pass the last row's created_at and action_id as p_before_at / p_before_id to get the next page; has_more says whether there is one.
-- No sentences here: the screen writes them (like CMD-150). Each row carries the raw facts: action, actor, target, patient name, inputs, result, ok + error_code + the error's own message,
-- the outgoing message's status (messages.action_id), whether and by whom it was approved (a name only where the caller may read users), whether it was undone and by whom and why, undo_available (same rule as home_done_by_agents), the branch name.
-- p_filter: all | failed (ok is false) | undone. counts and today ignore p_filter (so the chips keep their numbers) but follow branch, agent and search.
-- p_search: part of a patient name or of the action name. p_agent: an actor_agent id. p_limit: 1 to 100, default 50.
-- Who may call it: staff and manager (their branches), admin and admin_viewer (every branch, plus org-level rows with no branch when no branch is chosen). A practitioner, anon or a
-- login with no staff row raises 42501. p_branch NULL = every branch the caller may see; a branch outside their scope raises 42501 (via _home_scope).
-- SECURITY INVOKER: RLS (action_log_read) is the net AND the query scopes org and branch itself.

BEGIN;

-- the row's outgoing message is looked up by messages.action_id, which had no index (partial: most messages carry no action)
CREATE INDEX IF NOT EXISTS idx_messages_action_id ON public.messages (action_id) WHERE action_id IS NOT NULL;

CREATE FUNCTION public.agent_activity(
  p_branch uuid DEFAULT NULL, p_filter text DEFAULT 'all', p_agent text DEFAULT NULL, p_search text DEFAULT NULL,
  p_before_at timestamptz DEFAULT NULL, p_before_id uuid DEFAULT NULL, p_limit int DEFAULT 50
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id();
  v_from timestamptz := (((public._home_today() - 1)::timestamp) AT TIME ZONE 'Asia/Kathmandu');
  v_t0 timestamptz := ((public._home_today()::timestamp) AT TIME ZONE 'Asia/Kathmandu');
  v_lim int := least(greatest(COALESCE(p_limit, 50), 1), 100);
  v_q text := NULLIF(btrim(COALESCE(p_search, '')), '');
  v_res jsonb;
BEGIN
  IF v_role NOT IN ('staff', 'manager', 'admin', 'admin_viewer') THEN RAISE EXCEPTION 'agent_activity: not available for your role' USING ERRCODE = '42501'; END IF;
  IF COALESCE(p_filter, 'all') NOT IN ('all', 'failed', 'undone') THEN RAISE EXCEPTION 'agent_activity: unknown filter' USING ERRCODE = '22023'; END IF;

  WITH base AS (
    SELECT l.id, l.created_at, l.ok, l.undone_by_action
      FROM public.action_log l
     WHERE l.org_id = v_org AND l.actor_kind IN ('agent', 'rule', 'system') AND l.created_at >= v_from
       AND (l.branch_id = ANY (v_scope) OR (p_branch IS NULL AND l.branch_id IS NULL AND v_role IN ('admin', 'admin_viewer')))
       AND (p_agent IS NULL OR l.actor_agent = p_agent)
       AND (v_q IS NULL OR l.action ILIKE '%' || replace(replace(v_q, '%', '\%'), '_', '\_') || '%'
            OR COALESCE(CASE l.target_table
                 WHEN 'bookings' THEN (SELECT b.customer_name FROM public.bookings b WHERE b.id = l.target_id)
                 WHEN 'conversations' THEN (SELECT cu.full_name FROM public.conversations c JOIN public.customers cu ON cu.id = c.customer_id WHERE c.id = l.target_id)
                 WHEN 'customers' THEN (SELECT cu.full_name FROM public.customers cu WHERE cu.id = l.target_id) END, '')
               ILIKE '%' || replace(replace(v_q, '%', '\%'), '_', '\_') || '%')
  ), cnt AS (
    SELECT jsonb_build_object('actions', count(*), 'went_through', count(*) FILTER (WHERE ok), 'failed', count(*) FILTER (WHERE NOT ok), 'undone', count(*) FILTER (WHERE undone_by_action IS NOT NULL)) AS c,
           jsonb_build_object('actions', count(*) FILTER (WHERE created_at >= v_t0), 'went_through', count(*) FILTER (WHERE ok AND created_at >= v_t0), 'failed', count(*) FILTER (WHERE NOT ok AND created_at >= v_t0)) AS t
      FROM base
  ), pg AS ( -- one page, plus one row to know whether there is a next page
    SELECT b.id, b.created_at FROM base b
     WHERE (COALESCE(p_filter, 'all') = 'all' OR (p_filter = 'failed' AND NOT b.ok) OR (p_filter = 'undone' AND b.undone_by_action IS NOT NULL))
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
          'message_status', (SELECT m.status FROM public.messages m WHERE m.action_id = a.id LIMIT 1),
          'approved', a.approved_by IS NOT NULL, 'approved_by_name', (SELECT u.full_name FROM public.users u WHERE u.id = a.approved_by), -- the name is NULL for a front desk reading someone else's approval: RLS on users shows staff only themselves
          'undone_by_name', (SELECT u.full_name FROM public.action_log ua JOIN public.users u ON u.id = ua.actor_user_id WHERE ua.id = a.undone_by_action),
          'undone', a.undone_by_action IS NOT NULL, 'undone_reason', a.undone_reason,
          'undo_available', (a.undo IS NOT NULL AND a.undone_by_action IS NULL AND (a.undo ->> 'expires_at')::timestamptz > now()
             AND CASE v_role WHEN 'admin' THEN true
                             WHEN 'manager' THEN (a.undo ->> 'kind') IS DISTINCT FROM 'restore' OR (a.undo ->> 'min_role') = 'manager'
                             WHEN 'staff' THEN (a.undo ->> 'kind') IS DISTINCT FROM 'restore'
                             ELSE false END)) AS j
        FROM (SELECT p.id FROM pg p ORDER BY p.created_at DESC, p.id DESC LIMIT v_lim) k
        JOIN public.action_log a ON a.id = k.id LEFT JOIN public.branches br ON br.id = a.branch_id) x), '[]'::jsonb))
  INTO v_res FROM cnt;
  RETURN v_res;
END $$;

REVOKE ALL ON FUNCTION public.agent_activity(uuid, text, text, text, timestamptz, uuid, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.agent_activity(uuid, text, text, text, timestamptz, uuid, int) TO authenticated;

INSERT INTO public.schema_migrations (version, name) VALUES ('032', 'agent-activity') ON CONFLICT DO NOTHING;

COMMIT;
