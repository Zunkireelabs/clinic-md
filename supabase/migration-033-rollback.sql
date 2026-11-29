-- Rollback of 033: action_log_read exactly as migration-012 created it (and as pg_policies showed it before 033).
BEGIN;
DROP POLICY action_log_read ON public.action_log;
CREATE POLICY action_log_read ON public.action_log FOR SELECT TO authenticated
  USING (
    org_id = public.get_user_org_id()
    AND (
      public.get_user_role()::text IN ('admin', 'admin_viewer')
      OR (public.get_user_role()::text IN ('staff', 'manager') AND branch_id = ANY (public.get_user_branch_ids()))
      OR (public.get_user_role()::text = 'practitioner' AND target_table = 'bookings' AND target_id IS NOT NULL
          AND public.is_my_booking(target_id))
    )
  );
DELETE FROM public.schema_migrations WHERE version = '033';
COMMIT;
