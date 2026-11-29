-- migration-035-team-leave (CMD-191): every leave write as an action, and the reads the Team > Leave screens need. Needs 028 (leave_request, team_rules, the no-overlap
-- trigger, team_day), 012 (the action layer), 025 (_home_scope, _home_today), 011 (get_user_dentist_id). Independent of 029-034. NOT applied to production.
--
-- Writes (SECURITY DEFINER, one action_log row each, target leave_request, none undoable):
--   act_leave_request(kind, from, to, part, note)             the caller's own leave, pending. Not admin_viewer. The owner records their own leave with act_leave_add.
--   act_leave_add(user_id, dentist_id, kind, from, to, part, note)   manager (their branches) or owner; approved at once, source 'manager'.
--   act_leave_approve(leave_id)                               manager or owner: pending -> approved
--   act_leave_decline(leave_id, reason)                       manager or owner: pending -> declined, reason required
--   act_leave_cancel(leave_id)                                the requester (own PENDING leave), or a manager / owner (pending, or approved and not yet ended)
-- Who may decide on whom: a manager may act on staff and practitioners of their branches, never on a manager, an owner or themselves; the owner may act on anyone. The
-- target's role is the login's role (a practitioner with a login counts as that login). admin_viewer, agents and service callers are refused (FORBIDDEN).
-- Errors: FORBIDDEN, INVALID_INPUT, PERSON_NOT_FOUND, LEAVE_NOT_FOUND, LEAVE_OVERLAP (also when approving into an overlap: the request stays pending), ALREADY_DECIDED, NOT_CANCELLABLE.
-- Days = calendar days, 0.5 for a half day (shortcut: weekly days off are counted; upgrade when the schedule (034) is the source). No balance check: a request over the balance is
-- allowed and the reads show it as a negative "left".
--
-- Reads (SECURITY DEFINER, STABLE, scope inside, authenticated only):
--   leave_list(p_branch, p_mine)      manager / owner / viewer: pending + today and upcoming approved in their branches. Everyone else: their own rows. p_mine = true: the caller's
--                                     own rows of the current leave year, any status (My work).
--   leave_bookings(p_leave)           the booked patients of a practitioner's leave days (manager / owner / viewer in scope only)
--   leave_booked_count(from, to, dentist)  live bookings of a practitioner on those days (own, or a person in the caller's scope)
--   leave_balances(p_branch, p_date)  annual / sick left, unpaid taken, per person, for the leave year of p_date (default today). Approved leave only.
-- The leave year comes from team_rules (default 18 annual, 12 sick, from 17 July = 1 Shrawan), Gregorian label "2026/27".

BEGIN;

-- 1. helpers (not callable by API roles) -----------------------------------------------------------------------------------------------------------------------
-- the leave year that contains p_date, with the clinic's allowances
CREATE FUNCTION public._leave_year(p_org uuid, p_date date)
RETURNS TABLE (ys date, ye date, label text, annual integer, sick integer)
LANGUAGE sql STABLE SET search_path = public AS $$
  WITH r AS (SELECT COALESCE(t.year_start_month, 7) AS m, COALESCE(t.year_start_day, 17) AS d, COALESCE(t.annual_days, 18) AS a, COALESCE(t.sick_days, 12) AS s
               FROM (SELECT 1) x LEFT JOIN public.team_rules t ON t.org_id = p_org),
       c AS (SELECT CASE WHEN make_date(extract(year FROM p_date)::int, r.m, r.d) > p_date
                         THEN make_date(extract(year FROM p_date)::int - 1, r.m, r.d) ELSE make_date(extract(year FROM p_date)::int, r.m, r.d) END AS ys, r.a, r.s FROM r)
  SELECT c.ys, (c.ys + interval '1 year')::date - 1, to_char(c.ys, 'YYYY') || '/' || to_char((c.ys + interval '1 year')::date - 1, 'YY'), c.a, c.s FROM c
$$;

-- days of a leave inside [ys, ye]: a half day is 0.5 on its one date, otherwise calendar days
-- shortcut: calendar days are counted, weekly days off included; upgrade to count only scheduled days via _team_shifts once 034 (CMD-185) lands
CREATE FUNCTION public._leave_days(p_from date, p_to date, p_part text, p_ys date, p_ye date) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT CASE WHEN p_part <> 'full' THEN (CASE WHEN p_from BETWEEN p_ys AND p_ye THEN 0.5 ELSE 0 END)
              ELSE greatest(0, least(p_to, p_ye) - greatest(p_from, p_ys) + 1)::numeric END
$$;

-- approved days of one kind this person used inside the year
CREATE FUNCTION public._leave_used(p_user uuid, p_dentist uuid, p_kind text, p_ys date, p_ye date) RETURNS numeric
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT COALESCE(sum(public._leave_days(l.from_date, l.to_date, l.part, p_ys, p_ye)), 0)
    FROM public.leave_request l
   WHERE l.status = 'approved' AND l.kind = p_kind AND COALESCE(l.user_id, l.dentist_id) = COALESCE(p_user, p_dentist)
     AND l.from_date <= p_ye AND l.to_date >= p_ys
$$;

-- the role a person acts under: a user's own role; a practitioner's linked login's role (none = 'practitioner')
CREATE FUNCTION public._leave_target_role(p_user uuid, p_dentist uuid) RETURNS text
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT CASE WHEN p_user IS NOT NULL THEN (SELECT u.role::text FROM public.users u WHERE u.id = p_user)
              ELSE COALESCE((SELECT u.role::text FROM public.users u WHERE u.dentist_id = p_dentist ORDER BY u.created_at LIMIT 1), 'practitioner') END
$$;

-- is the caller the person? (a login by user_id; a practitioner login by the dentist it is linked to)
CREATE FUNCTION public._leave_is_self(p_caller uuid, p_user uuid, p_dentist uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT COALESCE(p_caller IS NOT NULL AND ((p_user IS NOT NULL AND p_user = p_caller)
      OR (p_dentist IS NOT NULL AND EXISTS (SELECT 1 FROM public.users u WHERE u.id = p_caller AND u.dentist_id = p_dentist))), false)
$$;

-- the decide-on-whom table: owner anyone; manager anyone but a manager, an owner, a viewer or themselves
CREATE FUNCTION public._leave_may_manage(p_role text, p_caller uuid, p_user uuid, p_dentist uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT CASE WHEN p_role = 'admin' THEN true
              WHEN p_role = 'manager' THEN NOT public._leave_is_self(p_caller, p_user, p_dentist)
                                           AND public._leave_target_role(p_user, p_dentist) NOT IN ('manager', 'admin', 'admin_viewer')
              ELSE false END
$$;

-- shared input check: NULL = fine, else the message
CREATE FUNCTION public._leave_check_input(p_kind text, p_from date, p_to date, p_part text, p_note text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT CASE
    WHEN p_kind IS NULL OR p_kind NOT IN ('annual', 'sick', 'unpaid', 'other') THEN 'kind must be annual, sick, unpaid or other.'
    WHEN p_part IS NULL OR p_part NOT IN ('full', 'morning', 'afternoon') THEN 'part must be full, morning or afternoon.'
    WHEN p_from IS NULL OR p_to IS NULL THEN 'From and to dates are required.'
    WHEN p_to < p_from THEN 'The last day cannot be before the first day.'
    WHEN p_part <> 'full' AND p_from <> p_to THEN 'A half day is one date.'
    WHEN p_to - p_from > 365 THEN 'Leave can be at most 366 days.'
    WHEN p_note IS NOT NULL AND length(p_note) > 500 THEN 'The note can be at most 500 characters.'
    ELSE NULL END
$$;

-- 2. act_leave_request ------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_leave_request(p_kind text, p_from date, p_to date, p_part text DEFAULT 'full', p_note text DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; v_me uuid; v_dentist uuid; v_branch uuid; v_id uuid := gen_random_uuid(); v_err text; v_code text; v_msg text; v_pu uuid; v_pd uuid;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_me := (ctx ->> 'user_id')::uuid;
  v_inputs := jsonb_build_object('kind', p_kind, 'from', p_from, 'to', p_to, 'part', p_part, 'note', p_note) || public._act_ctx_inputs(p_ctx, ctx);
  IF ctx ->> 'kind' <> 'person' OR ctx ->> 'role' IN ('admin', 'admin_viewer') THEN
    RETURN public._act_finish(ctx, 'leave.request', c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Owners record their own leave with Add leave. This account cannot request leave.', NULL, NULL, 'leave_request');
  END IF;
  v_err := public._leave_check_input(p_kind, p_from, p_to, p_part, p_note);
  IF v_err IS NULL AND p_from < public._home_today() THEN v_err := 'A request cannot start in the past. Ask your manager to add it.'; END IF;
  IF v_err IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'leave.request', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', v_err, NULL, NULL, 'leave_request');
  END IF;

  SELECT u.dentist_id, u.branch_id INTO v_dentist, v_branch FROM public.users u WHERE u.id = v_me;
  IF v_dentist IS NOT NULL THEN
    SELECT d.branch_id INTO v_branch FROM public.dentists d WHERE d.id = v_dentist AND d.org_id = c_org AND d.is_active;
    v_pd := v_dentist;
  ELSE
    v_pu := v_me;
  END IF;
  IF v_branch IS NULL THEN
    RETURN public._act_finish(ctx, 'leave.request', c_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Your account is not linked to a branch.', NULL, NULL, 'leave_request');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(COALESCE(v_pu, v_pd)::text, 28));
  IF EXISTS (SELECT 1 FROM public.leave_request l WHERE COALESCE(l.user_id, l.dentist_id) = COALESCE(v_pu, v_pd) AND l.status IN ('pending', 'approved')
                AND l.from_date <= p_to AND l.to_date >= p_from) THEN
    RETURN public._act_finish(ctx, 'leave.request', c_org, v_branch, v_inputs, false, NULL, 'LEAVE_OVERLAP', 'You already have leave or a request on those days.', NULL, NULL, 'leave_request');
  END IF;
  BEGIN
    INSERT INTO public.leave_request (id, org_id, branch_id, user_id, dentist_id, kind, from_date, to_date, part, note, status, source, requested_by)
    VALUES (v_id, c_org, v_branch, v_pu, v_pd, p_kind, p_from, p_to, p_part, NULLIF(btrim(p_note), ''), 'pending', 'request', v_me);
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    IF v_code = '23P01' THEN v_code := 'LEAVE_OVERLAP'; END IF;
    RETURN public._act_finish(ctx, 'leave.request', c_org, v_branch, v_inputs, false, NULL, v_code, v_msg, NULL, NULL, 'leave_request');
  END;
  RETURN public._act_finish(ctx, 'leave.request', c_org, v_branch, v_inputs, true, jsonb_build_object('leave_id', v_id, 'status', 'pending'), NULL, NULL, v_id, NULL, 'leave_request');
END $$;

-- 3. act_leave_add ----------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_leave_add(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_kind text DEFAULT 'other', p_from date DEFAULT NULL, p_to date DEFAULT NULL,
                                     p_part text DEFAULT 'full', p_note text DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; v_me uuid; v_role text; v_org uuid; v_branch uuid; v_found boolean := false; v_ud uuid; v_id uuid := gen_random_uuid(); v_err text; v_code text; v_msg text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_me := (ctx ->> 'user_id')::uuid; v_role := ctx ->> 'role';
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'kind', p_kind, 'from', p_from, 'to', p_to, 'part', p_part, 'note', p_note) || public._act_ctx_inputs(p_ctx, ctx);
  IF ctx ->> 'kind' <> 'person' OR v_role NOT IN ('manager', 'admin') THEN
    RETURN public._act_finish(ctx, 'leave.add', c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can add leave for someone.', NULL, NULL, 'leave_request');
  END IF;
  IF (p_user_id IS NULL) = (p_dentist_id IS NULL) THEN
    RETURN public._act_finish(ctx, 'leave.add', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'Give exactly one of user_id and dentist_id.', NULL, NULL, 'leave_request');
  END IF;
  v_err := public._leave_check_input(p_kind, p_from, p_to, p_part, p_note);
  IF v_err IS NULL AND p_from < public._home_today() - 31 THEN v_err := 'Leave can be added up to 31 days back.'; END IF;
  IF v_err IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'leave.add', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', v_err, NULL, NULL, 'leave_request');
  END IF;

  IF p_dentist_id IS NOT NULL THEN
    SELECT d.org_id, d.branch_id, true INTO v_org, v_branch, v_found FROM public.dentists d WHERE d.id = p_dentist_id AND d.is_active;
  ELSE
    SELECT u.org_id, u.branch_id, u.dentist_id, true INTO v_org, v_branch, v_ud, v_found FROM public.users u WHERE u.id = p_user_id AND u.is_active IS NOT FALSE;
    IF v_found AND v_ud IS NOT NULL THEN
      RETURN public._act_finish(ctx, 'leave.add', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'This person is a practitioner: use dentist_id.', NULL, NULL, 'leave_request');
    END IF;
  END IF;
  IF NOT COALESCE(v_found, false) OR v_branch IS NULL OR NOT public._act_in_scope(ctx, v_org, v_branch) THEN
    RETURN public._act_finish(ctx, 'leave.add', c_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Person not found.', NULL, NULL, 'leave_request');
  END IF;
  IF NOT public._leave_may_manage(v_role, v_me, p_user_id, p_dentist_id) THEN
    RETURN public._act_finish(ctx, 'leave.add', v_org, v_branch, v_inputs, false, NULL, 'FORBIDDEN', 'Only the owner can add leave for a manager, an owner, or yourself.', NULL, NULL, 'leave_request');
  END IF;

  BEGIN
    INSERT INTO public.leave_request (id, org_id, branch_id, user_id, dentist_id, kind, from_date, to_date, part, note, status, source, requested_by, decided_by, decided_at)
    VALUES (v_id, v_org, v_branch, p_user_id, p_dentist_id, p_kind, p_from, p_to, p_part, NULLIF(btrim(p_note), ''), 'approved', 'manager', v_me, v_me, now());
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    IF v_code = '23P01' THEN v_code := 'LEAVE_OVERLAP'; END IF;
    RETURN public._act_finish(ctx, 'leave.add', v_org, v_branch, v_inputs, false, NULL, v_code, v_msg, NULL, NULL, 'leave_request');
  END;
  RETURN public._act_finish(ctx, 'leave.add', v_org, v_branch, v_inputs, true, jsonb_build_object('leave_id', v_id, 'status', 'approved'), NULL, NULL, v_id, NULL, 'leave_request');
END $$;

-- 4. act_leave_approve / act_leave_decline: one body, two entry points -----------------------------------------------------------------------------------
CREATE FUNCTION public._leave_decide(p_ctx jsonb, p_action text, p_id uuid, p_approve boolean, p_reason text, p_raw jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb := p_ctx; v_inputs jsonb; c_org uuid := (p_ctx ->> 'org_id')::uuid; v_me uuid := (p_ctx ->> 'user_id')::uuid; v_role text := p_ctx ->> 'role'; l public.leave_request; v_code text; v_msg text;
  v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
  v_inputs := jsonb_build_object('leave_id', p_id) || CASE WHEN NOT p_approve THEN jsonb_build_object('reason', p_reason) ELSE '{}'::jsonb END || public._act_ctx_inputs(p_raw, ctx);
  IF ctx ->> 'kind' <> 'person' OR v_role NOT IN ('manager', 'admin') THEN
    RETURN public._act_finish(ctx, p_action, c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can decide leave.', p_id, NULL, 'leave_request');
  END IF;
  SELECT * INTO l FROM public.leave_request WHERE id = p_id FOR UPDATE;
  IF l.id IS NULL OR l.org_id IS DISTINCT FROM c_org OR NOT public._act_in_scope(ctx, l.org_id, l.branch_id) THEN
    RETURN public._act_finish(ctx, p_action, c_org, NULL, v_inputs, false, NULL, 'LEAVE_NOT_FOUND', 'Leave request not found.', p_id, NULL, 'leave_request');
  END IF;
  IF NOT public._leave_may_manage(v_role, v_me, l.user_id, l.dentist_id) THEN
    RETURN public._act_finish(ctx, p_action, c_org, l.branch_id, v_inputs, false, NULL, 'FORBIDDEN', 'Only the owner can decide leave for a manager, an owner, or yourself.', p_id, NULL, 'leave_request');
  END IF;
  IF l.status <> 'pending' THEN
    RETURN public._act_finish(ctx, p_action, c_org, l.branch_id, v_inputs, false, NULL, 'ALREADY_DECIDED', 'This request is already ' || l.status || '.', p_id, NULL, 'leave_request');
  END IF;
  IF NOT p_approve AND (v_reason IS NULL OR length(v_reason) > 500) THEN
    RETURN public._act_finish(ctx, p_action, c_org, l.branch_id, v_inputs, false, NULL, 'INVALID_INPUT', 'Give a reason, up to 500 characters.', p_id, NULL, 'leave_request');
  END IF;
  BEGIN
    UPDATE public.leave_request SET status = CASE WHEN p_approve THEN 'approved' ELSE 'declined' END, decided_by = v_me, decided_at = now(),
                                    decline_reason = CASE WHEN p_approve THEN NULL ELSE v_reason END
     WHERE id = p_id;
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    IF v_code = '23P01' THEN v_code := 'LEAVE_OVERLAP'; v_msg := 'This person already has approved leave on those days.'; END IF;
    RETURN public._act_finish(ctx, p_action, c_org, l.branch_id, v_inputs, false, NULL, v_code, v_msg, p_id, NULL, 'leave_request');
  END;
  RETURN public._act_finish(ctx, p_action, c_org, l.branch_id, v_inputs, true, jsonb_build_object('leave_id', p_id, 'status', CASE WHEN p_approve THEN 'approved' ELSE 'declined' END), NULL, NULL, p_id, NULL, 'leave_request');
END $$;

CREATE FUNCTION public.act_leave_approve(p_leave uuid, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb := public._act_resolve(p_ctx);
BEGIN
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  RETURN public._leave_decide(ctx, 'leave.approve', p_leave, true, NULL, p_ctx);
END $$;

CREATE FUNCTION public.act_leave_decline(p_leave uuid, p_reason text, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb := public._act_resolve(p_ctx);
BEGIN
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  RETURN public._leave_decide(ctx, 'leave.decline', p_leave, false, p_reason, p_ctx);
END $$;

-- 5. act_leave_cancel -------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_leave_cancel(p_leave uuid, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; v_me uuid; v_role text; l public.leave_request; v_self boolean;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_me := (ctx ->> 'user_id')::uuid; v_role := ctx ->> 'role';
  v_inputs := jsonb_build_object('leave_id', p_leave) || public._act_ctx_inputs(p_ctx, ctx);
  IF ctx ->> 'kind' <> 'person' OR v_role = 'admin_viewer' THEN
    RETURN public._act_finish(ctx, 'leave.cancel', c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'This account cannot cancel leave.', p_leave, NULL, 'leave_request');
  END IF;
  SELECT * INTO l FROM public.leave_request WHERE id = p_leave FOR UPDATE;
  IF l.id IS NULL OR l.org_id IS DISTINCT FROM c_org THEN
    RETURN public._act_finish(ctx, 'leave.cancel', c_org, NULL, v_inputs, false, NULL, 'LEAVE_NOT_FOUND', 'Leave request not found.', p_leave, NULL, 'leave_request');
  END IF;
  v_self := public._leave_is_self(v_me, l.user_id, l.dentist_id);
  IF NOT v_self AND NOT public._act_in_scope(ctx, l.org_id, l.branch_id) THEN
    RETURN public._act_finish(ctx, 'leave.cancel', c_org, NULL, v_inputs, false, NULL, 'LEAVE_NOT_FOUND', 'Leave request not found.', p_leave, NULL, 'leave_request');
  END IF;
  IF v_self AND v_role <> 'admin' THEN
    -- the requester takes back their own pending request; nothing else of their own
    IF l.status <> 'pending' THEN
      RETURN public._act_finish(ctx, 'leave.cancel', c_org, l.branch_id, v_inputs, false, NULL, 'NOT_CANCELLABLE', 'Only a pending request can be taken back. Ask your manager to cancel approved leave.', p_leave, NULL, 'leave_request');
    END IF;
  ELSIF NOT public._leave_may_manage(v_role, v_me, l.user_id, l.dentist_id) THEN
    RETURN public._act_finish(ctx, 'leave.cancel', c_org, l.branch_id, v_inputs, false, NULL, 'FORBIDDEN', 'You cannot cancel this leave.', p_leave, NULL, 'leave_request');
  ELSIF NOT (l.status = 'pending' OR (l.status = 'approved' AND l.to_date >= public._home_today())) THEN
    RETURN public._act_finish(ctx, 'leave.cancel', c_org, l.branch_id, v_inputs, false, NULL, 'NOT_CANCELLABLE', 'Only pending leave, or approved leave that has not ended, can be cancelled.', p_leave, NULL, 'leave_request');
  END IF;
  -- the owner's own approved leave: same rule as managers' targets (not yet ended)
  IF l.status NOT IN ('pending', 'approved') OR (l.status = 'approved' AND l.to_date < public._home_today()) THEN
    RETURN public._act_finish(ctx, 'leave.cancel', c_org, l.branch_id, v_inputs, false, NULL, 'NOT_CANCELLABLE', 'Only pending leave, or approved leave that has not ended, can be cancelled.', p_leave, NULL, 'leave_request');
  END IF;
  -- lr_decision (028) wants decided_by / decided_at empty on a cancelled row; the action log keeps who approved it
  UPDATE public.leave_request SET status = 'cancelled', decided_by = NULL, decided_at = NULL, decline_reason = NULL WHERE id = p_leave;
  RETURN public._act_finish(ctx, 'leave.cancel', c_org, l.branch_id, v_inputs, true, jsonb_build_object('leave_id', p_leave, 'status', 'cancelled', 'was', l.status), NULL, NULL, p_leave, NULL, 'leave_request');
END $$;

-- 6. reads ------------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.leave_list(p_branch uuid DEFAULT NULL, p_mine boolean DEFAULT false)
RETURNS TABLE (leave_id uuid, person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, kind text, from_date date, to_date date, part text, days numeric,
               note text, status text, source text, requested_at timestamptz, decided_by_name text, decided_at timestamptz, decline_reason text, patients_booked integer,
               allowance integer, left_after numeric, mine boolean, can_decide boolean, can_cancel boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id();
  v_me uuid := auth.uid(); v_today date := public._home_today();
  v_wide boolean := public.get_user_role()::text IN ('manager', 'admin', 'admin_viewer') AND NOT COALESCE(p_mine, false);
  v_ys date; v_ye date;
BEGIN
  SELECT y.ys, y.ye INTO v_ys, v_ye FROM public._leave_year(v_org, v_today) y;
  RETURN QUERY
  WITH lr AS (
    SELECT l.*, COALESCE(u.full_name, d.name) AS nm,
           public._leave_target_role(l.user_id, l.dentist_id) AS rl,
           public._leave_is_self(v_me, l.user_id, l.dentist_id) AS me
      FROM public.leave_request l
      LEFT JOIN public.users u ON u.id = l.user_id
      LEFT JOIN public.dentists d ON d.id = l.dentist_id
     WHERE l.org_id = v_org
       AND CASE WHEN v_wide THEN l.branch_id = ANY (v_scope) AND (l.status = 'pending' OR (l.status = 'approved' AND l.to_date >= v_today))
                ELSE public._leave_is_self(v_me, l.user_id, l.dentist_id) AND l.to_date >= v_ys END)
  SELECT r.id, CASE WHEN r.user_id IS NOT NULL THEN 'user' ELSE 'dentist' END, r.user_id, r.dentist_id, r.nm, r.rl, r.branch_id, r.kind, r.from_date, r.to_date, r.part,
         public._leave_days(r.from_date, r.to_date, r.part, '0001-01-01', '9999-12-31'),
         CASE WHEN v_wide OR r.me THEN r.note END, r.status, r.source, r.created_at,
         (SELECT x.full_name FROM public.users x WHERE x.id = r.decided_by), r.decided_at, r.decline_reason,
         CASE WHEN r.dentist_id IS NULL THEN 0 ELSE (SELECT count(*)::int FROM public.bookings b WHERE b.dentist_id = r.dentist_id AND b.date BETWEEN r.from_date AND r.to_date
                                                       AND b.status::text IN ('Pending', 'Confirmed', 'In-Progress')) END,
         CASE r.kind WHEN 'annual' THEN y.annual WHEN 'sick' THEN y.sick END,
         CASE WHEN r.kind IN ('annual', 'sick') THEN (CASE r.kind WHEN 'annual' THEN y.annual ELSE y.sick END)
                 - public._leave_used(r.user_id, r.dentist_id, r.kind, y.ys, y.ye)
                 - CASE WHEN r.status = 'pending' THEN public._leave_days(r.from_date, r.to_date, r.part, y.ys, y.ye) ELSE 0 END END,
         r.me,
         (r.status = 'pending' AND v_role IN ('manager', 'admin') AND public._leave_may_manage(v_role, v_me, r.user_id, r.dentist_id)),
         ((r.status = 'pending' AND r.me AND v_role <> 'admin_viewer')
           OR (v_role IN ('manager', 'admin') AND public._leave_may_manage(v_role, v_me, r.user_id, r.dentist_id)
               AND (r.status = 'pending' OR (r.status = 'approved' AND r.to_date >= v_today))))
    FROM lr r, LATERAL public._leave_year(v_org, r.from_date) y
   ORDER BY (r.status = 'pending') DESC, r.from_date, r.nm;
END $$;

CREATE FUNCTION public.leave_bookings(p_leave uuid)
RETURNS TABLE (booking_id uuid, booking_date date, start_time time, patient text, treatment text, status text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id(); l public.leave_request;
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role IS NULL THEN RAISE EXCEPTION 'leave: signed-in staff only' USING ERRCODE = '42501'; END IF;
  SELECT * INTO l FROM public.leave_request x WHERE x.id = p_leave AND x.org_id = v_org;
  IF l.id IS NULL OR l.dentist_id IS NULL OR v_role NOT IN ('manager', 'admin', 'admin_viewer')
     OR NOT (l.branch_id = ANY (public._home_scope(NULL))) THEN
    RETURN;
  END IF;
  RETURN QUERY
  SELECT b.id, b.date, b.start_time, b.customer_name, COALESCE(b.treatment_name_snapshot, t.name), b.status::text
    FROM public.bookings b LEFT JOIN public.treatments t ON t.id = b.treatment_id
   WHERE b.dentist_id = l.dentist_id AND b.date BETWEEN l.from_date AND l.to_date AND b.status::text IN ('Pending', 'Confirmed', 'In-Progress')
   ORDER BY b.date, b.start_time;
END $$;

CREATE FUNCTION public.leave_balances(p_branch uuid DEFAULT NULL, p_date date DEFAULT NULL)
RETURNS TABLE (person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, annual_total integer, annual_left numeric, sick_total integer, sick_left numeric,
               unpaid_taken numeric, year_label text, year_start date, year_end date)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch); v_org uuid := public.get_user_org_id(); v_me uuid := auth.uid();
  v_wide boolean := public.get_user_role()::text IN ('manager', 'admin', 'admin_viewer');
BEGIN
  RETURN QUERY
  WITH y AS (SELECT * FROM public._leave_year(v_org, COALESCE(p_date, public._home_today()))),
  people AS (
    SELECT 'user'::text AS kind, u.id AS uid, NULL::uuid AS did, u.full_name AS nm, u.role::text AS rl, u.branch_id AS bid
      FROM public.users u WHERE u.org_id = v_org AND u.is_active IS NOT FALSE AND u.dentist_id IS NULL AND u.role::text <> 'admin_viewer'
    UNION ALL
    SELECT 'dentist', NULL::uuid, d.id, d.name, public._leave_target_role(NULL, d.id), d.branch_id FROM public.dentists d WHERE d.org_id = v_org AND d.is_active)
  SELECT p.kind, p.uid, p.did, p.nm, p.rl, p.bid, y.annual, y.annual - public._leave_used(p.uid, p.did, 'annual', y.ys, y.ye), y.sick, y.sick - public._leave_used(p.uid, p.did, 'sick', y.ys, y.ye),
         public._leave_used(p.uid, p.did, 'unpaid', y.ys, y.ye), y.label, y.ys, y.ye
    FROM people p, y
   WHERE CASE WHEN v_wide THEN p.bid = ANY (v_scope) ELSE public._leave_is_self(v_me, p.uid, p.did) END
   ORDER BY p.nm;
END $$;

-- how many live bookings a practitioner has on those days (the "3 patients are booked with you then" line). No person given = the caller's own dentist; a person given
-- (manager / owner / viewer, inside their branches) = that person's. Anyone else, or a person outside scope, gets 0.
CREATE FUNCTION public.leave_booked_count(p_from date, p_to date, p_dentist uuid DEFAULT NULL) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id(); v_d uuid := p_dentist; v_branch uuid;
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role IS NULL THEN RAISE EXCEPTION 'leave: signed-in staff only' USING ERRCODE = '42501'; END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from OR p_to - p_from > 365 THEN RETURN 0; END IF;
  IF v_d IS NULL THEN
    SELECT u.dentist_id INTO v_d FROM public.users u WHERE u.id = auth.uid();
  ELSIF NOT (v_role IN ('manager', 'admin', 'admin_viewer') AND EXISTS (SELECT 1 FROM public.dentists d WHERE d.id = v_d AND d.org_id = v_org AND d.branch_id = ANY (public._home_scope(NULL)))) THEN
    RETURN 0;
  END IF;
  IF v_d IS NULL THEN RETURN 0; END IF;
  RETURN (SELECT count(*)::int FROM public.bookings b WHERE b.dentist_id = v_d AND b.date BETWEEN p_from AND p_to AND b.status::text IN ('Pending', 'Confirmed', 'In-Progress'));
END $$;

-- 7. grants -----------------------------------------------------------------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public._leave_year(uuid, date), public._leave_days(date, date, text, date, date), public._leave_used(uuid, uuid, text, date, date), public._leave_target_role(uuid, uuid),
  public._leave_is_self(uuid, uuid, uuid), public._leave_may_manage(text, uuid, uuid, uuid), public._leave_check_input(text, date, date, text, text),
  public._leave_decide(jsonb, text, uuid, boolean, text, jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.act_leave_request(text, date, date, text, text, jsonb), public.act_leave_add(uuid, uuid, text, date, date, text, text, jsonb),
  public.act_leave_approve(uuid, jsonb), public.act_leave_decline(uuid, text, jsonb), public.act_leave_cancel(uuid, jsonb),
  public.leave_list(uuid, boolean), public.leave_bookings(uuid), public.leave_balances(uuid, date), public.leave_booked_count(date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_leave_request(text, date, date, text, text, jsonb), public.act_leave_add(uuid, uuid, text, date, date, text, text, jsonb),
  public.act_leave_approve(uuid, jsonb), public.act_leave_decline(uuid, text, jsonb), public.act_leave_cancel(uuid, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.leave_list(uuid, boolean), public.leave_bookings(uuid), public.leave_balances(uuid, date), public.leave_booked_count(date, date, uuid) TO authenticated;

INSERT INTO public.schema_migrations (version, name) VALUES ('035', 'team-leave') ON CONFLICT DO NOTHING;

COMMIT;
