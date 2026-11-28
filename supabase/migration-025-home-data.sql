-- migration-025-home-data (CMD-150): the database reads (plus one small write) behind the Home screen (CMD-76). Brief: docs/briefs/CMD-150-home-data.md.
-- Needs 011 (practitioner), 012 (action_log, booking_flags), 013 (conversations), 016 (agent platform), 019 (patient_alerts), 020 (consultations). Not in prod yet.
--
-- One function per Home section, so one failing section does not take the others down:
--   home_counts, home_number, home_needs_you, home_today, home_done_by_agents, home_agents_status  (reads)    home_mark_seen  (the one write)
-- Reads are SECURITY INVOKER: RLS is the net AND every query scopes org and branch itself. Three DEFINER helpers exist, each checking the caller first and returning
-- aggregates only: _home_budget (owner only: ai_budget_status is service-only, and the spend policy made the top-spender query slow), _home_pause (any staff role, no amounts:
-- the AI switch and the budget state) and _home_share_by_branch (conversation counts: the messages / action_log policies, evaluated row by row, made "handled by agents" take
-- 1-2 s at 60k messages; it intersects the requested branches with the caller's own). home_agents_status is DEFINER for the same reason as the helpers it calls.
-- Times are Asia/Kathmandu (016 convention).
-- p_branch: NULL = every branch the caller may see; a branch outside the caller's scope raises 42501. Nothing here is executable by anon.
-- Hidden on purpose (brief 2.2/2.3), so nothing here returns them: Collections batch, Scribe style suggestion, autonomy suggestion/request, morning briefing,
-- pre-visit summaries, walk-ins, staff due time / running late, "AI service not responding", "cash/QR reconciled", the Setup checklist.

BEGIN;

-- 1. the one piece of UI state: when a person last opened Home. Written only by home_mark_seen (no direct writes for any API role, like every table since 012).
CREATE TABLE public.home_seen (
  user_id  uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE CASCADE,
  org_id   uuid NOT NULL REFERENCES public.organizations(id),
  seen_at  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.home_seen ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.home_seen FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.home_seen TO authenticated;
CREATE POLICY home_seen_own ON public.home_seen FOR SELECT TO authenticated
  USING (user_id = auth.uid() AND org_id = public.get_user_org_id());

-- two small partial indexes for the reads below (EXPLAIN against 40k bookings / 100k log rows / 60k messages): the messages of the last 7 days, and the AI switch lookups in action_log
CREATE INDEX idx_messages_org_created_msg ON public.messages (org_id, created_at) WHERE kind = 'message';
CREATE INDEX idx_action_log_ai_switch ON public.action_log (org_id, created_at DESC) WHERE action = 'ai.set_enabled';

-- 2. helpers (INVOKER ones are granted to authenticated because the INVOKER readers call them as the caller; none of them returns anything the caller could not read)
CREATE FUNCTION public._home_today() RETURNS date LANGUAGE sql STABLE SET search_path = public
  AS $$ SELECT (now() AT TIME ZONE 'Asia/Kathmandu')::date $$;

-- the branches the caller may use: admin / admin_viewer every branch of the org, staff / manager / practitioner their own; a branch outside that raises 42501
CREATE FUNCTION public._home_scope(p_branch uuid) RETURNS uuid[] LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id(); v_all uuid[];
BEGIN
  IF auth.uid() IS NULL OR v_role IS NULL OR v_org IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE) THEN
    RAISE EXCEPTION 'home: signed-in staff only' USING ERRCODE = '42501';
  END IF;
  IF v_role IN ('admin', 'admin_viewer') THEN
    SELECT COALESCE(array_agg(b.id), '{}') INTO v_all FROM public.branches b WHERE b.org_id = v_org;
  ELSE
    SELECT COALESCE(array_agg(b.id), '{}') INTO v_all FROM public.branches b WHERE b.org_id = v_org AND b.id = ANY (public.get_user_branch_ids());
  END IF;
  IF p_branch IS NOT NULL THEN
    IF NOT (p_branch = ANY (v_all)) THEN RAISE EXCEPTION 'home: that branch is outside your scope' USING ERRCODE = '42501'; END IF;
    RETURN ARRAY[p_branch];
  END IF;
  RETURN v_all;
END $$;

-- "handled by agents": of the conversations with a message in [p_from, p_to), the share that never needed a person, 0-100, NULL when none were active.
-- Needed a person = a conversation.handoff, .take_over or .assign in action_log for it up to p_to. Conversations with no branch are not counted.
-- _home_share_by_branch returns COUNTS only. It is SECURITY DEFINER because evaluating the messages / action_log policies row by row made this the slowest read on
-- Home (about 1-2 s at 60k messages, 100x slower than the aggregate itself); it re-checks the caller first: _home_scope(NULL) raises 42501 for anyone who is not signed-in
-- staff, and the branches asked for are INTERSECTED with the caller's own, so a forged p_scope can never reach another branch or clinic.
CREATE FUNCTION public._home_share_by_branch(p_scope uuid[], p_from timestamptz, p_to timestamptz)
  RETURNS TABLE (branch_id uuid, active bigint, needed bigint) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_org uuid := public.get_user_org_id(); v_allowed uuid[] := public._home_scope(NULL);
BEGIN
  RETURN QUERY
  WITH act AS (
    SELECT DISTINCT m.conversation_id AS cid FROM public.messages m
     WHERE m.org_id = v_org AND m.kind = 'message' AND m.created_at >= p_from AND m.created_at < p_to
  )
  SELECT c.branch_id, count(*)::bigint,
         count(*) FILTER (WHERE EXISTS (SELECT 1 FROM public.action_log l
                                         WHERE l.target_table = 'conversations' AND l.target_id = c.id AND l.ok
                                           AND l.action IN ('conversation.handoff', 'conversation.take_over', 'conversation.assign') AND l.created_at < p_to))::bigint
    FROM act JOIN public.conversations c ON c.id = act.cid
   WHERE c.org_id = v_org AND c.branch_id = ANY (p_scope) AND c.branch_id = ANY (v_allowed)
   GROUP BY c.branch_id;
END $$;

CREATE FUNCTION public._home_agent_share(p_scope uuid[], p_from timestamptz, p_to timestamptz) RETURNS numeric LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT CASE WHEN COALESCE(sum(t.active), 0) = 0 THEN NULL ELSE round((sum(t.active) - sum(t.needed)) * 100.0 / sum(t.active)) END
    FROM public._home_share_by_branch(p_scope, p_from, p_to) t $$;

-- the money the owner sees about AI: ai_budget_status() is service-only, so this checks the caller (admin / admin_viewer of that org) and passes it on; NULL for anyone else
CREATE FUNCTION public._home_budget(p_org uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE s jsonb;
BEGIN
  IF auth.uid() IS NULL OR p_org IS DISTINCT FROM public.get_user_org_id() OR public.get_user_role()::text NOT IN ('admin', 'admin_viewer') THEN RETURN NULL; END IF;
  s := public.ai_budget_status(p_org);
  -- who spent the most this month (the budget card's "most of the rise is ..."): read here, past the per-row spend policy, which made it the slowest part of Needs you
  RETURN s || jsonb_build_object('top_spenders', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('agent', t.agent, 'branch_id', t.branch_id, 'cost_npr', t.cost) ORDER BY t.cost DESC)
      FROM (SELECT sp.agent, sp.branch_id, sum(sp.cost_npr) AS cost FROM public.ai_spend sp
             WHERE sp.org_id = p_org AND sp.created_at >= (((s ->> 'month')::date)::timestamp AT TIME ZONE 'Asia/Kathmandu')
             GROUP BY sp.agent, sp.branch_id ORDER BY sum(sp.cost_npr) DESC LIMIT 3) t), '[]'::jsonb));
