-- migration-033-action-log-policy-initplan (CMD-189): speed. Same rule as 012's action_log_read, with the session lookups wrapped in a scalar subselect so Postgres runs
-- get_user_org_id() / get_user_role() / get_user_branch_ids() ONCE per query (an InitPlan) instead of once per row. get_user_branch_ids() is a SECURITY DEFINER SQL function with SET search_path:
-- it cannot be inlined, so per row it was a separate query (measured locally at 1M action_log rows: manager and front desk 15 s, admin 3 s for agent_activity; the index scan itself took 0.1 s).
-- No change of who sees what. Read-only on data. is_my_booking(target_id) stays per row (it takes the row's target_id). Not in prod yet.
-- Rollback: migration-033-rollback.sql (012's exact text).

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

INSERT INTO public.schema_migrations (version, name) VALUES ('033', 'action-log-policy-initplan') ON CONFLICT DO NOTHING;

COMMIT;
