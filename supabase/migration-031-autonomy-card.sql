-- migration-031-autonomy-card (CMD-164): the Home autonomy suggestion for the manager ("Move to level 2"). Brief: docs/briefs/CMD-164-autonomy-card.md. Needs 016 (playbooks, work items), 025, 030.
--   _home_autonomy_snoozed(playbook)  SECURITY DEFINER: has this playbook's suggestion been dismissed (Not now) in the last 14 days? action_log is readable only per branch for a manager and a
--                                     clinic-wide dismissal has no branch, so the read goes through this helper: it answers one boolean, for the caller's own organization, manager or admin only.
--   _home_autonomy_stats(scope)      SECURITY DEFINER: the suggestion's counts (approved / decided drafts of the last 28 days per qualifying playbook, in the caller's own branches). Manager only; returns COUNTS only. DEFINER because evaluating
--                                     the agent_work_items policy row by row cost about 2 s at 150k decided drafts (same reason as _home_share_by_branch in 025); it intersects the requested branches with the caller's own.
--   act_autonomy_dismiss(playbook)    the "Not now" action: admin, or a manager for a clinic-wide playbook or one of their branches. Writes ONE audit row (action_log), no other change, no undo.
--   home_needs_you                    the 030 body plus a manager-only arm computing the suggestion at read time (no table, no generator, no work-item rows, no kind change).
-- Same signature and grants as 030 (CREATE OR REPLACE keeps them). Rollback: migration-031-rollback.sql restores the 030 body byte for byte. Run as postgres, local first. Not in prod.

BEGIN;