END $$;

-- why agents are paused for the whole clinic, and since when; no amounts, so every staff role may read it. paused: NULL | AI_OFF | NO_BUDGET | BUDGET_USED_UP.
-- AI on and no budget row at all = NO_BUDGET ("No AI budget set"; 016: 'none' blocks every agent except the Scribe), not BUDGET_USED_UP, and no 'since'.
-- Per-agent AGENT_OFF is not a Home pause.
CREATE FUNCTION public._home_pause(p_org uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_on boolean; s jsonb; v_since timestamptz; v_ms timestamptz;
BEGIN
  IF auth.uid() IS NULL OR p_org IS DISTINCT FROM public.get_user_org_id() OR public.get_user_role() IS NULL THEN RETURN jsonb_build_object('paused', NULL, 'since', NULL); END IF;
  SELECT COALESCE(o.ai_consultation_enabled, false) INTO v_on FROM public.organizations o WHERE o.id = p_org;
  IF NOT COALESCE(v_on, false) THEN
    SELECT max(l.created_at) INTO v_since FROM public.action_log l
     WHERE l.org_id = p_org AND l.action = 'ai.set_enabled' AND l.ok AND (l.result ->> 'enabled') = 'false';
    RETURN jsonb_build_object('paused', 'AI_OFF', 'since', v_since);
  END IF;
  s := public.ai_budget_status(p_org);
  IF s ->> 'state' = 'none' THEN RETURN jsonb_build_object('paused', 'NO_BUDGET', 'since', NULL); END IF;
  IF s ->> 'state' = 'used_up' THEN
    v_ms := ((s ->> 'month')::date)::timestamp AT TIME ZONE 'Asia/Kathmandu';
    SELECT min(t.created_at) INTO v_since FROM (
      SELECT x.created_at, sum(x.cost_npr) OVER (ORDER BY x.created_at, x.id) AS cum FROM public.ai_spend x
       WHERE x.org_id = p_org AND x.created_at >= v_ms AND x.created_at < (((s ->> 'month')::date + interval '1 month')::timestamp AT TIME ZONE 'Asia/Kathmandu')) t
     WHERE t.cum >= (s ->> 'amount')::numeric;
    RETURN jsonb_build_object('paused', 'BUDGET_USED_UP', 'since', COALESCE(v_since, v_ms));
  END IF;
  RETURN jsonb_build_object('paused', NULL, 'since', NULL);
END $$;

-- the caller's bookings today as Home rows (practitioner column; the owner's "My patients"): alert chips, a new_patient flag, the status as stored (the screen words it)
CREATE FUNCTION public._home_my_rows(p_scope uuid[], p_date date, p_limit int, p_open_only boolean) RETURNS jsonb LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT COALESCE(jsonb_agg(r.j ORDER BY r.st), '[]'::jsonb) FROM (
    SELECT b.start_time AS st, jsonb_build_object(
        'booking_id', b.id, 'branch_id', b.branch_id, 'customer_id', b.customer_id, 'time', b.start_time, 'patient', b.customer_name,
        'treatment', COALESCE(b.treatment_name_snapshot, t.name), 'chair', COALESCE(b.chair_name_snapshot, ch.name), 'status', b.status,
        'alerts', COALESCE((SELECT jsonb_agg(jsonb_build_object('type', a.type, 'text', a.text, 'severity', a.severity)
                                              ORDER BY CASE a.severity WHEN 'danger' THEN 0 WHEN 'caution' THEN 1 ELSE 2 END, a.created_at)
                              FROM public.patient_alerts a WHERE a.customer_id = b.customer_id AND a.org_id = public.get_user_org_id() AND a.removed_at IS NULL), '[]'::jsonb),
        'new_patient', NOT EXISTS (SELECT 1 FROM public.bookings o WHERE o.customer_id = b.customer_id AND o.id <> b.id AND o.status <> 'Cancelled'
                                      AND (o.date < b.date OR (o.date = b.date AND o.start_time < b.start_time)))) AS j
      FROM public.bookings b
      LEFT JOIN public.treatments t ON t.id = b.treatment_id
      LEFT JOIN public.chairs ch ON ch.id = b.chair_id
     WHERE b.branch_id = ANY (p_scope) AND b.date = p_date AND b.status <> 'Cancelled' AND public.is_my_booking(b.id)
       AND (NOT p_open_only OR b.status IN ('Pending', 'Confirmed', 'In-Progress'))
     ORDER BY b.start_time LIMIT p_limit) r $$;

