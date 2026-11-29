-- migration-029-home-setup (CMD-162): the Setup checklist on Home for a new clinic (owner). Brief: docs/briefs/CMD-162-setup-checklist.md.
-- Needs 011 (users.dentist_id), 013 (channel_accounts), 016/017/018 (agent_settings, playbooks). Not in prod yet. No new table: "done" is read from real rows.
--
-- home_setup() returns { steps: [{ key, done, detail }], done, total }, in the order of the board. SECURITY INVOKER: RLS is the net AND every query scopes to the
-- caller's organization itself. Owner only (admin, admin_viewer): anyone else raises 42501. Clinic-level, so it takes no branch argument.
-- Steps (done means):
--   hours      every active branch has an open and a close time (branches.open_time / close_time; one pair per branch, no per-weekday hours exist)
--   services   at least one active treatment
--   team       at least one active dentist and at least one other active login; detail counts the logins linked to a dentist (users.dentist_id)
--   channels   at least one channel_accounts row with status 'connected'
--   reminders  the clinic-wide follow_up agent is on AND booking_confirmation or day_before_reminder is on (018 seeds all of them off)
-- NOT returned on purpose (CMD-150 rule: hide what has no feature, no stubs): "Pick a specialty pack", "Teach the clinic brain the basics", "Import patients".
-- They come back with specialty packs, the clinic brain and patient import.
-- Times: none. Nothing here is executable by anon or PUBLIC.

BEGIN;

CREATE FUNCTION public.home_setup() RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
  v_org uuid := public.get_user_org_id(); v_role text := public.get_user_role()::text;
  v_hours jsonb; v_branches int; v_hours_ok int; v_treat int; v_dentists int; v_logins int; v_linked int; v_chan jsonb; v_agent boolean; v_pb jsonb; v_steps jsonb; v_done int;
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role NOT IN ('admin', 'admin_viewer')
     OR NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE) THEN
    RAISE EXCEPTION 'home_setup: the owner only' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('name', b.name, 'open', to_char(b.open_time, 'HH24:MI'), 'close', to_char(b.close_time, 'HH24:MI')) ORDER BY b.name), '[]'),
         count(*), count(*) FILTER (WHERE b.open_time IS NOT NULL AND b.close_time IS NOT NULL)
    INTO v_hours, v_branches, v_hours_ok FROM public.branches b WHERE b.org_id = v_org AND b.is_active IS NOT FALSE;
  SELECT count(*) INTO v_treat FROM public.treatments t WHERE t.org_id = v_org AND t.is_active IS NOT FALSE;
  SELECT count(*) INTO v_dentists FROM public.dentists d WHERE d.org_id = v_org AND d.is_active IS NOT FALSE;
  SELECT count(*), count(*) FILTER (WHERE u.dentist_id IS NOT NULL) INTO v_logins, v_linked FROM public.users u WHERE u.org_id = v_org AND u.is_active IS NOT FALSE;
  SELECT COALESCE(jsonb_agg(DISTINCT c.channel), '[]') INTO v_chan FROM public.channel_accounts c WHERE c.org_id = v_org AND c.status = 'connected';
  SELECT COALESCE(s.enabled, false) INTO v_agent FROM public.agent_settings s WHERE s.org_id = v_org AND s.branch_id IS NULL AND s.agent = 'follow_up';
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'key', p.key, 'enabled', p.enabled) ORDER BY p.key), '[]') INTO v_pb
    FROM public.playbooks p WHERE p.org_id = v_org AND p.branch_id IS NULL AND p.agent = 'follow_up' AND p.key IN ('booking_confirmation', 'day_before_reminder');

  v_steps := jsonb_build_array(
    jsonb_build_object('key', 'hours', 'done', v_branches > 0 AND v_hours_ok = v_branches, 'detail', jsonb_build_object('branches', v_hours)),
    jsonb_build_object('key', 'services', 'done', v_treat > 0, 'detail', jsonb_build_object('count', v_treat)),
    jsonb_build_object('key', 'team', 'done', v_dentists > 0 AND v_logins > 1, 'detail', jsonb_build_object('people', v_logins, 'dentists', v_dentists, 'linked', v_linked)),
    jsonb_build_object('key', 'channels', 'done', jsonb_array_length(v_chan) > 0, 'detail', jsonb_build_object('channels', v_chan)),
    jsonb_build_object('key', 'reminders', 'done', COALESCE(v_agent, false) AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_pb) e WHERE (e ->> 'enabled')::boolean),
                       'detail', jsonb_build_object('agent_on', COALESCE(v_agent, false), 'playbooks', v_pb)));
  SELECT count(*) INTO v_done FROM jsonb_array_elements(v_steps) e WHERE (e ->> 'done')::boolean;
  RETURN jsonb_build_object('steps', v_steps, 'done', v_done, 'total', jsonb_array_length(v_steps));
END $$;

REVOKE ALL ON FUNCTION public.home_setup() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.home_setup() TO authenticated;

INSERT INTO public.schema_migrations (version, name) VALUES ('029', 'home-setup') ON CONFLICT DO NOTHING;

COMMIT;
