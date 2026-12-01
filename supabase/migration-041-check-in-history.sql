-- migration-041-check-in-history (CMD-216, step 1 of the calendar port, CMD-154). Needs 012 (action layer: _act_resolve / _act_in_scope / _act_finish, action_log) and
-- 025 (_home_today), 011 (is_my_booking, practitioner role). Claimed on CMD-154. NOT applied to production: apply it BEFORE the code that needs it reaches main (the panel hides Check in and
-- History when these functions are absent). Rollback: migration-041-rollback.sql (drops bookings.arrived_at: the arrival times are lost).
--
-- 1. bookings.arrived_at: when the PATIENT reached the front desk. Nullable timestamptz, no new status: "arrived" is derived (status Confirmed AND arrived_at set), so the
--    status enum, payments, dues and reports are untouched. NOT staff attendance (CMD-196 attendance / dentist_attendance record when the clinic's own people clock in).
-- 2. act_booking_check_in(p_booking): front desk records the arrival. staff, manager, admin only (their branches; the owner anywhere in the org). admin_viewer, practitioners,
--    agents and the service role are refused. Only a Confirmed booking dated today (Kathmandu, _home_today()) on an open day. Doing it twice is ok and changes nothing (no second log row of work, no undo).
--    The log row is 'booking.check_in'; undo is act_booking_check_in_undo (not act_undo: act_undo is untouched).
-- 3. act_booking_check_in_undo(p_booking): clears arrived_at while the booking is still Confirmed (once the visit starts it is a fact, not a mistake). Stamps the check-in's
--    action_log row as undone, like act_undo does. Logged as 'booking.check_in_undo'.
-- 4. booking_history(p_booking): the booking's events from action_log, newest first (ok rows only), for the panel's History tab. SECURITY INVOKER on purpose: it is
--    scoped by the action_log_read policy (012/033: org; staff and manager their branches; admin / admin_viewer the org; a practitioner only their own bookings), so there is
--    one rule, not two. `undoable` says whether the Undo button should show (a generic undo for rows that carry one, or the check-in undo).
BEGIN;

ALTER TABLE public.bookings ADD COLUMN arrived_at timestamptz;
COMMENT ON COLUMN public.bookings.arrived_at IS 'When the patient arrived at the front desk (set by act_booking_check_in). Not staff attendance.';

-- 2. check in -----------------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_booking_check_in(p_booking uuid, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; b public.bookings; v_org uuid; v_inputs jsonb; v_at timestamptz;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  v_inputs := jsonb_build_object('booking_id', p_booking) || public._act_ctx_inputs(p_ctx, ctx);

  SELECT * INTO b FROM public.bookings WHERE id = p_booking FOR UPDATE;
  IF b.id IS NOT NULL THEN SELECT org_id INTO v_org FROM public.branches WHERE id = b.branch_id; END IF;
  IF b.id IS NULL OR NOT public._act_in_scope(ctx, v_org, b.branch_id) THEN
    RETURN public._act_finish(ctx, 'booking.check_in', (ctx ->> 'org_id')::uuid, NULL, v_inputs, false, NULL, 'BOOKING_NOT_FOUND', 'Booking not found.', p_booking, NULL);
  END IF;
  IF ctx ->> 'kind' IS DISTINCT FROM 'person' OR ctx ->> 'role' NOT IN ('staff', 'manager', 'admin') THEN
    RETURN public._act_finish(ctx, 'booking.check_in', v_org, b.branch_id, v_inputs, false, NULL, 'FORBIDDEN', 'Only the front desk, a manager or the owner can check a patient in.', p_booking, NULL);
  END IF;
  IF b.is_locked THEN
    RETURN public._act_finish(ctx, 'booking.check_in', v_org, b.branch_id, v_inputs, false, NULL, 'DAY_LOCKED', 'This day has been closed. No further modifications allowed.', p_booking, NULL);
  END IF;
  IF b.status <> 'Confirmed' THEN
    RETURN public._act_finish(ctx, 'booking.check_in', v_org, b.branch_id, v_inputs, false, NULL, 'NOT_CONFIRMED', 'Only a Confirmed booking can be checked in.', p_booking, NULL);
  END IF;
  IF b.date <> public._home_today() THEN   -- Kathmandu date, never current_date
    RETURN public._act_finish(ctx, 'booking.check_in', v_org, b.branch_id, v_inputs, false, NULL, 'NOT_TODAY', 'Only today''s bookings can be checked in.', p_booking, NULL);
  END IF;
  IF b.arrived_at IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'booking.check_in', v_org, b.branch_id, v_inputs, true,
      jsonb_build_object('booking_id', p_booking, 'arrived_at', b.arrived_at, 'already_checked_in', true), NULL, NULL, p_booking, NULL);   -- nothing changed, nothing to undo
  END IF;

  UPDATE public.bookings SET arrived_at = now() WHERE id = p_booking RETURNING arrived_at INTO v_at;
  RETURN public._act_finish(ctx, 'booking.check_in', v_org, b.branch_id, v_inputs, true,
    jsonb_build_object('booking_id', p_booking, 'arrived_at', v_at, 'already_checked_in', false), NULL, NULL, p_booking, NULL);
END $$;

-- 3. undo the check in --------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_booking_check_in_undo(p_booking uuid, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; b public.bookings; v_org uuid; v_inputs jsonb; v_prior timestamptz; v_ci uuid; v_res jsonb;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  v_inputs := jsonb_build_object('booking_id', p_booking) || public._act_ctx_inputs(p_ctx, ctx);

  SELECT * INTO b FROM public.bookings WHERE id = p_booking FOR UPDATE;
  IF b.id IS NOT NULL THEN SELECT org_id INTO v_org FROM public.branches WHERE id = b.branch_id; END IF;
  IF b.id IS NULL OR NOT public._act_in_scope(ctx, v_org, b.branch_id) THEN
    RETURN public._act_finish(ctx, 'booking.check_in_undo', (ctx ->> 'org_id')::uuid, NULL, v_inputs, false, NULL, 'BOOKING_NOT_FOUND', 'Booking not found.', p_booking, NULL);
  END IF;
  IF ctx ->> 'kind' IS DISTINCT FROM 'person' OR ctx ->> 'role' NOT IN ('staff', 'manager', 'admin') THEN
    RETURN public._act_finish(ctx, 'booking.check_in_undo', v_org, b.branch_id, v_inputs, false, NULL, 'FORBIDDEN', 'Only the front desk, a manager or the owner can undo a check in.', p_booking, NULL);
  END IF;
  IF b.is_locked THEN
    RETURN public._act_finish(ctx, 'booking.check_in_undo', v_org, b.branch_id, v_inputs, false, NULL, 'DAY_LOCKED', 'This day has been closed. No further modifications allowed.', p_booking, NULL);
  END IF;
  IF b.arrived_at IS NULL THEN
    RETURN public._act_finish(ctx, 'booking.check_in_undo', v_org, b.branch_id, v_inputs, false, NULL, 'NOT_CHECKED_IN', 'This patient is not checked in.', p_booking, NULL);
  END IF;
  IF b.status <> 'Confirmed' THEN
    RETURN public._act_finish(ctx, 'booking.check_in_undo', v_org, b.branch_id, v_inputs, false, NULL, 'NOT_CONFIRMED', 'The visit has moved on, so the check in can''t be undone.', p_booking, NULL);
  END IF;

  v_prior := b.arrived_at;
  UPDATE public.bookings SET arrived_at = NULL WHERE id = p_booking;
  SELECT id INTO v_ci FROM public.action_log
   WHERE target_table = 'bookings' AND target_id = p_booking AND action = 'booking.check_in' AND ok AND undone_by_action IS NULL
     AND (result #>> '{data,already_checked_in}')::boolean IS NOT TRUE
   ORDER BY created_at DESC, id DESC LIMIT 1 FOR UPDATE;
  v_res := public._act_finish(ctx, 'booking.check_in_undo', v_org, b.branch_id, v_inputs, true,
    jsonb_build_object('booking_id', p_booking, 'prior_arrived_at', v_prior, 'undone_action', v_ci), NULL, NULL, p_booking, NULL);
  IF v_ci IS NOT NULL THEN
    UPDATE public.action_log SET undone_by_action = (v_res ->> 'action_id')::uuid WHERE id = v_ci;
  END IF;
  RETURN v_res;
END $$;

-- 4. history ------------------------------------------------------------------------------------------------------------------------------------------------------
-- SECURITY INVOKER: action_log_read decides which rows the caller sees (and bookings / users RLS what they can name). `data` is result.data: it never carries inputs.
CREATE FUNCTION public.booking_history(p_booking uuid)
    RETURNS TABLE (id uuid, at timestamptz, action text, actor_kind text, actor_user_id uuid, actor_name text, actor_agent text, data jsonb, undone boolean, undoable boolean)
    LANGUAGE sql STABLE SET search_path = public
    AS $$
  SELECT l.id, l.created_at, l.action, l.actor_kind, l.actor_user_id,
         (SELECT u.full_name FROM public.users u WHERE u.id = l.actor_user_id),
         l.actor_agent, l.result -> 'data', l.undone_by_action IS NOT NULL,
         l.undone_by_action IS NULL AND CASE
           WHEN l.action = 'booking.check_in' THEN COALESCE((l.result #>> '{data,already_checked_in}')::boolean, false) IS NOT TRUE
                AND EXISTS (SELECT 1 FROM public.bookings bk WHERE bk.id = l.target_id AND bk.arrived_at IS NOT NULL AND bk.status = 'Confirmed' AND NOT bk.is_locked)
           ELSE l.undo IS NOT NULL AND COALESCE((l.undo ->> 'expires_at')::timestamptz, now()) >= now() END
    FROM public.action_log l
   WHERE l.target_table = 'bookings' AND l.target_id = p_booking AND l.ok
   ORDER BY l.created_at DESC, l.id DESC
   LIMIT 200;
$$;

-- grants ----------------------------------------------------------------------------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.act_booking_check_in(uuid, jsonb), public.act_booking_check_in_undo(uuid, jsonb), public.booking_history(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_booking_check_in(uuid, jsonb), public.act_booking_check_in_undo(uuid, jsonb), public.booking_history(uuid) TO authenticated, service_role;

INSERT INTO public.schema_migrations (version, name) VALUES ('041', 'check-in-history') ON CONFLICT DO NOTHING;

COMMIT;
