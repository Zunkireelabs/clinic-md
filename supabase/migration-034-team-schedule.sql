-- migration-034-team-schedule (CMD-185): reads and writes behind the Team Schedule screens. No new tables.
-- Brief: docs/briefs/CMD-185-team-schedule.md. Needs 028 (staff_shift_pattern, staff_shift_override, leave_request, team_rules, team_day) and 012 (_act_* helpers), 025 (_home_scope, _home_today).
-- NOT applied to production. Rollback: migration-034-rollback.sql (drops the functions only; no data is touched).
--
-- WHAT
--   _team_shifts(org, branches, from, days)   internal: the shift of every person per day, same rules as team_day (pattern, every 2 weeks, latest applies_from, one-day change wins,
--                                             other_branch at another branch removes the pattern here). Not callable by anyone but the functions below.
--   team_week(branch, from)                   the week grid: one row per person x day for the week (Sunday-start) containing `from`. Manager / admin / admin_viewer get everyone in
--                                             their branches, staff and practitioners only their own row. The one-day-change reason is shown to managers and admins only.
--   act_team_set_pattern                      replace a person's weekly pattern at a branch from a date on (a weekday not listed = day off)
--   act_team_set_day                          one-day change: hours | off | extra | other_branch
--   act_team_clear_day                        back to the weekly pattern for that day
--   act_team_copy_week                        make a week resolve like the week before, at one branch (only the differences are written, so it is safe to run twice)
-- Writes: a manager (their branches) or an admin; agents and every other role are refused (FORBIDDEN). One action_log row each. Nothing is written in the past (PAST_DATE).
-- A person is keyed by user_id XOR dentist_id (028); weekday 0 = Sunday; times are Asia/Kathmandu. A manager may edit their own schedule.
-- Known limits: team_week does not show leave (the Leave ticket adds that); setting other_branch does not remove a one-day change the person already has at their home branch that
-- same day; people with no login and no practitioner profile are not representable (028).

BEGIN;

