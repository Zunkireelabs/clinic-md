-- migration-038-rollback (CMD-196): restores 028's team_day and act_attendance_mark_leave and 016's _agent_snap / _agent_apply, drops everything 038 added.
-- DATA LOSS: attendance.source / marked_by, dentist_attendance.source and every attendance_note row are dropped. Run only if nothing needs them.
BEGIN;

DROP FUNCTION IF EXISTS public.act_attendance_mark_present(uuid, uuid, date, time, uuid, jsonb);
DROP FUNCTION IF EXISTS public.act_attendance_add_note(uuid, uuid, date, text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.team_month(uuid, date, date);
DROP FUNCTION IF EXISTS public.team_day(uuid, date);

CREATE FUNCTION public.team_day(p_branch uuid DEFAULT NULL, p_date date DEFAULT NULL)
RETURNS TABLE (person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, phone text, shift_start time, shift_end time, shift_source text,
               leave_id uuid, leave_kind text, leave_part text, checked_in_at timestamptz, checked_out_at timestamptz, state text, late_minutes integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch);
  v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id();
  v_today date := public._home_today(); v_date date := COALESCE(p_date, public._home_today());
  v_me uuid := auth.uid(); v_me_d uuid := public.get_user_dentist_id(); v_now timestamptz := now();
  v_all boolean := public.get_user_role()::text IN ('manager', 'admin', 'admin_viewer');
  v_grace int := COALESCE((SELECT t.late_grace_minutes FROM public.team_rules t WHERE t.org_id = public.get_user_org_id()), 10);
BEGIN
  RETURN QUERY
  WITH
  people AS (
    SELECT 'user'::text AS kind, u.id AS uid, NULL::uuid AS did, u.full_name AS nm, u.role::text AS rl, u.phone AS ph
      FROM public.users u WHERE u.org_id = v_org AND u.is_active IS NOT FALSE AND u.dentist_id IS NULL
    UNION ALL
    SELECT 'dentist', NULL::uuid, d.id, d.name, COALESCE(d."position", 'dentist'), (SELECT x.phone FROM public.users x WHERE x.dentist_id = d.id AND x.org_id = v_org)
      FROM public.dentists d WHERE d.org_id = v_org AND d.is_active),
  pat_valid AS (
    SELECT DISTINCT ON (s.branch_id, COALESCE(s.user_id, s.dentist_id)) s.branch_id AS bid, s.user_id AS uid, s.dentist_id AS did, s.start_time AS st, s.end_time AS en,
           s.every_n_weeks AS n, s.applies_from AS af
      FROM public.staff_shift_pattern s
     WHERE s.org_id = v_org AND s.branch_id = ANY (v_scope) AND s.weekday = extract(dow FROM v_date)::int
       AND s.applies_from <= v_date AND (s.applies_to IS NULL OR s.applies_to >= v_date)
     ORDER BY s.branch_id, COALESCE(s.user_id, s.dentist_id), s.applies_from DESC),
  pat AS (
    SELECT p.* FROM pat_valid p
     WHERE ((v_date - (p.af - extract(dow FROM p.af)::int)) / 7) % p.n = 0
       AND NOT EXISTS (SELECT 1 FROM public.staff_shift_override o WHERE o.org_id = v_org AND o.date = v_date AND o.kind = 'other_branch' AND o.branch_id <> p.bid
                          AND COALESCE(o.user_id, o.dentist_id) = COALESCE(p.uid, p.did))),
  ovr AS (
    SELECT o.branch_id AS bid, o.user_id AS uid, o.dentist_id AS did, o.kind, o.start_time AS st, o.end_time AS en
      FROM public.staff_shift_override o WHERE o.org_id = v_org AND o.branch_id = ANY (v_scope) AND o.date = v_date),
  shift AS (
    SELECT COALESCE(o.bid, p.bid) AS bid, COALESCE(o.uid, p.uid) AS uid, COALESCE(o.did, p.did) AS did,
           CASE WHEN o.bid IS NULL THEN p.st WHEN o.kind = 'off' THEN NULL ELSE o.st END AS st,
           CASE WHEN o.bid IS NULL THEN p.en WHEN o.kind = 'off' THEN NULL ELSE o.en END AS en,
           CASE WHEN o.bid IS NULL THEN 'pattern' ELSE 'override' END AS src, COALESCE(o.kind = 'off', false) AS is_off
      FROM pat p FULL JOIN ovr o ON o.bid = p.bid AND COALESCE(o.uid, o.did) = COALESCE(p.uid, p.did)),
  lv AS (
    SELECT DISTINCT ON (COALESCE(l.user_id, l.dentist_id)) l.id AS lid, l.user_id AS uid, l.dentist_id AS did, l.kind AS lk, l.part AS lp, l.branch_id AS bid
      FROM public.leave_request l
     WHERE l.org_id = v_org AND l.status = 'approved' AND v_date BETWEEN l.from_date AND l.to_date
     ORDER BY COALESCE(l.user_id, l.dentist_id), l.id),
  att AS (
    SELECT a.user_id AS uid, NULL::uuid AS did, a.branch_id AS bid, a.check_in AS ci, a.check_out AS co, true AS present, NULL::text AS ost
      FROM public.attendance a WHERE a.date = v_date AND a.branch_id = ANY (v_scope)
    UNION ALL
    SELECT NULL::uuid, x.dentist_id, x.branch_id, x.check_in_time, x.check_out_time, x.status::text IN ('Present', '1st-Half Day', '2nd-Half Day') OR x.check_in_time IS NOT NULL, x.status::text
      FROM (SELECT DISTINCT ON (da.dentist_id) da.* FROM public.dentist_attendance da WHERE da.date = v_date AND da.branch_id = ANY (v_scope)
             ORDER BY da.dentist_id, da.created_at DESC) x),
  keys AS (
    SELECT s.bid, s.uid, s.did FROM shift s
    UNION SELECT a.bid, a.uid, a.did FROM att a
    UNION SELECT l.bid, l.uid, l.did FROM lv l WHERE l.bid = ANY (v_scope)),
  base AS (
    SELECT k.bid, pe.kind, pe.uid, pe.did, pe.nm, pe.rl, pe.ph, s.st, s.en, s.src, COALESCE(s.is_off, false) AS is_off,
           l.lid, l.lk, l.lp, a.ci, a.co, COALESCE(a.present, false) AS present, a.ost,
           CASE WHEN s.st IS NULL THEN NULL ELSE s.st + (s.en - s.st) / 2 END AS mid
      FROM keys k
      JOIN people pe ON (pe.uid IS NOT NULL AND pe.uid = k.uid) OR (pe.did IS NOT NULL AND pe.did = k.did)
      LEFT JOIN shift s ON s.bid = k.bid AND COALESCE(s.uid, s.did) = COALESCE(k.uid, k.did)
      LEFT JOIN lv l ON COALESCE(l.uid, l.did) = COALESCE(k.uid, k.did)
      LEFT JOIN LATERAL (SELECT z.* FROM att z WHERE COALESCE(z.uid, z.did) = COALESCE(k.uid, k.did) ORDER BY z.ci DESC NULLS LAST LIMIT 1) a ON true
     WHERE v_all OR (pe.uid IS NOT NULL AND pe.uid = v_me) OR (pe.did IS NOT NULL AND pe.did = v_me_d)),
  due AS (
    SELECT b.*,
           CASE WHEN b.lp = 'morning' THEN b.mid ELSE b.st END AS est,
           ((v_date + CASE WHEN b.lp = 'morning' THEN b.mid ELSE b.st END) AT TIME ZONE 'Asia/Kathmandu') AS due_ts,
           ((v_date + b.mid) AT TIME ZONE 'Asia/Kathmandu') AS mid_ts
      FROM base b)
  SELECT d.kind, d.uid, d.did, d.nm, d.rl, d.bid,
         CASE WHEN v_role IN ('manager', 'admin') OR (d.uid IS NOT NULL AND d.uid = v_me) OR (d.did IS NOT NULL AND d.did = v_me_d) THEN d.ph END,
         d.est, CASE WHEN d.lp = 'afternoon' THEN d.mid ELSE d.en END, d.src, d.lid,
         COALESCE(d.lk, CASE d.ost WHEN 'Annual Leave' THEN 'annual' WHEN 'Sick Leave' THEN 'sick' WHEN 'Leave' THEN 'other' END), d.lp,
         d.ci, d.co,
         CASE
           WHEN (d.lid IS NOT NULL AND (d.lp = 'full' OR v_date <> v_today OR (d.lp = 'morning' AND v_now < d.mid_ts) OR (d.lp = 'afternoon' AND v_now >= d.mid_ts)))
                OR d.ost IN ('Leave', 'Annual Leave', 'Sick Leave') THEN 'on_leave'
           WHEN d.is_off OR d.ost = 'Day Off' THEN 'day_off'
           WHEN d.ost = 'Absent' THEN 'absent'
           WHEN d.present THEN CASE WHEN d.st IS NULL OR d.ci IS NULL THEN CASE WHEN d.st IS NULL THEN 'checked_in' ELSE 'on_time' END
                                    WHEN d.ci > d.due_ts + make_interval(mins => v_grace) THEN 'late' ELSE 'on_time' END
           WHEN d.st IS NULL THEN 'day_off'
           WHEN v_now > d.due_ts + make_interval(mins => v_grace) THEN 'not_checked_in'
           ELSE 'not_due_yet'
         END,
         CASE WHEN d.present AND d.st IS NOT NULL AND d.ci > d.due_ts + make_interval(mins => v_grace) THEN floor(extract(epoch FROM d.ci - d.due_ts) / 60)::int END
    FROM due d
   ORDER BY d.nm, d.bid;
END $$;

CREATE OR REPLACE FUNCTION public.act_attendance_mark_leave(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_kind text DEFAULT 'other',
                                                 p_part text DEFAULT 'full', p_note text DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; v_org uuid; v_branch uuid; v_date date; v_id uuid := gen_random_uuid(); v_code text; v_msg text; v_found boolean := false; v_uid uuid; v_user_dentist uuid;
  c_org uuid;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid;
  v_date := COALESCE(p_date, public._home_today());
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'date', v_date, 'kind', p_kind, 'part', p_part, 'note', p_note) || public._act_ctx_inputs(p_ctx, ctx);

  IF ctx ->> 'kind' <> 'person' OR ctx ->> 'role' NOT IN ('manager', 'admin') THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can mark leave.', NULL, NULL, 'leave_request');
  END IF;
  IF (p_user_id IS NULL) = (p_dentist_id IS NULL) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'Give exactly one of user_id and dentist_id.', NULL, NULL, 'leave_request');
  END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('annual', 'sick', 'unpaid', 'other') OR p_part IS NULL OR p_part NOT IN ('full', 'morning', 'afternoon') THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'kind must be annual, sick, unpaid or other; part must be full, morning or afternoon.', NULL, NULL, 'leave_request');
  END IF;

  IF p_dentist_id IS NOT NULL THEN
    SELECT d.org_id, d.branch_id, true INTO v_org, v_branch, v_found FROM public.dentists d WHERE d.id = p_dentist_id AND d.is_active;
  ELSE
    SELECT u.org_id, u.branch_id, u.dentist_id, true INTO v_org, v_branch, v_user_dentist, v_found FROM public.users u WHERE u.id = p_user_id AND u.is_active IS NOT FALSE;
    IF v_found AND v_user_dentist IS NOT NULL THEN
      RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'This person is a practitioner: use dentist_id.', NULL, NULL, 'leave_request');
    END IF;
  END IF;
  IF NOT COALESCE(v_found, false) OR v_branch IS NULL OR NOT public._act_in_scope(ctx, v_org, v_branch) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Person not found.', NULL, NULL, 'leave_request');
  END IF;

  IF v_date = public._home_today() AND (
       (p_user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.attendance a WHERE a.user_id = p_user_id AND a.date = v_date))
    OR (p_dentist_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.dentist_attendance da WHERE da.dentist_id = p_dentist_id AND da.date = v_date
                                               AND (da.check_in_time IS NOT NULL OR da.status::text IN ('Present', '1st-Half Day', '2nd-Half Day'))))) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', v_org, v_branch, v_inputs, false, NULL, 'ALREADY_CHECKED_IN', 'This person has already checked in today.', NULL, NULL, 'leave_request');
  END IF;

  BEGIN
    INSERT INTO public.leave_request (id, org_id, branch_id, user_id, dentist_id, kind, from_date, to_date, part, note, status, source, requested_by, decided_by, decided_at)
    VALUES (v_id, v_org, v_branch, p_user_id, p_dentist_id, p_kind, v_date, v_date, p_part, p_note, 'approved', 'manager', (ctx ->> 'user_id')::uuid, (ctx ->> 'user_id')::uuid, now());
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    IF v_code = '23P01' THEN v_code := 'LEAVE_OVERLAP'; END IF;
    RETURN public._act_finish(ctx, 'attendance.mark_leave', v_org, v_branch, v_inputs, false, NULL, v_code, v_msg, NULL, NULL, 'leave_request');
  END;
  RETURN public._act_finish(ctx, 'attendance.mark_leave', v_org, v_branch, v_inputs, true,
    jsonb_build_object('leave_id', v_id, 'date', v_date, 'kind', p_kind, 'part', p_part), NULL, NULL, v_id, NULL, 'leave_request');