-- 3. the count line ---------------------------------------------------------------------------------------------------------------
-- patients_today = distinct customers among today's bookings that are not Cancelled; bookings_today = those bookings. owner: branches. practitioner (own only): my_* and notes_to_sign.
CREATE FUNCTION public.home_counts(p_branch uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_today date := public._home_today(); v_dentist uuid := public.get_user_dentist_id(); r jsonb;
BEGIN
  r := jsonb_build_object(
    'patients_today', (SELECT count(DISTINCT b.customer_id) FROM public.bookings b
                        WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled' AND (v_role <> 'practitioner' OR public.is_my_booking(b.id))),
    'bookings_today', (SELECT count(*) FROM public.bookings b
                        WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled' AND (v_role <> 'practitioner' OR public.is_my_booking(b.id))));
  IF v_role IN ('admin', 'admin_viewer') THEN r := r || jsonb_build_object('branches', cardinality(v_scope)); END IF;
  IF v_role = 'practitioner' THEN
    r := r || jsonb_build_object(
      'my_patients_today', (SELECT count(DISTINCT b.customer_id) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled' AND public.is_my_booking(b.id)),
      'my_seen_today', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status = 'Completed' AND public.is_my_booking(b.id)),
      'notes_to_sign', (SELECT count(*) FROM public.consultations c JOIN public.bookings b ON b.id = c.booking_id
                         WHERE c.org_id = public.get_user_org_id() AND c.ai_drafted_at IS NOT NULL AND c.signed_at IS NULL AND (c.branch_id IS NULL OR c.branch_id = ANY (v_scope))
                           AND v_dentist IS NOT NULL AND (b.dentist_id = v_dentist OR EXISTS (SELECT 1 FROM public.booking_dentists bd WHERE bd.booking_id = b.id AND bd.dentist_id = v_dentist))));
  END IF;
  RETURN r;
END $$;

-- 4. the header number and its badge ------------------------------------------------------------------------------------------------------
-- agent_share (everyone but the practitioner): the last 7 days (rolling) against the 7 days before. owner with p_branch NULL also gets by_branch.
-- same_day_notes (practitioner): own consultations whose visit date is in the 7 full days up to yesterday, against the 7 days before: the share signed on the visit's Kathmandu date.
-- value / previous are 0-100 whole numbers, or NULL when there was nothing to measure (the screen hides the number; never 0% for "no data").
CREATE FUNCTION public.home_number(p_branch uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_today date := public._home_today(); v_dentist uuid := public.get_user_dentist_id(); r jsonb; v_cur numeric; v_prev numeric; v_by jsonb;
BEGIN
  IF v_role = 'practitioner' THEN
    SELECT CASE WHEN count(*) FILTER (WHERE b.date BETWEEN v_today - 7 AND v_today - 1) = 0 THEN NULL
                ELSE round(100.0 * count(*) FILTER (WHERE b.date BETWEEN v_today - 7 AND v_today - 1 AND c.signed_at IS NOT NULL AND (c.signed_at AT TIME ZONE 'Asia/Kathmandu')::date = b.date)
                                 / count(*) FILTER (WHERE b.date BETWEEN v_today - 7 AND v_today - 1)) END,
           CASE WHEN count(*) FILTER (WHERE b.date BETWEEN v_today - 14 AND v_today - 8) = 0 THEN NULL
                ELSE round(100.0 * count(*) FILTER (WHERE b.date BETWEEN v_today - 14 AND v_today - 8 AND c.signed_at IS NOT NULL AND (c.signed_at AT TIME ZONE 'Asia/Kathmandu')::date = b.date)
                                 / count(*) FILTER (WHERE b.date BETWEEN v_today - 14 AND v_today - 8)) END
      INTO v_cur, v_prev
      FROM public.consultations c JOIN public.bookings b ON b.id = c.booking_id
     WHERE c.org_id = public.get_user_org_id() AND b.branch_id = ANY (v_scope) AND b.date BETWEEN v_today - 14 AND v_today - 1
       AND v_dentist IS NOT NULL AND (b.dentist_id = v_dentist OR EXISTS (SELECT 1 FROM public.booking_dentists bd WHERE bd.booking_id = b.id AND bd.dentist_id = v_dentist));
    RETURN jsonb_build_object('kind', 'same_day_notes', 'value', v_cur, 'previous', v_prev);
  END IF;
  v_cur := public._home_agent_share(v_scope, now() - interval '7 days', now());
  v_prev := public._home_agent_share(v_scope, now() - interval '14 days', now() - interval '7 days');
  r := jsonb_build_object('kind', 'agent_share', 'value', v_cur, 'previous', v_prev);
  IF v_role IN ('admin', 'admin_viewer') AND p_branch IS NULL THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('branch_id', b.id, 'value', CASE WHEN COALESCE(t.active, 0) > 0 THEN round((t.active - t.needed) * 100.0 / t.active) END) ORDER BY b.name), '[]'::jsonb)
      INTO v_by FROM public.branches b LEFT JOIN public._home_share_by_branch(v_scope, now() - interval '7 days', now()) t ON t.branch_id = b.id WHERE b.id = ANY (v_scope);
    r := r || jsonb_build_object('by_branch', v_by);
  END IF;
  RETURN r;
END $$;

-- 5. Needs you ------------------------------------------------------------------------------------------------------------------------
-- One row per card, urgent first, then newest; notes to sign come last, oldest first. The badge on the screen = the row count. Who sees what (CMD-76 section 3):
--   staff         handoff (not clinical-for-a-practitioner), approval, exception, not_confirmed (one row per booking date), waiting_for_person (only while paused)
--   manager       handoff assigned to them or unrouted (no assignee and no practitioner), approval, exception, double_booking, waiting_for_person
--   practitioner  handoff (clinical, routed to their dentist profile), note_to_sign
--   admin / viewer  budget (warn or used up), waiting_for_person
CREATE FUNCTION public.home_needs_you(p_branch uuid DEFAULT NULL)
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
                              'expires_at', w.expires_at, 'patient_name', cu.full_name, 'patient_phone', cu.phone, 'playbook_id', w.playbook_id)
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
  ) x ORDER BY x.grp, x.urgent DESC, CASE WHEN x.grp = 1 THEN x.created_at END ASC, x.created_at DESC;
END $$;

-- 6. Today ----------------------------------------------------------------------------------------------------------------------------
-- view = front_desk | practitioner | manager | owner. Every view also carries the evening numbers the Empty boards use: seen_today (Completed), no_shows_today, tomorrow_total, tomorrow_confirmed.
-- "confirmed" = status Confirmed, In-Progress or Completed. Money (collected / expected) only for a role that may read money (not the practitioner).
CREATE FUNCTION public.home_today(p_branch uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id(); v_today date := public._home_today();
  v_dentist uuid := public.get_user_dentist_id(); v_mine boolean := (v_role = 'practitioner'); v_money boolean := public.can_read_money();
  r jsonb; v_booked numeric; v_cap numeric; v_unknown boolean; v_collected numeric; v_expected numeric; v_t0 timestamptz := (public._home_today()::timestamp AT TIME ZONE 'Asia/Kathmandu');
BEGIN
  r := jsonb_build_object(
    'seen_today',     (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status = 'Completed' AND (NOT v_mine OR public.is_my_booking(b.id))),
    'no_shows_today', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status = 'No Show' AND (NOT v_mine OR public.is_my_booking(b.id))),
    'tomorrow_total', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today + 1 AND b.status <> 'Cancelled' AND (NOT v_mine OR public.is_my_booking(b.id))),
    'tomorrow_confirmed', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today + 1 AND b.status IN ('Confirmed', 'In-Progress', 'Completed') AND (NOT v_mine OR public.is_my_booking(b.id))),
    'tomorrow_first', (SELECT min(b.start_time) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today + 1 AND b.status <> 'Cancelled' AND (NOT v_mine OR public.is_my_booking(b.id))));

  IF v_role = 'staff' THEN
    RETURN r || jsonb_build_object('view', 'front_desk', 'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('booking_id', b.id, 'branch_id', b.branch_id, 'customer_id', b.customer_id, 'time', b.start_time, 'patient', b.customer_name,
                         'treatment', COALESCE(b.treatment_name_snapshot, t.name), 'dentist', COALESCE(b.dentist_name_snapshot, d.name), 'chair', COALESCE(b.chair_name_snapshot, ch.name),
                         'status', b.status, 'not_confirmed_flag', EXISTS (SELECT 1 FROM public.booking_flags f WHERE f.booking_id = b.id AND f.kind = 'not_confirmed' AND f.cleared_at IS NULL))
                       ORDER BY b.start_time, b.customer_name)
        FROM public.bookings b LEFT JOIN public.treatments t ON t.id = b.treatment_id LEFT JOIN public.dentists d ON d.id = b.dentist_id LEFT JOIN public.chairs ch ON ch.id = b.chair_id
       WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled'), '[]'::jsonb));
  END IF;

  IF v_role = 'practitioner' THEN
    RETURN r || jsonb_build_object('view', 'practitioner', 'rows', public._home_my_rows(v_scope, v_today, 200, false));
  END IF;

  IF v_role = 'manager' THEN
    -- chairs in use: booked minutes of today's bookings / (active chairs x the branch's open minutes today); NULL when any branch in scope has no hours or no chairs
    SELECT COALESCE(sum(extract(epoch FROM (b.end_time - b.start_time)) / 60), 0) INTO v_booked FROM public.bookings b
     WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled';
    SELECT sum((SELECT count(*) FROM public.chairs c WHERE c.branch_id = br.id AND c.is_active) * extract(epoch FROM (br.close_time - br.open_time)) / 60),
           bool_or(br.open_time IS NULL OR br.close_time IS NULL OR br.close_time <= br.open_time)
      INTO v_cap, v_unknown FROM public.branches br WHERE br.id = ANY (v_scope);
    IF v_money THEN
      SELECT COALESCE(sum(p.amount), 0) INTO v_collected FROM public.payments p JOIN public.bookings b ON b.id = p.booking_id
       WHERE b.branch_id = ANY (v_scope) AND p.created_at >= v_t0 AND p.created_at < v_t0 + interval '1 day';
      SELECT COALESCE(sum(b.final_amount), 0) INTO v_expected FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled';
    END IF;
    RETURN r || jsonb_build_object('view', 'manager',
      'tiles', jsonb_build_object(
        'bookings', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled'),
        'confirmed', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status IN ('Confirmed', 'In-Progress', 'Completed')),
        'chairs_in_use_pct', CASE WHEN COALESCE(v_unknown, true) OR COALESCE(v_cap, 0) <= 0 THEN NULL ELSE round(v_booked * 100.0 / v_cap) END,
        'chairs', (SELECT count(*) FROM public.chairs c WHERE c.branch_id = ANY (v_scope) AND c.is_active),
        'not_confirmed', (SELECT count(*) FROM public.booking_flags f JOIN public.bookings b ON b.id = f.booking_id
                           WHERE f.org_id = v_org AND f.kind = 'not_confirmed' AND f.cleared_at IS NULL AND b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status IN ('Pending', 'Confirmed'))
      ) || CASE WHEN v_money THEN jsonb_build_object('collected', v_collected, 'expected', v_expected) ELSE '{}'::jsonb END,
      'staff', COALESCE((SELECT jsonb_agg(to_jsonb(x) - 'sort_name' ORDER BY x.sort_name) FROM (
          SELECT 'dentist'::text AS kind, d.id AS id, d.name AS name, d."position" AS role,
                 (SELECT count(*) FROM public.bookings bk WHERE bk.dentist_id = d.id AND bk.date = v_today AND bk.status <> 'Cancelled' AND bk.branch_id = ANY (v_scope)) AS bookings_today,
                 (SELECT ch.name FROM public.bookings bk JOIN public.chairs ch ON ch.id = bk.chair_id
                   WHERE bk.dentist_id = d.id AND bk.date = v_today AND bk.status <> 'Cancelled' ORDER BY bk.start_time LIMIT 1) AS chair,
                 (SELECT da.status::text FROM public.dentist_attendance da WHERE da.dentist_id = d.id AND da.date = v_today ORDER BY da.created_at DESC LIMIT 1) AS attendance_status,
                 (SELECT da.check_in_time FROM public.dentist_attendance da WHERE da.dentist_id = d.id AND da.date = v_today ORDER BY da.created_at DESC LIMIT 1) AS checked_in_at,
                 d.name AS sort_name
            FROM public.dentists d WHERE d.org_id = v_org AND d.branch_id = ANY (v_scope) AND d.is_active
          UNION ALL
          SELECT 'user', u.id, u.full_name, u.role::text, NULL::bigint, NULL::text,
                 (SELECT CASE WHEN a.check_out IS NULL THEN 'Checked in' ELSE 'Checked out' END FROM public.attendance a WHERE a.user_id = u.id AND a.date = v_today ORDER BY a.check_in DESC LIMIT 1),
                 (SELECT a.check_in FROM public.attendance a WHERE a.user_id = u.id AND a.date = v_today ORDER BY a.check_in DESC LIMIT 1),
                 u.full_name
            FROM public.users u
           WHERE u.org_id = v_org AND u.is_active IS NOT FALSE AND u.role IN ('staff', 'manager')
             AND (u.branch_id = ANY (v_scope) OR EXISTS (SELECT 1 FROM public.user_branches ub WHERE ub.user_id = u.id AND ub.branch_id = ANY (v_scope)))
        ) x), '[]'::jsonb));
  END IF;

  -- owner (admin / admin_viewer): one row per branch in scope, and "My patients" when the owner carries a dentist profile
  r := r || jsonb_build_object('view', 'owner', 'branches', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('branch_id', br.id, 'name', br.name,
        'bookings', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = br.id AND b.date = v_today AND b.status <> 'Cancelled'),
        'confirmed', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = br.id AND b.date = v_today AND b.status IN ('Confirmed', 'In-Progress', 'Completed')),
        'agent_share', CASE WHEN COALESCE(t.active, 0) > 0 THEN round((t.active - t.needed) * 100.0 / t.active) END)
        || CASE WHEN v_money THEN jsonb_build_object('collected', (SELECT COALESCE(sum(p.amount), 0) FROM public.payments p JOIN public.bookings b ON b.id = p.booking_id
                                                                  WHERE b.branch_id = br.id AND p.created_at >= v_t0 AND p.created_at < v_t0 + interval '1 day')) ELSE '{}'::jsonb END
        ORDER BY br.name)
      FROM public.branches br LEFT JOIN public._home_share_by_branch(v_scope, now() - interval '7 days', now()) t ON t.branch_id = br.id WHERE br.id = ANY (v_scope)), '[]'::jsonb));
  IF v_dentist IS NOT NULL THEN
    r := r || jsonb_build_object('my_patients', jsonb_build_object(
      'total', (SELECT count(*) FROM public.bookings b WHERE b.branch_id = ANY (v_scope) AND b.date = v_today AND b.status <> 'Cancelled' AND public.is_my_booking(b.id)),
      'rows', public._home_my_rows(v_scope, v_today, 4, true)));
  END IF;
  RETURN r;