CREATE FUNCTION public._home_autonomy_snoozed(p_playbook uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_org uuid := public.get_user_org_id(); v_role text := public.get_user_role()::text;
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role NOT IN ('manager', 'admin') THEN RETURN false; END IF;
  RETURN EXISTS (SELECT 1 FROM public.action_log l WHERE l.org_id = v_org AND l.action = 'autonomy.dismiss' AND l.ok AND l.target_id = p_playbook AND l.created_at > now() - interval '14 days');
END $$;

CREATE INDEX idx_work_items_decided ON public.agent_work_items (playbook_id, decided_at) WHERE status IN ('approved', 'edited', 'rejected');

-- Tuning knobs: 28 days, at least 30 decided drafts, at least 90 % approved unchanged (here); 14 days of quiet after Not now (_home_autonomy_snoozed).
CREATE FUNCTION public._home_autonomy_stats(p_scope uuid[])
  RETURNS TABLE (playbook_id uuid, agent text, key text, name text, approved bigint, total bigint, last_decided timestamptz) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_org uuid := public.get_user_org_id(); v_allowed uuid[]; v_role text := public.get_user_role()::text;
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role <> 'manager' THEN RETURN; END IF;
  v_allowed := public._home_scope(NULL);
  RETURN QUERY
  SELECT p.id, p.agent, p.key, p.name, count(*) FILTER (WHERE w.status = 'approved')::bigint, count(*)::bigint, max(w.decided_at)
    FROM public.playbooks p JOIN public.agent_work_items w ON w.playbook_id = p.id
   WHERE p.org_id = v_org AND p.branch_id IS NULL AND p.enabled AND p.level = 1
     AND COALESCE((SELECT a.enabled FROM public.agent_settings a WHERE a.org_id = v_org AND a.branch_id IS NULL AND a.agent = p.agent), false)
     AND COALESCE((SELECT a.max_level FROM public.agent_settings a WHERE a.org_id = v_org AND a.branch_id IS NULL AND a.agent = p.agent), 1) >= 2
     AND w.org_id = v_org AND w.branch_id = ANY (p_scope) AND w.branch_id = ANY (v_allowed) AND w.status IN ('approved', 'edited', 'rejected') AND w.decided_at >= now() - interval '28 days'
   GROUP BY p.id, p.agent, p.key, p.name
  HAVING count(*) >= 30 AND count(*) FILTER (WHERE w.status = 'approved') * 10 >= count(*) * 9;
END $$;

CREATE FUNCTION public.act_autonomy_dismiss(p_playbook uuid, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; v_org uuid; pb public.playbooks;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  v_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('playbook_id', p_playbook) || public._act_ctx_inputs(p_ctx, ctx);
  IF ctx ->> 'kind' <> 'person' OR ctx ->> 'role' NOT IN ('admin', 'manager') THEN
    RETURN public._act_finish(ctx, 'autonomy.dismiss', v_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Your role cannot change a playbook.', p_playbook, NULL, 'playbooks');
  END IF;
  SELECT * INTO pb FROM public.playbooks WHERE id = p_playbook AND org_id = v_org;
  IF pb.id IS NULL OR (ctx ->> 'role' = 'manager' AND pb.branch_id IS NOT NULL AND NOT COALESCE(ctx -> 'branch_ids', '[]'::jsonb) ? pb.branch_id::text) THEN
    RETURN public._act_finish(ctx, 'autonomy.dismiss', v_org, NULL, v_inputs, false, NULL, 'PLAYBOOK_NOT_FOUND', 'Playbook not found.', NULL, NULL, 'playbooks');
  END IF;
  RETURN public._act_finish(ctx, 'autonomy.dismiss', v_org, pb.branch_id, v_inputs, true, jsonb_build_object('playbook_id', pb.id, 'snoozed_days', 14), NULL, NULL, pb.id, NULL, 'playbooks');
END $$;

CREATE OR REPLACE FUNCTION public.home_needs_you(p_branch uuid DEFAULT NULL)
  RETURNS TABLE (kind text, urgent boolean, created_at timestamptz, ref jsonb, payload jsonb) LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id();
  v_today date := public._home_today(); v_dentist uuid := public.get_user_dentist_id(); v_pause jsonb := public._home_pause(public.get_user_org_id()); v_bud jsonb := public._home_budget(public.get_user_org_id());
BEGIN
  RETURN QUERY
  SELECT x.kind, x.urgent, x.created_at, x.ref, x.payload FROM (
    -- hand-offs
    SELECT 'handoff'::text AS kind, c.urgent AS urgent, COALESCE(c.needs_person_since, c.updated_at) AS created_at, 0 AS grp,
           jsonb_build_object('conversation_id', c.id, 'customer_id', c.customer_id, 'branch_id', c.branch_id) AS ref,
           jsonb_build_object('reason', c.handoff_reason, 'summary', c.handoff_summary, 'channel', c.channel, 'address', c.address, 'patient_name', cu.full_name, 'patient_phone', cu.phone,
                              'agent', (SELECT l.actor_agent FROM public.action_log l WHERE l.target_table = 'conversations' AND l.target_id = c.id AND l.action = 'conversation.handoff' AND l.ok ORDER BY l.created_at DESC LIMIT 1),
                              'practitioner_id', c.practitioner_id, 'assigned_to', c.assigned_to, 'assigned_by', c.assigned_by,
                              'assigned_by_name', (SELECT u.full_name FROM public.users u WHERE u.id = c.assigned_by), 'assign_note', c.assign_note, 'assigned_at', c.assigned_at) AS payload
      FROM public.conversations c LEFT JOIN public.customers cu ON cu.id = c.customer_id
     WHERE c.org_id = v_org AND c.state = 'needs_person' AND c.branch_id = ANY (v_scope)
       AND CASE v_role WHEN 'staff' THEN (c.handoff_reason IS DISTINCT FROM 'clinical' OR c.practitioner_id IS NULL)
                       WHEN 'manager' THEN (c.assigned_to = auth.uid() OR (c.assigned_to IS NULL AND c.practitioner_id IS NULL))
                       WHEN 'practitioner' THEN c.handoff_reason = 'clinical' AND c.practitioner_id IS NOT NULL AND c.practitioner_id = v_dentist
                       ELSE false END
    UNION ALL
    -- agent drafts and exceptions (the open rows of work_queue's work_item half, with what a card needs)
    SELECT w.kind, w.urgent, w.created_at, 0,
           jsonb_build_object('work_item_id', w.id, 'customer_id', w.customer_id, 'booking_id', w.booking_id, 'conversation_id', w.conversation_id, 'branch_id', w.branch_id),
           jsonb_build_object('agent', w.agent, 'title', w.title, 'summary', w.summary, 'proposed_action', w.proposed_action, 'proposed_inputs', w.proposed_inputs, 'sources', w.sources,
                              'expires_at', w.expires_at, 'patient_name', cu.full_name, 'patient_phone', cu.phone, 'playbook_id', w.playbook_id,
                              -- the facts behind "Why" (CMD-181): the screen writes the sentence and leaves out a part whose fact is missing; NULL when the draft has no patient
                              'why', CASE WHEN w.customer_id IS NULL THEN NULL ELSE jsonb_build_object(
                                'last_visit', (SELECT max(b.date) FROM public.bookings b WHERE b.customer_id = w.customer_id AND b.status = 'Completed'),
                                'has_upcoming', EXISTS (SELECT 1 FROM public.bookings b WHERE b.customer_id = w.customer_id AND b.date >= v_today AND b.status IN ('Pending', 'Confirmed')),
                                'channel', w.proposed_inputs ->> 'channel',
                                'consent', (SELECT pc.status FROM public.patient_channels pc WHERE pc.org_id = v_org AND pc.customer_id = w.customer_id AND pc.channel = w.proposed_inputs ->> 'channel'
                                             AND pc.purpose = COALESCE(w.proposed_inputs ->> 'purpose', 'service') ORDER BY pc.updated_at DESC LIMIT 1)) END)
      FROM public.agent_work_items w LEFT JOIN public.customers cu ON cu.id = w.customer_id
     WHERE v_role IN ('staff', 'manager') AND w.org_id = v_org AND w.branch_id = ANY (v_scope) AND w.status = 'open' AND (w.expires_at IS NULL OR w.expires_at > now())
    UNION ALL
    -- not confirmed: the open flags, one card per booking date
    SELECT 'not_confirmed', false, min(f.raised_at), 0,
           jsonb_build_object('date', b.date, 'branch_ids', jsonb_agg(DISTINCT b.branch_id)),
           jsonb_build_object('date', b.date, 'count', count(*), 'bookings', jsonb_agg(jsonb_build_object('booking_id', b.id, 'branch_id', b.branch_id, 'patient', b.customer_name, 'time', b.start_time,
                              'treatment', COALESCE(b.treatment_name_snapshot, t.name), 'flagged_at', f.raised_at, 'reason', f.reason) ORDER BY b.start_time))
      FROM public.booking_flags f JOIN public.bookings b ON b.id = f.booking_id LEFT JOIN public.treatments t ON t.id = b.treatment_id
     WHERE v_role = 'staff' AND f.org_id = v_org AND f.kind = 'not_confirmed' AND f.cleared_at IS NULL AND b.branch_id = ANY (v_scope)
       AND b.date >= v_today AND b.status IN ('Pending', 'Confirmed')
     GROUP BY b.date
    UNION ALL
    -- double bookings: the same chair, overlapping, neither Cancelled nor No Show, today through today + 7 (back-to-back is not an overlap; a chair with room for several is skipped)
    SELECT 'double_booking', false, greatest(b1.created_at, b2.created_at), 0,
           jsonb_build_object('chair_id', b1.chair_id, 'booking_ids', jsonb_build_array(b1.id, b2.id), 'branch_id', b1.branch_id),
           jsonb_build_object('chair', ch.name, 'date', b1.date, 'bookings', jsonb_build_array(
             jsonb_build_object('booking_id', b1.id, 'patient', b1.customer_name, 'time', b1.start_time, 'treatment', COALESCE(b1.treatment_name_snapshot, t1.name), 'dentist', b1.dentist_name_snapshot, 'created_at', b1.created_at),
             jsonb_build_object('booking_id', b2.id, 'patient', b2.customer_name, 'time', b2.start_time, 'treatment', COALESCE(b2.treatment_name_snapshot, t2.name), 'dentist', b2.dentist_name_snapshot, 'created_at', b2.created_at)))
      FROM public.bookings b1
      JOIN public.bookings b2 ON b2.chair_id = b1.chair_id AND b2.date = b1.date AND b2.id > b1.id AND b1.start_datetime < b2.end_datetime AND b2.start_datetime < b1.end_datetime
      JOIN public.chairs ch ON ch.id = b1.chair_id
      LEFT JOIN public.treatments t1 ON t1.id = b1.treatment_id LEFT JOIN public.treatments t2 ON t2.id = b2.treatment_id
     WHERE v_role = 'manager' AND b1.chair_id IS NOT NULL AND b1.branch_id = ANY (v_scope) AND b2.branch_id = ANY (v_scope) AND ch.capacity = 1
       AND b1.date BETWEEN v_today AND v_today + 7 AND b1.status NOT IN ('Cancelled', 'No Show') AND b2.status NOT IN ('Cancelled', 'No Show')
    UNION ALL
    -- notes to sign: the practitioner's own consultations with an AI draft and no signature, oldest draft first (grp 1 sorts them after everything else)
    SELECT 'note_to_sign', false, c.ai_drafted_at, 1,
           jsonb_build_object('consultation_id', c.id, 'booking_id', c.booking_id, 'customer_id', c.customer_id, 'branch_id', c.branch_id),
           jsonb_build_object('patient_name', c.patient_name, 'visit_date', b.date, 'treatment', COALESCE(b.treatment_name_snapshot, t.name), 'recording_seconds', c.recording_duration_seconds,
                              'drafted_at', c.ai_drafted_at, 'ai_draft', c.ai_draft, 'note_template', c.note_template)
      FROM public.consultations c JOIN public.bookings b ON b.id = c.booking_id LEFT JOIN public.treatments t ON t.id = b.treatment_id
     WHERE v_role = 'practitioner' AND c.org_id = v_org AND c.ai_drafted_at IS NOT NULL AND c.signed_at IS NULL AND (c.branch_id IS NULL OR c.branch_id = ANY (v_scope))
       AND v_dentist IS NOT NULL AND (b.dentist_id = v_dentist OR EXISTS (SELECT 1 FROM public.booking_dentists bd WHERE bd.booking_id = b.id AND bd.dentist_id = v_dentist))
    UNION ALL
    -- the owner's budget card (warn or used up); the amounts come through the DEFINER helper, which only answers an owner (v_bud is NULL for everyone else)
    SELECT 'budget', (v_bud ->> 'state') = 'used_up', COALESCE((v_pause ->> 'since')::timestamptz, now()), 0,
           jsonb_build_object('month', v_bud ->> 'month'),
           v_bud || jsonb_build_object('days_left', ((((v_bud ->> 'month')::date + interval '1 month')::date) - v_today))
     WHERE v_role IN ('admin', 'admin_viewer') AND v_bud IS NOT NULL AND v_bud ->> 'state' IN ('warn', 'used_up')
    UNION ALL
    -- only while agents are paused: how many conversations wait for a person (everyone who sees Needs you except the practitioner)
    SELECT 'waiting_for_person', false, COALESCE((v_pause ->> 'since')::timestamptz, now()), 0,
           jsonb_build_object('paused', v_pause ->> 'paused'),
           jsonb_build_object('paused', v_pause ->> 'paused', 'since', v_pause ->> 'since', 'count', w.n)
      FROM (SELECT count(*) AS n FROM public.conversations c WHERE c.org_id = v_org AND c.state = 'needs_person' AND c.branch_id = ANY (v_scope)) w
     WHERE v_role IN ('staff', 'manager', 'admin', 'admin_viewer') AND (v_pause ->> 'paused') IS NOT NULL AND w.n > 0
    UNION ALL
    -- autonomy suggestion (CMD-164), manager only: an enabled clinic-wide playbook still at level 1 whose last-28-days drafts (in the manager's branches) were approved unchanged often enough.
    -- Computed here at read time: prod has no pg_cron, so there is no generator job and no row to keep. "Move to level 2" is act_playbook_set_level; "Not now" is act_autonomy_dismiss (the 14-day cool-down).
    -- The tuning knobs (28 days, 30 drafts, 90 %) are in _home_autonomy_stats, the 14 days of quiet in _home_autonomy_snoozed.
    SELECT 'autonomy_suggestion', false, s.last_decided, 0,
           jsonb_build_object('playbook_id', s.playbook_id),
           jsonb_build_object('agent', s.agent, 'playbook_id', s.playbook_id, 'key', s.key, 'name', s.name, 'from', 1, 'to', 2, 'approved', s.approved, 'total', s.total, 'window_days', 28)
      FROM public._home_autonomy_stats(v_scope) s
     WHERE v_role = 'manager' AND NOT public._home_autonomy_snoozed(s.playbook_id)
  ) x ORDER BY x.grp, x.urgent DESC, CASE WHEN x.grp = 1 THEN x.created_at END ASC, x.created_at DESC;
END $$;

REVOKE ALL ON FUNCTION public._home_autonomy_snoozed(uuid), public._home_autonomy_stats(uuid[]), public.act_autonomy_dismiss(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._home_autonomy_snoozed(uuid), public._home_autonomy_stats(uuid[]), public.act_autonomy_dismiss(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.act_autonomy_dismiss(uuid, jsonb) TO service_role;

INSERT INTO public.schema_migrations (version, name) VALUES ('031', 'autonomy-card') ON CONFLICT DO NOTHING;

COMMIT;