END $$;

CREATE OR REPLACE FUNCTION public._agent_snap(p_table text, p_pk jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
    AS $$
DECLARE v jsonb;
BEGIN
  IF p_table = 'agent_settings' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT enabled, max_level, updated_by, updated_at FROM public.agent_settings
      WHERE org_id = (p_pk ->> 'org_id')::uuid AND branch_id IS NOT DISTINCT FROM (p_pk ->> 'branch_id')::uuid AND agent = p_pk ->> 'agent') s;
  ELSIF p_table = 'playbooks' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT level, enabled, updated_by, updated_at FROM public.playbooks
      WHERE id = (p_pk ->> 'id')::uuid AND org_id = (p_pk ->> 'org_id')::uuid) s;
  ELSIF p_table = 'ai_budgets' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT amount_npr, warn_pct, set_by, set_at FROM public.ai_budgets
      WHERE org_id = (p_pk ->> 'org_id')::uuid AND month = (p_pk ->> 'month')::date) s;
  ELSIF p_table = 'organizations' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT ai_consultation_enabled FROM public.organizations WHERE id = (p_pk ->> 'org_id')::uuid) s;
  ELSE
    RAISE EXCEPTION 'unknown restore table %', p_table;
  END IF;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION public._agent_apply(p_table text, p_pk jsonb, p_prior jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
BEGIN
  IF p_table = 'agent_settings' THEN
    IF p_prior IS NULL THEN
      DELETE FROM public.agent_settings WHERE org_id = (p_pk ->> 'org_id')::uuid AND branch_id IS NOT DISTINCT FROM (p_pk ->> 'branch_id')::uuid AND agent = p_pk ->> 'agent';
    ELSE
      UPDATE public.agent_settings SET enabled = (p_prior ->> 'enabled')::boolean, max_level = (p_prior ->> 'max_level')::smallint,
             updated_by = (p_prior ->> 'updated_by')::uuid, updated_at = (p_prior ->> 'updated_at')::timestamptz
       WHERE org_id = (p_pk ->> 'org_id')::uuid AND branch_id IS NOT DISTINCT FROM (p_pk ->> 'branch_id')::uuid AND agent = p_pk ->> 'agent';
    END IF;
  ELSIF p_table = 'playbooks' THEN
    UPDATE public.playbooks SET level = (p_prior ->> 'level')::smallint, enabled = (p_prior ->> 'enabled')::boolean,
           updated_by = (p_prior ->> 'updated_by')::uuid, updated_at = (p_prior ->> 'updated_at')::timestamptz
     WHERE id = (p_pk ->> 'id')::uuid AND org_id = (p_pk ->> 'org_id')::uuid;
  ELSIF p_table = 'ai_budgets' THEN
    IF p_prior IS NULL THEN
      DELETE FROM public.ai_budgets WHERE org_id = (p_pk ->> 'org_id')::uuid AND month = (p_pk ->> 'month')::date;
    ELSE
      UPDATE public.ai_budgets SET amount_npr = (p_prior ->> 'amount_npr')::numeric, warn_pct = (p_prior ->> 'warn_pct')::smallint,
             set_by = (p_prior ->> 'set_by')::uuid, set_at = (p_prior ->> 'set_at')::timestamptz
       WHERE org_id = (p_pk ->> 'org_id')::uuid AND month = (p_pk ->> 'month')::date;
    END IF;
  ELSIF p_table = 'organizations' THEN
    UPDATE public.organizations SET ai_consultation_enabled = (p_prior ->> 'ai_consultation_enabled')::boolean WHERE id = (p_pk ->> 'org_id')::uuid;
  ELSE
    RAISE EXCEPTION 'unknown restore table %', p_table;
  END IF;
END $$;

REVOKE ALL ON FUNCTION public.team_day(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.team_day(uuid, date) TO authenticated;

DROP FUNCTION IF EXISTS public._att_target(jsonb, uuid, uuid, date, uuid);
DROP FUNCTION IF EXISTS public._att_checked_in(uuid, uuid, date);
DROP FUNCTION IF EXISTS public._att_in_window(date);
DROP FUNCTION IF EXISTS public._team_range(uuid[], date, date);
DROP FUNCTION IF EXISTS public._team_late(boolean, time, timestamptz, timestamptz, integer);
DROP FUNCTION IF EXISTS public._team_state(date, date, timestamptz, uuid, text, text, boolean, boolean, time, timestamptz, timestamptz, timestamptz, integer);

DROP TABLE IF EXISTS public.attendance_note;
DROP INDEX IF EXISTS public.idx_attendance_branch_date;
ALTER TABLE public.dentist_attendance DROP COLUMN IF EXISTS source;
ALTER TABLE public.attendance DROP COLUMN IF EXISTS marked_by, DROP COLUMN IF EXISTS source;

DELETE FROM public.schema_migrations WHERE version = '038';

COMMIT;