END $$;

-- 7. Done by agents --------------------------------------------------------------------------------------------------------------------
-- Raw action_log rows (actor_kind agent or rule, ok), newest first, at most 50: the screen writes the sentences. since = the later of the person's last Home view and 6:00 pm yesterday.
-- p_since: the previous view as home_mark_seen returned it (Home calls home_mark_seen on open, which moves the stored time to now, so it passes what that call returned).
-- undo_available follows act_undo: not undone, not expired, and the caller's role may undo it (staff / manager / admin; a settings 'restore' needs admin, or manager when min_role says so).
CREATE FUNCTION public.home_done_by_agents(p_branch uuid DEFAULT NULL, p_since timestamptz DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id();
  v_six timestamptz := ((((now() AT TIME ZONE 'Asia/Kathmandu')::date - 1)::timestamp + time '18:00') AT TIME ZONE 'Asia/Kathmandu'); v_seen timestamptz; v_since timestamptz;
BEGIN
  IF p_since IS NULL THEN SELECT h.seen_at INTO v_seen FROM public.home_seen h WHERE h.user_id = auth.uid(); ELSE v_seen := p_since; END IF;
  v_since := greatest(COALESCE(v_seen, '-infinity'::timestamptz), v_six);
  RETURN jsonb_build_object('since', v_since, 'rows', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('action_id', a.id, 'action', a.action, 'actor_kind', a.actor_kind, 'actor_agent', a.actor_agent, 'created_at', a.created_at, 'branch_id', a.branch_id,
        'target_table', a.target_table, 'target_id', a.target_id, 'inputs', a.inputs, 'result', a.result,
        'undo_available', (a.undo IS NOT NULL AND a.undone_by_action IS NULL AND (a.undo ->> 'expires_at')::timestamptz > now()
           AND CASE v_role WHEN 'admin' THEN true
                           WHEN 'manager' THEN (a.undo ->> 'kind') IS DISTINCT FROM 'restore' OR (a.undo ->> 'min_role') = 'manager'
                           WHEN 'staff' THEN (a.undo ->> 'kind') IS DISTINCT FROM 'restore'
                           ELSE false END)) ORDER BY a.created_at DESC)
      FROM (SELECT l.* FROM public.action_log l
             WHERE l.org_id = v_org AND l.actor_kind IN ('agent', 'rule') AND l.ok AND l.created_at >= v_since AND l.branch_id = ANY (v_scope)
               AND (v_role <> 'practitioner' OR (l.target_table = 'bookings' AND l.target_id IS NOT NULL AND public.is_my_booking(l.target_id)))
             ORDER BY l.created_at DESC LIMIT 50) a), '[]'::jsonb));
