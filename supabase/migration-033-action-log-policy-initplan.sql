-- migration-033-action-log-policy-initplan (CMD-189): speed. Same rule as 012's action_log_read, with the session lookups wrapped in a scalar subselect so Postgres runs
-- get_user_org_id() / get_user_role() / get_user_branch_ids() ONCE per query (an InitPlan) instead of once per row. get_user_branch_ids() is a SECURITY DEFINER SQL function with SET search_path:
-- it cannot be inlined, so per row it was a separate query (measured locally at 1M action_log rows: manager and front desk 15 s, admin 3 s for agent_activity; the index scan itself took 0.1 s).
-- No change of who sees what. Read-only on data. is_my_booking(target_id) stays per row (it takes the row's target_id). Not in prod yet.
-- Second part: agent_activity (032) gets `base AS NOT MATERIALIZED` (same signature, grants kept): the page then takes its 51 rows from the index and only the counts scan the window
-- (measured locally at 1M rows: staff/manager 320 ms -> about 210 ms, admin 275 -> 140 ms). No change to what it returns.
-- Rollback: migration-033-rollback.sql (012's policy text and 032's function body).

BEGIN;

DROP POLICY action_log_read ON public.action_log;
CREATE POLICY action_log_read ON public.action_log FOR SELECT TO authenticated
  USING (
    org_id = (SELECT public.get_user_org_id())
    AND (
      (SELECT public.get_user_role())::text IN ('admin', 'admin_viewer')
      OR ((SELECT public.get_user_role())::text IN ('staff', 'manager') AND branch_id = ANY ((SELECT public.get_user_branch_ids())::uuid[]))
      OR ((SELECT public.get_user_role())::text = 'practitioner' AND target_table = 'bookings' AND target_id IS NOT NULL
          AND public.is_my_booking(target_id))
    )
  );

-- agent_activity as 032 made it, with the one change
CREATE OR REPLACE FUNCTION public.agent_activity(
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

  WITH base AS NOT MATERIALIZED (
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

INSERT INTO public.schema_migrations (version, name) VALUES ('033', 'action-log-policy-initplan') ON CONFLICT DO NOTHING;

COMMIT;