-- 1. _team_shifts ------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public._team_shifts(p_org uuid, p_scope uuid[], p_from date, p_days int)
RETURNS TABLE (day date, branch_id uuid, user_id uuid, dentist_id uuid, st time, en time, src text, kind text, reason text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  WITH
  days AS (SELECT g::date AS d FROM generate_series(p_from, p_from + (p_days - 1), interval '1 day') g),
  pat_valid AS (
    SELECT DISTINCT ON (dd.d, s.branch_id, COALESCE(s.user_id, s.dentist_id)) dd.d, s.branch_id AS bid, s.user_id AS uid, s.dentist_id AS did, s.start_time AS st, s.end_time AS en,
           s.every_n_weeks AS n, s.applies_from AS af
      FROM days dd JOIN public.staff_shift_pattern s ON s.weekday = extract(dow FROM dd.d)::int
     WHERE s.org_id = p_org AND s.branch_id = ANY (p_scope) AND s.applies_from <= dd.d AND (s.applies_to IS NULL OR s.applies_to >= dd.d)
     ORDER BY dd.d, s.branch_id, COALESCE(s.user_id, s.dentist_id), s.applies_from DESC),
  pat AS (
    SELECT p.* FROM pat_valid p
     WHERE ((p.d - (p.af - extract(dow FROM p.af)::int)) / 7) % p.n = 0
       AND NOT EXISTS (SELECT 1 FROM public.staff_shift_override o WHERE o.org_id = p_org AND o.date = p.d AND o.kind = 'other_branch' AND o.branch_id <> p.bid
                          AND COALESCE(o.user_id, o.dentist_id) = COALESCE(p.uid, p.did))),
  ovr AS (
    SELECT o.date AS d, o.branch_id AS bid, o.user_id AS uid, o.dentist_id AS did, o.kind, o.start_time AS st, o.end_time AS en, o.reason
      FROM public.staff_shift_override o WHERE o.org_id = p_org AND o.branch_id = ANY (p_scope) AND o.date BETWEEN p_from AND p_from + (p_days - 1))
  SELECT COALESCE(o.d, p.d), COALESCE(o.bid, p.bid), COALESCE(o.uid, p.uid), COALESCE(o.did, p.did),
         CASE WHEN o.bid IS NULL THEN p.st WHEN o.kind = 'off' THEN NULL ELSE o.st END,
         CASE WHEN o.bid IS NULL THEN p.en WHEN o.kind = 'off' THEN NULL ELSE o.en END,
         CASE WHEN o.bid IS NULL THEN 'pattern' ELSE 'override' END, o.kind, o.reason
    FROM pat p FULL JOIN ovr o ON o.d = p.d AND o.bid = p.bid AND COALESCE(o.uid, o.did) = COALESCE(p.uid, p.did);
$$;

-- 2. team_week ---------------------------------------------------------------------------------------------------------------------------------------------
-- Roster = people tied to the branch (a login whose branch or user_branches includes it, a practitioner of the branch) plus anyone with a shift row there that week.
CREATE FUNCTION public.team_week(p_branch uuid DEFAULT NULL, p_from date DEFAULT NULL)
RETURNS TABLE (day date, branch_id uuid, person_kind text, user_id uuid, dentist_id uuid, name text, role text, "position" text, shift_start time, shift_end time,
               shift_source text, override_kind text, reason text, is_me boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_scope uuid[] := public._home_scope(p_branch);
  v_org uuid := public.get_user_org_id(); v_role text := public.get_user_role()::text;
  v_base date := COALESCE(p_from, public._home_today()); v_start date;
  v_me uuid := auth.uid(); v_me_d uuid := public.get_user_dentist_id();
  v_all boolean := public.get_user_role()::text IN ('manager', 'admin', 'admin_viewer');
BEGIN
  v_start := v_base - extract(dow FROM v_base)::int;
  RETURN QUERY
  WITH
  sh AS (SELECT * FROM public._team_shifts(v_org, v_scope, v_start, 7)),
  roster AS (
    SELECT b.id AS bid, u.id AS uid, NULL::uuid AS did FROM public.branches b JOIN public.users u ON u.org_id = v_org AND u.is_active IS NOT FALSE AND u.dentist_id IS NULL
     WHERE b.id = ANY (v_scope) AND (u.branch_id = b.id OR EXISTS (SELECT 1 FROM public.user_branches ub WHERE ub.user_id = u.id AND ub.branch_id = b.id))
    UNION
    SELECT d.branch_id, NULL::uuid, d.id FROM public.dentists d WHERE d.org_id = v_org AND d.is_active AND d.branch_id = ANY (v_scope)
    UNION
    SELECT s.branch_id, s.user_id, s.dentist_id FROM sh s),
  people AS (
    SELECT 'user'::text AS kind, u.id AS uid, NULL::uuid AS did, u.full_name AS nm, u.role::text AS rl, NULL::text AS pos FROM public.users u WHERE u.org_id = v_org AND u.is_active IS NOT FALSE AND u.dentist_id IS NULL
    UNION ALL
    SELECT 'dentist', NULL::uuid, d.id, d.name, 'practitioner', d."position" FROM public.dentists d WHERE d.org_id = v_org AND d.is_active)
  SELECT dd.d::date, r.bid, pe.kind, r.uid, r.did, pe.nm, pe.rl, pe.pos, s.st, s.en, s.src, s.kind,
         CASE WHEN v_role IN ('manager', 'admin') THEN s.reason END,
         (r.uid IS NOT NULL AND r.uid = v_me) OR (r.did IS NOT NULL AND r.did = v_me_d)
    FROM roster r
    JOIN people pe ON (pe.uid IS NOT NULL AND pe.uid = r.uid) OR (pe.did IS NOT NULL AND pe.did = r.did)
    CROSS JOIN generate_series(v_start, v_start + 6, interval '1 day') dd(d)
    LEFT JOIN sh s ON s.branch_id = r.bid AND s.day = dd.d::date AND COALESCE(s.user_id, s.dentist_id) = COALESCE(r.uid, r.did)
   WHERE v_all OR (r.uid IS NOT NULL AND r.uid = v_me) OR (r.did IS NOT NULL AND r.did = v_me_d)
   ORDER BY pe.nm, r.bid, dd.d;
END $$;

-- 3. shared check for the four writes ---------------------------------------------------------------------------------------------------------------------
-- NULL = fine; otherwise {code, message}. The person must be active in the caller's org; a practitioner with a login is addressed by dentist_id.
CREATE FUNCTION public._team_sched_check(p_ctx jsonb, p_user uuid, p_dentist uuid, p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_org uuid := (p_ctx ->> 'org_id')::uuid; v_ud uuid; v_found boolean := false; v_b uuid;
BEGIN
  IF p_ctx ->> 'kind' <> 'person' OR p_ctx ->> 'role' NOT IN ('manager', 'admin') THEN
    RETURN jsonb_build_object('code', 'FORBIDDEN', 'message', 'Only a manager or the owner can change schedules.');
  END IF;
  IF (p_user IS NULL) = (p_dentist IS NULL) THEN
    RETURN jsonb_build_object('code', 'INVALID_INPUT', 'message', 'Give exactly one of user_id and dentist_id.');
  END IF;
  SELECT b.id INTO v_b FROM public.branches b WHERE b.id = p_branch AND b.org_id = v_org;
  IF v_b IS NULL OR NOT public._act_in_scope(p_ctx, v_org, p_branch) THEN
    RETURN jsonb_build_object('code', 'BRANCH_NOT_FOUND', 'message', 'Branch not found.');
  END IF;
  IF p_dentist IS NOT NULL THEN
    SELECT true INTO v_found FROM public.dentists d WHERE d.id = p_dentist AND d.org_id = v_org AND d.is_active;
  ELSE
    SELECT true, u.dentist_id INTO v_found, v_ud FROM public.users u WHERE u.id = p_user AND u.org_id = v_org AND u.is_active IS NOT FALSE;
    IF COALESCE(v_found, false) AND v_ud IS NOT NULL THEN
      RETURN jsonb_build_object('code', 'INVALID_INPUT', 'message', 'This person is a practitioner: use dentist_id.');
    END IF;
  END IF;
  IF NOT COALESCE(v_found, false) THEN
    RETURN jsonb_build_object('code', 'PERSON_NOT_FOUND', 'message', 'Person not found.');
  END IF;
  RETURN NULL;
END $$;

-- 4. act_team_set_pattern ----------------------------------------------------------------------------------------------------------------------------------
-- p_days: [{"weekday":0-6,"start":"09:00","end":"17:00","break_start":"13:00","break_end":"13:30"}, ...] (break optional). A weekday not listed is a day off.
-- Replaces the person's pattern at this branch from p_applies_from (default today, not in the past): rows starting on or after it are removed, rows still running into it end the day before.
CREATE FUNCTION public.act_team_set_pattern(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_branch_id uuid DEFAULT NULL, p_days jsonb DEFAULT '[]',
                                            p_applies_from date DEFAULT NULL, p_every_n_weeks int DEFAULT 1, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; v_err jsonb; v_from date; v_n int := 0; e jsonb; v_wd int; v_seen int[] := '{}'; v_code text; v_msg text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_from := COALESCE(p_applies_from, public._home_today());
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'branch_id', p_branch_id, 'days', p_days, 'applies_from', v_from, 'every_n_weeks', p_every_n_weeks) || public._act_ctx_inputs(p_ctx, ctx);
  v_err := public._team_sched_check(ctx, p_user_id, p_dentist_id, p_branch_id);
  IF v_err IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'team.set_pattern', c_org, NULL, v_inputs, false, NULL, v_err ->> 'code', v_err ->> 'message', NULL, NULL, 'staff_shift_pattern');
  END IF;
  IF v_from < public._home_today() THEN
    RETURN public._act_finish(ctx, 'team.set_pattern', c_org, p_branch_id, v_inputs, false, NULL, 'PAST_DATE', 'A pattern cannot start in the past.', NULL, NULL, 'staff_shift_pattern');
  END IF;
  IF p_every_n_weeks IS NULL OR p_every_n_weeks NOT IN (1, 2) OR p_days IS NULL OR jsonb_typeof(p_days) <> 'array' THEN
    RETURN public._act_finish(ctx, 'team.set_pattern', c_org, p_branch_id, v_inputs, false, NULL, 'INVALID_INPUT', 'days must be a list; every_n_weeks must be 1 or 2.', NULL, NULL, 'staff_shift_pattern');
  END IF;

  BEGIN
    DELETE FROM public.staff_shift_pattern s WHERE s.org_id = c_org AND s.branch_id = p_branch_id AND COALESCE(s.user_id, s.dentist_id) = COALESCE(p_user_id, p_dentist_id) AND s.applies_from >= v_from;
    UPDATE public.staff_shift_pattern s SET applies_to = v_from - 1
     WHERE s.org_id = c_org AND s.branch_id = p_branch_id AND COALESCE(s.user_id, s.dentist_id) = COALESCE(p_user_id, p_dentist_id) AND s.applies_from < v_from AND (s.applies_to IS NULL OR s.applies_to >= v_from);
    FOR e IN SELECT * FROM jsonb_array_elements(p_days) LOOP
      v_wd := (e ->> 'weekday')::int;
      IF v_wd IS NULL OR v_wd = ANY (v_seen) THEN RAISE EXCEPTION 'weekday missing or listed twice' USING ERRCODE = '22023'; END IF;
      v_seen := v_seen || v_wd;
      INSERT INTO public.staff_shift_pattern (org_id, branch_id, user_id, dentist_id, weekday, start_time, end_time, break_start, break_end, every_n_weeks, applies_from, created_by)
      VALUES (c_org, p_branch_id, p_user_id, p_dentist_id, v_wd, (e ->> 'start')::time, (e ->> 'end')::time, (e ->> 'break_start')::time, (e ->> 'break_end')::time,
              p_every_n_weeks, v_from, (ctx ->> 'user_id')::uuid);
      v_n := v_n + 1;
    END LOOP;
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    RETURN public._act_finish(ctx, 'team.set_pattern', c_org, p_branch_id, v_inputs, false, NULL, 'INVALID_INPUT', v_msg, NULL, NULL, 'staff_shift_pattern');
  END;
  RETURN public._act_finish(ctx, 'team.set_pattern', c_org, p_branch_id, v_inputs, true,
    jsonb_build_object('days', v_n, 'applies_from', v_from, 'every_n_weeks', p_every_n_weeks), NULL, NULL, NULL, NULL, 'staff_shift_pattern');
END $$;

-- 5. act_team_set_day --------------------------------------------------------------------------------------------------------------------------------------
-- kind: hours (different hours on a working day), off, extra (works a day the pattern says off), other_branch (works at p_branch_id that day). The row sits at p_branch_id.
-- hours / extra / other_branch need start and end (end after start). Replaces any change that person already has at this branch that day. Today or later only.
CREATE FUNCTION public.act_team_set_day(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_branch_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_kind text DEFAULT NULL,
                                        p_start time DEFAULT NULL, p_end time DEFAULT NULL, p_reason text DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb; v_inputs jsonb; c_org uuid; v_err jsonb; v_id uuid := gen_random_uuid(); v_code text; v_msg text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'branch_id', p_branch_id, 'date', p_date, 'kind', p_kind, 'start', p_start, 'end', p_end, 'reason', p_reason) || public._act_ctx_inputs(p_ctx, ctx);
  v_err := public._team_sched_check(ctx, p_user_id, p_dentist_id, p_branch_id);
  IF v_err IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'team.set_day', c_org, NULL, v_inputs, false, NULL, v_err ->> 'code', v_err ->> 'message', NULL, NULL, 'staff_shift_override');
  END IF;
  IF p_date IS NULL OR p_date < public._home_today() THEN
    RETURN public._act_finish(ctx, 'team.set_day', c_org, p_branch_id, v_inputs, false, NULL, 'PAST_DATE', 'Give a date that is today or later.', NULL, NULL, 'staff_shift_override');
  END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('hours', 'off', 'extra', 'other_branch')
     OR (p_kind = 'off' AND (p_start IS NOT NULL OR p_end IS NOT NULL))
     OR (p_kind <> 'off' AND (p_start IS NULL OR p_end IS NULL OR p_end <= p_start)) THEN
    RETURN public._act_finish(ctx, 'team.set_day', c_org, p_branch_id, v_inputs, false, NULL, 'INVALID_INPUT', 'kind must be hours, off, extra or other_branch; all but off need a start and an end after it.', NULL, NULL, 'staff_shift_override');
  END IF;
  BEGIN
    DELETE FROM public.staff_shift_override o WHERE o.org_id = c_org AND o.branch_id = p_branch_id AND o.date = p_date AND COALESCE(o.user_id, o.dentist_id) = COALESCE(p_user_id, p_dentist_id);
    INSERT INTO public.staff_shift_override (id, org_id, branch_id, user_id, dentist_id, date, kind, start_time, end_time, reason, created_by)
    VALUES (v_id, c_org, p_branch_id, p_user_id, p_dentist_id, p_date, p_kind, p_start, p_end, NULLIF(btrim(p_reason), ''), (ctx ->> 'user_id')::uuid);
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    RETURN public._act_finish(ctx, 'team.set_day', c_org, p_branch_id, v_inputs, false, NULL, v_code, v_msg, NULL, NULL, 'staff_shift_override');
  END;
  RETURN public._act_finish(ctx, 'team.set_day', c_org, p_branch_id, v_inputs, true, jsonb_build_object('date', p_date, 'kind', p_kind), NULL, NULL, v_id, NULL, 'staff_shift_override');
END $$;

-- 6. act_team_clear_day ------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_team_clear_day(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_branch_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb; v_inputs jsonb; c_org uuid; v_err jsonb; v_n int;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'branch_id', p_branch_id, 'date', p_date) || public._act_ctx_inputs(p_ctx, ctx);
  v_err := public._team_sched_check(ctx, p_user_id, p_dentist_id, p_branch_id);
  IF v_err IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'team.clear_day', c_org, NULL, v_inputs, false, NULL, v_err ->> 'code', v_err ->> 'message', NULL, NULL, 'staff_shift_override');
  END IF;
  IF p_date IS NULL OR p_date < public._home_today() THEN
    RETURN public._act_finish(ctx, 'team.clear_day', c_org, p_branch_id, v_inputs, false, NULL, 'PAST_DATE', 'Give a date that is today or later.', NULL, NULL, 'staff_shift_override');
  END IF;
  DELETE FROM public.staff_shift_override o WHERE o.org_id = c_org AND o.branch_id = p_branch_id AND o.date = p_date AND COALESCE(o.user_id, o.dentist_id) = COALESCE(p_user_id, p_dentist_id);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN public._act_finish(ctx, 'team.clear_day', c_org, p_branch_id, v_inputs, true, jsonb_build_object('date', p_date, 'removed', v_n), NULL, NULL, NULL, NULL, 'staff_shift_override');