END $$;

-- 8. the paused banner ------------------------------------------------------------------------------------------------------------------
-- paused: NULL | AI_OFF | NO_BUDGET | BUDGET_USED_UP; since: when it began where that can be derived. budget (spent, amount, pct, month, state): the owner only; a manager gets the reason, never the amounts.
-- DEFINER because the AI switch and the budget are not readable by RLS; the caller's scope and role are checked first.
CREATE FUNCTION public.home_agents_status(p_branch uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_scope uuid[] := public._home_scope(p_branch); v_org uuid := public.get_user_org_id(); v_pause jsonb := public._home_pause(public.get_user_org_id()); v_bud jsonb := public._home_budget(public.get_user_org_id());
BEGIN
  RETURN jsonb_build_object('paused', v_pause -> 'paused', 'since', v_pause -> 'since')
         || CASE WHEN v_bud IS NOT NULL THEN jsonb_build_object('budget', v_bud - 'top_spenders') ELSE '{}'::jsonb END;
END $$;

-- 9. the one write: remember that Home was opened, return the previous time (NULL the first time) --------------------------------------------
CREATE FUNCTION public.home_mark_seen() RETURNS timestamptz LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_prev timestamptz; v_org uuid; v_uid uuid := auth.uid();
BEGIN
  SELECT u.org_id INTO v_org FROM public.users u WHERE u.id = v_uid AND u.is_active IS NOT FALSE;
  IF v_uid IS NULL OR v_org IS NULL THEN RAISE EXCEPTION 'home: signed-in staff only' USING ERRCODE = '42501'; END IF;
  SELECT h.seen_at INTO v_prev FROM public.home_seen h WHERE h.user_id = v_uid;
  INSERT INTO public.home_seen (user_id, org_id, seen_at) VALUES (v_uid, v_org, now())
    ON CONFLICT (user_id) DO UPDATE SET seen_at = now(), org_id = EXCLUDED.org_id;
  RETURN v_prev;
END $$;

-- 10. grants: authenticated only, nothing for anon / PUBLIC ----------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public._home_today(), public._home_scope(uuid), public._home_share_by_branch(uuid[], timestamptz, timestamptz), public._home_agent_share(uuid[], timestamptz, timestamptz), public._home_budget(uuid), public._home_pause(uuid),
  public._home_my_rows(uuid[], date, int, boolean), public.home_counts(uuid), public.home_number(uuid), public.home_needs_you(uuid), public.home_today(uuid),
  public.home_done_by_agents(uuid, timestamptz), public.home_agents_status(uuid), public.home_mark_seen() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._home_today(), public._home_scope(uuid), public._home_share_by_branch(uuid[], timestamptz, timestamptz), public._home_agent_share(uuid[], timestamptz, timestamptz), public._home_budget(uuid), public._home_pause(uuid),
  public._home_my_rows(uuid[], date, int, boolean), public.home_counts(uuid), public.home_number(uuid), public.home_needs_you(uuid), public.home_today(uuid),
  public.home_done_by_agents(uuid, timestamptz), public.home_agents_status(uuid), public.home_mark_seen() TO authenticated;

INSERT INTO public.schema_migrations (version, name) VALUES ('025', 'home-data') ON CONFLICT DO NOTHING;

COMMIT;
