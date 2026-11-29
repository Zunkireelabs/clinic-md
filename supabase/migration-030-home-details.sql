-- migration-030-home-details (CMD-181): two extra payload keys for Home, nothing else. Brief: docs/briefs/CMD-181-home-details-sql.md. Needs 025 (and 013 for patient_channels).
--   home_needs_you: each agent draft gets payload.why = {last_visit, has_upcoming, channel, consent}, the facts behind the board's "Why:" line (NULL when the draft has no patient).
--   home_today:     the manager tiles get open_time / close_time (one branch in scope, real hours), for "3 chairs, 9:00 to 6:00".
-- Same signatures and grants as 025 (CREATE OR REPLACE keeps them); both stay SECURITY INVOKER, so RLS still decides what the caller reads and every query scopes org / branch itself.
-- Rollback: migration-030-rollback.sql puts the 025 bodies back. Run as postgres, local first. Not in prod.

BEGIN;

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
  ) x ORDER BY x.grp, x.urgent DESC, CASE WHEN x.grp = 1 THEN x.created_at END ASC, x.created_at DESC;
END $$;

CREATE OR REPLACE FUNCTION public.home_today(p_branch uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = public AS $$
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
        -- CMD-181: the branch's opening hours, only when one branch is in scope and its hours are real (close after open); else NULL (the screen leaves them out)
        'open_time', (SELECT br.open_time FROM public.branches br WHERE br.id = v_scope[1] AND cardinality(v_scope) = 1 AND br.close_time > br.open_time),
        'close_time', (SELECT br.close_time FROM public.branches br WHERE br.id = v_scope[1] AND cardinality(v_scope) = 1 AND br.close_time > br.open_time),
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

INSERT INTO public.schema_migrations (version, name) VALUES ('030', 'home-details') ON CONFLICT DO NOTHING;

COMMIT;