END $$;

-- 7. act_team_copy_week ------------------------------------------------------------------------------------------------------------------------------------
-- Makes the week containing p_week resolve like the week before it, at one branch. For each person and day from today on whose hours differ: off (the day before had no shift),
-- extra (the day before had a shift, this day has none), other_branch (the day before was a visit here), else hours. Writes only the differences, so a second run writes nothing.
CREATE FUNCTION public.act_team_copy_week(p_branch_id uuid DEFAULT NULL, p_week date DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; v_org_b uuid; v_today date := public._home_today(); v_start date; r record; v_n int := 0; v_kind text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_start := COALESCE(p_week, v_today) - extract(dow FROM COALESCE(p_week, v_today))::int;
  v_inputs := jsonb_build_object('branch_id', p_branch_id, 'week', v_start) || public._act_ctx_inputs(p_ctx, ctx);
  IF ctx ->> 'kind' <> 'person' OR ctx ->> 'role' NOT IN ('manager', 'admin') THEN
    RETURN public._act_finish(ctx, 'team.copy_week', c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can change schedules.', NULL, NULL, 'staff_shift_override');
  END IF;
  SELECT b.org_id INTO v_org_b FROM public.branches b WHERE b.id = p_branch_id AND b.org_id = c_org;
  IF v_org_b IS NULL OR NOT public._act_in_scope(ctx, c_org, p_branch_id) THEN
    RETURN public._act_finish(ctx, 'team.copy_week', c_org, NULL, v_inputs, false, NULL, 'BRANCH_NOT_FOUND', 'Branch not found.', NULL, NULL, 'staff_shift_override');
  END IF;
  IF v_start + 6 < v_today THEN
    RETURN public._act_finish(ctx, 'team.copy_week', c_org, p_branch_id, v_inputs, false, NULL, 'PAST_DATE', 'That week is over.', NULL, NULL, 'staff_shift_override');
  END IF;

  FOR r IN
    WITH prev AS (SELECT (s.day + 7) AS d, s.user_id AS uid, s.dentist_id AS did, s.st, s.en, s.kind FROM public._team_shifts(c_org, ARRAY[p_branch_id], v_start - 7, 7) s),
         cur  AS (SELECT s.day AS d, s.user_id AS uid, s.dentist_id AS did, s.st, s.en FROM public._team_shifts(c_org, ARRAY[p_branch_id], v_start, 7) s),
         keys AS (SELECT d, uid, did FROM prev UNION SELECT d, uid, did FROM cur)
    SELECT k.d, k.uid, k.did, p.st AS pst, p.en AS pen, p.kind AS pkind, c.st AS cst
      FROM keys k LEFT JOIN prev p ON p.d = k.d AND COALESCE(p.uid, p.did) = COALESCE(k.uid, k.did)
                  LEFT JOIN cur c  ON c.d = k.d AND COALESCE(c.uid, c.did) = COALESCE(k.uid, k.did)
     WHERE k.d >= v_today AND (p.st, p.en) IS DISTINCT FROM (c.st, c.en)
  LOOP
    v_kind := CASE WHEN r.pst IS NULL THEN 'off' WHEN r.pkind = 'other_branch' THEN 'other_branch' WHEN r.cst IS NULL THEN 'extra' ELSE 'hours' END;
    DELETE FROM public.staff_shift_override o WHERE o.org_id = c_org AND o.branch_id = p_branch_id AND o.date = r.d AND COALESCE(o.user_id, o.dentist_id) = COALESCE(r.uid, r.did);
    INSERT INTO public.staff_shift_override (org_id, branch_id, user_id, dentist_id, date, kind, start_time, end_time, created_by)
    VALUES (c_org, p_branch_id, r.uid, r.did, r.d, v_kind, CASE WHEN v_kind = 'off' THEN NULL ELSE r.pst END, CASE WHEN v_kind = 'off' THEN NULL ELSE r.pen END, (ctx ->> 'user_id')::uuid);
    v_n := v_n + 1;
  END LOOP;
  RETURN public._act_finish(ctx, 'team.copy_week', c_org, p_branch_id, v_inputs, true, jsonb_build_object('week', v_start, 'written', v_n), NULL, NULL, NULL, NULL, 'staff_shift_override');
END $$;

-- 8. grants ------------------------------------------------------------------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.team_week(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.team_week(uuid, date) TO authenticated;
REVOKE ALL ON FUNCTION public.act_team_set_pattern(uuid, uuid, uuid, jsonb, date, int, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_team_set_pattern(uuid, uuid, uuid, jsonb, date, int, jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.act_team_set_day(uuid, uuid, uuid, date, text, time, time, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_team_set_day(uuid, uuid, uuid, date, text, time, time, text, jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.act_team_clear_day(uuid, uuid, uuid, date, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_team_clear_day(uuid, uuid, uuid, date, jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.act_team_copy_week(uuid, date, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_team_copy_week(uuid, date, jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public._team_shifts(uuid, uuid[], date, int) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public._team_sched_check(jsonb, uuid, uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;

INSERT INTO public.schema_migrations (version, name) VALUES ('034', 'team-schedule') ON CONFLICT DO NOTHING;

COMMIT;
