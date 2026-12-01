-- migration-037-team-people (CMD-195): the data behind the Team People screens (list, person, add, deactivate) and the is_active fix for the access helpers. No screens.
-- Brief: docs/briefs/CMD-195-team-people.md. Needs 011 (users.dentist_id, get_user_dentist_id), 012 (action layer), 025 (_home_scope, _home_today), 028 (team_day), 035 (_leave_may_manage).
-- NOT applied to production. Rollback: migration-037-rollback.sql. Claimed in Plane: provisional (lead).
--
-- WHAT
--   1. SECURITY FIX. get_user_role / get_user_org_id / get_user_branch_id / get_user_branch_ids / get_user_dentist_id read `users` without is_active, so a deactivated
--      login kept its role, org and branch (every policy keys on them) for as long as its session lived. They now return NULL / empty for an inactive user, and the
--      "own profile" policy needs an active row too. Same signatures, STABLE, SECURITY DEFINER, search_path set (CMD-200 / migration 039 wraps them next).
--      is_active NULL counts as active (the column is nullable, default true; every other check in the repo says `IS NOT FALSE`).
--   2. team_people(branch)            one call for the People list: every person (login or practitioner profile) with access, branch, active flag, login flag and today's
--                                     state (read from team_day, not copied). Manager: their branches; owner / viewer: the clinic. Others: 42501.
--   3. team_person_bookings(user,dentist)  a person's live bookings from today on (the Deactivate sheet's list). _team_future_booking_ids is the one rule behind it and
--                                     behind the "blocked while they have bookings" checks.
--   4. act_team_add_person            a manager or the owner adds a person WITHOUT a login: a `dentists` row (is_treatment_staff = "takes bookings"; false = Support).
--   5. act_team_update_profile        a manager or the owner edits name, title, gender, specialties, takes-bookings (a profile) or name, phone (a login).
--   6. act_team_deactivate / act_team_reactivate   OWNER ONLY. Deactivate is refused while the person has live bookings from today on, and for yourself.
--      A practitioner with a login is addressed by dentist_id and the login goes with them.
-- Not here (separate tickets): email invite, change access level, sign out other devices (service-role edge functions), moving bookings, last working day, phone for a person
-- with no login (dentists is readable by anon, so a phone column there would be public).
-- PINs: admin_reset_pin (022) is already owner only and logged; nothing changes.
-- Every write is one action_log row (ids and codes only, no names, no PIN). No API role writes users or dentists through a table grant for these changes.

BEGIN;

-- 1. the helpers ------------------------------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_user_role() RETURNS public.user_role
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT u.role FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE;
$$;
CREATE OR REPLACE FUNCTION public.get_user_org_id() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT u.org_id FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE;
$$;
CREATE OR REPLACE FUNCTION public.get_user_branch_id() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT u.branch_id FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE;
$$;
CREATE OR REPLACE FUNCTION public.get_user_branch_ids() RETURNS uuid[]
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT ARRAY(
    SELECT u.branch_id FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE AND u.branch_id IS NOT NULL
    UNION
    SELECT ub.branch_id FROM public.user_branches ub JOIN public.users u ON u.id = ub.user_id WHERE ub.user_id = auth.uid() AND u.is_active IS NOT FALSE
  );
$$;
CREATE OR REPLACE FUNCTION public.get_user_dentist_id() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT u.dentist_id FROM public.users u WHERE u.id = auth.uid() AND u.is_active IS NOT FALSE;
$$;

DROP POLICY "Users can read own profile" ON public.users;
CREATE POLICY "Users can read own profile" ON public.users FOR SELECT TO authenticated USING (id = (SELECT auth.uid()) AND is_active IS NOT FALSE);

-- 2. one rule: a person's live bookings from today on (a booking where they are the dentist, or one of its booking_dentists) ------------------------------------
CREATE FUNCTION public._team_future_booking_ids(p_dentist uuid) RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT b.id FROM public.bookings b
   WHERE b.date >= public._home_today() AND b.status::text IN ('Pending', 'Confirmed', 'In-Progress')
     AND (b.dentist_id = p_dentist OR EXISTS (SELECT 1 FROM public.booking_dentists bd WHERE bd.booking_id = b.id AND bd.dentist_id = p_dentist))
$$;

-- is this login inside the actor's reach? (owner / viewer: the clinic; manager: the branches they run)
CREATE FUNCTION public._team_user_in_scope(p_ctx jsonb, p_user uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.users u
     WHERE u.id = p_user AND u.org_id = (p_ctx ->> 'org_id')::uuid
       AND ((p_ctx ->> 'role') IN ('admin', 'admin_viewer')
            OR COALESCE(p_ctx -> 'branch_ids', '[]'::jsonb) ? u.branch_id::text
            OR EXISTS (SELECT 1 FROM public.user_branches ub WHERE ub.user_id = u.id AND COALESCE(p_ctx -> 'branch_ids', '[]'::jsonb) ? ub.branch_id::text)))
$$;

-- 3. team_people --------------------------------------------------------------------------------------------------------------------------------------------
-- person_kind: 'profile' = a practitioner / support profile (a dentists row; has_login says whether a login is linked, access is that login's level), 'login' = a login with
-- no profile. A person with a login AND a profile is ONE row (the profile), like team_day. title = dentists."position" (a login-only person has none). takes_bookings: the
-- profile's is_treatment_staff. Owners and viewers work at every branch, so they show under every branch filter. state / shift_* / leave_kind / late_minutes: team_day today
-- (NULL when the person has no shift, leave or check-in today). An inactive person is listed (is_active false): the screen hides them behind "Show deactivated".
CREATE FUNCTION public.team_people(p_branch uuid DEFAULT NULL)
RETURNS TABLE (person_kind text, user_id uuid, dentist_id uuid, name text, access text, title text, takes_bookings boolean, has_login boolean, branch_id uuid, branch_name text,
               email text, phone text, is_active boolean, gender text, specialties text[], joined date, state text, shift_start time, shift_end time, leave_kind text, late_minutes integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id(); v_scope uuid[];
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role IS NULL OR v_role NOT IN ('manager', 'admin', 'admin_viewer') THEN
    RAISE EXCEPTION 'team: managers, the owner and viewers only' USING ERRCODE = '42501';
  END IF;
  v_scope := public._home_scope(p_branch);
  RETURN QUERY
  WITH td AS (
    SELECT DISTINCT ON (COALESCE(t.user_id, t.dentist_id)) t.user_id AS tu, t.dentist_id AS tdn, t.state AS st, t.shift_start AS ss, t.shift_end AS se, t.leave_kind AS lk, t.late_minutes AS lm
      FROM public.team_day(p_branch) t ORDER BY COALESCE(t.user_id, t.dentist_id), (t.shift_start IS NULL), t.branch_id),
  ppl AS (
    SELECT 'profile'::text AS k, lg.id AS uid, d.id AS did, d.name AS nm, lg.role::text AS acc, d."position" AS ttl, COALESCE(d.is_treatment_staff, true) AS tb, (lg.id IS NOT NULL) AS hl,
           d.branch_id AS bid, lg.email AS em, lg.phone AS ph, d.is_active AS act, d.gender AS gd, COALESCE(d.specialties, '{}') AS sp, d.created_at::date AS jn
      FROM public.dentists d LEFT JOIN LATERAL (SELECT x.id, x.role, x.email, x.phone FROM public.users x WHERE x.dentist_id = d.id AND x.org_id = v_org ORDER BY x.created_at LIMIT 1) lg ON true
     WHERE d.org_id = v_org AND d.branch_id = ANY (v_scope)
    UNION ALL
    SELECT 'login', u.id, NULL::uuid, u.full_name, u.role::text, NULL::text, false, true, u.branch_id, u.email, u.phone, COALESCE(u.is_active, true), NULL::text, '{}'::text[], u.created_at::date
      FROM public.users u
     WHERE u.org_id = v_org AND u.dentist_id IS NULL
       AND (u.role::text IN ('admin', 'admin_viewer') OR u.branch_id = ANY (v_scope)
            OR EXISTS (SELECT 1 FROM public.user_branches ub WHERE ub.user_id = u.id AND ub.branch_id = ANY (v_scope))))
  SELECT p.k, p.uid, p.did, p.nm, p.acc, p.ttl, p.tb, p.hl, p.bid, b.name, p.em, p.ph, p.act, p.gd, p.sp, p.jn, td.st, td.ss, td.se, td.lk, td.lm
    FROM ppl p LEFT JOIN public.branches b ON b.id = p.bid
    LEFT JOIN td ON (p.k = 'login' AND td.tu = p.uid) OR (p.k = 'profile' AND td.tdn = p.did)
   ORDER BY b.name NULLS LAST, p.nm;
END $$;

-- 4. team_person_bookings -------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.team_person_bookings(p_user uuid DEFAULT NULL, p_dentist uuid DEFAULT NULL)
RETURNS TABLE (booking_id uuid, booking_date date, start_time time, patient text, treatment text, status text, branch_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_role text := public.get_user_role()::text; v_org uuid := public.get_user_org_id(); v_d uuid := p_dentist;
BEGIN
  IF auth.uid() IS NULL OR v_org IS NULL OR v_role IS NULL THEN RAISE EXCEPTION 'team: signed-in staff only' USING ERRCODE = '42501'; END IF;
  IF v_role NOT IN ('manager', 'admin', 'admin_viewer') THEN RETURN; END IF;
  IF v_d IS NULL AND p_user IS NOT NULL THEN SELECT u.dentist_id INTO v_d FROM public.users u WHERE u.id = p_user AND u.org_id = v_org; END IF;
  IF v_d IS NULL OR NOT EXISTS (SELECT 1 FROM public.dentists d WHERE d.id = v_d AND d.org_id = v_org AND d.branch_id = ANY (public._home_scope(NULL))) THEN RETURN; END IF;
  RETURN QUERY
  SELECT b.id, b.date, b.start_time, b.customer_name, COALESCE(b.treatment_name_snapshot, t.name), b.status::text, b.branch_id
    FROM public.bookings b LEFT JOIN public.treatments t ON t.id = b.treatment_id
   WHERE b.id IN (SELECT public._team_future_booking_ids(v_d))
   ORDER BY b.date, b.start_time
   LIMIT 500;
END $$;

-- 5. act_team_add_person -----------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.act_team_add_person(p_name text DEFAULT NULL, p_branch_id uuid DEFAULT NULL, p_title text DEFAULT NULL, p_gender text DEFAULT NULL,
                                           p_specialties text[] DEFAULT '{}', p_takes_bookings boolean DEFAULT false, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; v_name text := btrim(p_name); v_title text := NULLIF(btrim(p_title), ''); v_id uuid; v_order int;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('branch_id', p_branch_id, 'takes_bookings', p_takes_bookings) || public._act_ctx_inputs(p_ctx, ctx);   -- ids and flags only: no name
  IF ctx ->> 'kind' <> 'person' OR ctx ->> 'role' NOT IN ('manager', 'admin') THEN
    RETURN public._act_finish(ctx, 'team.add_person', c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can add a person.', NULL, NULL, 'dentists');
  END IF;
  IF p_branch_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.branches b WHERE b.id = p_branch_id AND b.org_id = c_org) OR NOT public._act_in_scope(ctx, c_org, p_branch_id) THEN
    RETURN public._act_finish(ctx, 'team.add_person', c_org, NULL, v_inputs, false, NULL, 'BRANCH_NOT_FOUND', 'Branch not found.', NULL, NULL, 'dentists');
  END IF;
  IF v_name IS NULL OR v_name = '' OR length(v_name) > 120 OR length(COALESCE(v_title, '')) > 80 OR p_gender IS NULL OR p_gender NOT IN ('Male', 'Female')
     OR p_takes_bookings IS NULL OR COALESCE(array_length(p_specialties, 1), 0) > 20
     OR EXISTS (SELECT 1 FROM unnest(COALESCE(p_specialties, '{}')) s WHERE s IS NULL OR btrim(s) = '' OR length(s) > 60) THEN
    RETURN public._act_finish(ctx, 'team.add_person', c_org, p_branch_id, v_inputs, false, NULL, 'INVALID_INPUT',
      'Give a name (up to 120 characters), a gender (Male or Female), a title of up to 80 characters, and at most 20 specialties of up to 60.', NULL, NULL, 'dentists');
  END IF;
  SELECT COALESCE(max(d.display_order), 0) + 1 INTO v_order FROM public.dentists d WHERE d.branch_id = p_branch_id;
  INSERT INTO public.dentists (org_id, branch_id, name, gender, "position", specialties, is_treatment_staff, is_active, display_order)
  VALUES (c_org, p_branch_id, v_name, p_gender, v_title, COALESCE(p_specialties, '{}'), p_takes_bookings, true, v_order) RETURNING id INTO v_id;
  RETURN public._act_finish(ctx, 'team.add_person', c_org, p_branch_id, v_inputs, true, jsonb_build_object('dentist_id', v_id), NULL, NULL, v_id, NULL, 'dentists');
END $$;

-- 6. act_team_update_profile ----------------------------------------------------------------------------------------------------------------------------------------
-- Give exactly one of p_user_id (a login with no profile: name, phone) and p_dentist_id (a profile: name, title, gender, specialties, takes bookings; a linked login follows the
-- name, and the phone goes to that login). A parameter left NULL is left alone; a title of '' clears it. A manager may not edit a manager, an owner, a viewer or themself
-- (the 035 rule); the owner may edit anyone. Turning "takes bookings" OFF is refused while the person has live bookings from today on.
CREATE FUNCTION public.act_team_update_profile(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_name text DEFAULT NULL, p_title text DEFAULT NULL, p_gender text DEFAULT NULL,
                                               p_specialties text[] DEFAULT NULL, p_phone text DEFAULT NULL, p_takes_bookings boolean DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_inputs jsonb; c_org uuid; c_user uuid; d public.dentists; u public.users; v_name text := btrim(p_name); v_phone text := NULLIF(btrim(p_phone), ''); v_n int; v_branch uuid;
  c_act constant text := 'team.update_profile';
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; c_user := (ctx ->> 'user_id')::uuid;
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'takes_bookings', p_takes_bookings) || public._act_ctx_inputs(p_ctx, ctx);
  IF ctx ->> 'kind' <> 'person' OR ctx ->> 'role' NOT IN ('manager', 'admin') THEN
    RETURN public._act_finish(ctx, c_act, c_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can edit a profile.', NULL, NULL, 'dentists');
  END IF;
  IF (p_user_id IS NULL) = (p_dentist_id IS NULL) THEN
    RETURN public._act_finish(ctx, c_act, c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'Give exactly one of user_id and dentist_id.', NULL, NULL, 'dentists');
  END IF;
  IF (p_name IS NOT NULL AND (v_name = '' OR length(v_name) > 120)) OR length(COALESCE(p_title, '')) > 80 OR (p_gender IS NOT NULL AND p_gender NOT IN ('Male', 'Female'))
     OR COALESCE(array_length(p_specialties, 1), 0) > 20 OR (v_phone IS NOT NULL AND v_phone !~ '^\+?[0-9][0-9 ()-]{5,19}$')
     OR (p_specialties IS NOT NULL AND EXISTS (SELECT 1 FROM unnest(p_specialties) s WHERE s IS NULL OR btrim(s) = '' OR length(s) > 60)) THEN
    RETURN public._act_finish(ctx, c_act, c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'Check the name, title, gender, specialties and phone number.', NULL, NULL, 'dentists');
  END IF;

  IF p_dentist_id IS NOT NULL THEN
    SELECT * INTO d FROM public.dentists x WHERE x.id = p_dentist_id AND x.org_id = c_org FOR UPDATE;
    IF d.id IS NULL OR NOT public._act_in_scope(ctx, c_org, d.branch_id) THEN
      RETURN public._act_finish(ctx, c_act, c_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Person not found.', NULL, NULL, 'dentists');
    END IF;
    IF NOT public._leave_may_manage(ctx ->> 'role', c_user, NULL, d.id) THEN
      RETURN public._act_finish(ctx, c_act, c_org, d.branch_id, v_inputs, false, NULL, 'FORBIDDEN', 'You cannot edit this person.', d.id, NULL, 'dentists');
    END IF;
    IF p_takes_bookings IS NOT DISTINCT FROM false AND COALESCE(d.is_treatment_staff, true) THEN
      SELECT count(*) INTO v_n FROM public._team_future_booking_ids(d.id);
      IF v_n > 0 THEN
        RETURN public._act_finish(ctx, c_act, c_org, d.branch_id, v_inputs, false, NULL, 'HAS_BOOKINGS',
          format('%s booking(s) from today on are with this person. Move or cancel them first.', v_n), d.id, NULL, 'dentists');
      END IF;
    END IF;
    UPDATE public.dentists SET name = COALESCE(v_name, name), "position" = CASE WHEN p_title IS NULL THEN "position" ELSE NULLIF(btrim(p_title), '') END, gender = COALESCE(p_gender, gender),
           specialties = COALESCE(p_specialties, specialties), is_treatment_staff = COALESCE(p_takes_bookings, is_treatment_staff) WHERE id = d.id;
    IF v_name IS NOT NULL OR v_phone IS NOT NULL THEN
      UPDATE public.users SET full_name = COALESCE(v_name, full_name), phone = COALESCE(v_phone, phone) WHERE dentist_id = d.id AND org_id = c_org;
    END IF;
    RETURN public._act_finish(ctx, c_act, c_org, d.branch_id, v_inputs, true, jsonb_build_object('dentist_id', d.id), NULL, NULL, d.id, NULL, 'dentists');
  END IF;

  SELECT * INTO u FROM public.users x WHERE x.id = p_user_id AND x.org_id = c_org FOR UPDATE;
  IF u.id IS NULL OR NOT public._team_user_in_scope(ctx, u.id) THEN
    RETURN public._act_finish(ctx, c_act, c_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Person not found.', NULL, NULL, 'users');
  END IF;
  v_branch := u.branch_id;
  IF u.dentist_id IS NOT NULL THEN
    RETURN public._act_finish(ctx, c_act, c_org, v_branch, v_inputs, false, NULL, 'INVALID_INPUT', 'This person has a profile: use dentist_id.', u.id, NULL, 'users');
  END IF;
  IF p_title IS NOT NULL OR p_gender IS NOT NULL OR p_specialties IS NOT NULL OR p_takes_bookings IS NOT NULL THEN
    RETURN public._act_finish(ctx, c_act, c_org, v_branch, v_inputs, false, NULL, 'INVALID_INPUT', 'A login with no profile has only a name and a phone number.', u.id, NULL, 'users');
  END IF;
  IF NOT public._leave_may_manage(ctx ->> 'role', c_user, u.id, NULL) THEN
    RETURN public._act_finish(ctx, c_act, c_org, v_branch, v_inputs, false, NULL, 'FORBIDDEN', 'You cannot edit this person.', u.id, NULL, 'users');
  END IF;
  UPDATE public.users SET full_name = COALESCE(v_name, full_name), phone = COALESCE(v_phone, phone) WHERE id = u.id;
  RETURN public._act_finish(ctx, c_act, c_org, v_branch, v_inputs, true, jsonb_build_object('user_id', u.id), NULL, NULL, u.id, NULL, 'users');
END $$;

-- 7. deactivate / reactivate: OWNER ONLY ------------------------------------------------------------------------------------------------------------------------------
-- A profile is addressed by dentist_id and its linked login goes with it; a login with no profile by user_id. Deactivate is refused for yourself and while the person has live
-- bookings from today on (code HAS_BOOKINGS, the count is in the message; team_person_bookings lists them). The deactivated login loses access at once (section 1).
-- Known limit: a booking made between the check and the update is not caught (the row lock is on the person, not on bookings).
CREATE FUNCTION public._team_set_active(p_ctx jsonb, p_action text, p_user uuid, p_dentist uuid, p_active boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_org uuid := (p_ctx ->> 'org_id')::uuid; v_me uuid := (p_ctx ->> 'user_id')::uuid; v_inputs jsonb := jsonb_build_object('user_id', p_user, 'dentist_id', p_dentist); d public.dentists; u public.users;
  v_n int; v_branch uuid; v_tbl text := CASE WHEN p_dentist IS NOT NULL THEN 'dentists' ELSE 'users' END; v_id uuid := COALESCE(p_dentist, p_user);
BEGIN
  v_inputs := v_inputs || public._act_ctx_inputs(NULL, p_ctx);
  IF p_ctx ->> 'kind' <> 'person' OR p_ctx ->> 'role' <> 'admin' THEN
    RETURN public._act_finish(p_ctx, p_action, v_org, NULL, v_inputs, false, NULL, 'FORBIDDEN', 'Only the owner can deactivate or reactivate a person.', NULL, NULL, v_tbl);
  END IF;
  IF (p_user IS NULL) = (p_dentist IS NULL) THEN
    RETURN public._act_finish(p_ctx, p_action, v_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'Give exactly one of user_id and dentist_id.', NULL, NULL, v_tbl);
  END IF;
  IF p_dentist IS NOT NULL THEN
    SELECT * INTO d FROM public.dentists x WHERE x.id = p_dentist AND x.org_id = v_org FOR UPDATE;
    IF d.id IS NULL THEN RETURN public._act_finish(p_ctx, p_action, v_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Person not found.', NULL, NULL, v_tbl); END IF;
    v_branch := d.branch_id;
    IF EXISTS (SELECT 1 FROM public.users x WHERE x.id = v_me AND x.dentist_id = d.id) THEN
      RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, false, NULL, 'SELF', 'You cannot deactivate yourself.', d.id, NULL, v_tbl);
    END IF;
    IF d.is_active = p_active THEN
      RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, false, NULL, 'NO_CHANGE', CASE WHEN p_active THEN 'Already active.' ELSE 'Already deactivated.' END, d.id, NULL, v_tbl);
    END IF;
    IF NOT p_active THEN
      SELECT count(*) INTO v_n FROM public._team_future_booking_ids(d.id);
      IF v_n > 0 THEN
        RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, false, NULL, 'HAS_BOOKINGS', format('%s booking(s) from today on are with this person. Move or cancel them first.', v_n), d.id, NULL, v_tbl);
      END IF;
    END IF;
    UPDATE public.dentists SET is_active = p_active WHERE id = d.id;
    UPDATE public.users SET is_active = p_active WHERE dentist_id = d.id AND org_id = v_org;
  ELSE
    SELECT * INTO u FROM public.users x WHERE x.id = p_user AND x.org_id = v_org FOR UPDATE;
    IF u.id IS NULL THEN RETURN public._act_finish(p_ctx, p_action, v_org, NULL, v_inputs, false, NULL, 'PERSON_NOT_FOUND', 'Person not found.', NULL, NULL, v_tbl); END IF;
    v_branch := u.branch_id;
    IF u.dentist_id IS NOT NULL THEN
      RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, false, NULL, 'INVALID_INPUT', 'This person has a profile: use dentist_id.', u.id, NULL, v_tbl);
    END IF;
    IF u.id = v_me THEN RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, false, NULL, 'SELF', 'You cannot deactivate yourself.', u.id, NULL, v_tbl); END IF;
    IF COALESCE(u.is_active, true) = p_active THEN
      RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, false, NULL, 'NO_CHANGE', CASE WHEN p_active THEN 'Already active.' ELSE 'Already deactivated.' END, u.id, NULL, v_tbl);
    END IF;
    UPDATE public.users SET is_active = p_active WHERE id = u.id;
  END IF;
  RETURN public._act_finish(p_ctx, p_action, v_org, v_branch, v_inputs, true, jsonb_build_object('active', p_active), NULL, NULL, v_id, NULL, v_tbl);
END $$;

CREATE FUNCTION public.act_team_deactivate(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb := public._act_resolve(p_ctx);
BEGIN
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  RETURN public._team_set_active(ctx, 'team.deactivate', p_user_id, p_dentist_id, false);
END $$;

CREATE FUNCTION public.act_team_reactivate(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb := public._act_resolve(p_ctx);
BEGIN
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  RETURN public._team_set_active(ctx, 'team.reactivate', p_user_id, p_dentist_id, true);
END $$;

-- 8. grants -------------------------------------------------------------------------------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public._team_future_booking_ids(uuid), public._team_user_in_scope(jsonb, uuid), public._team_set_active(jsonb, text, uuid, uuid, boolean)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.team_people(uuid), public.team_person_bookings(uuid, uuid),
  public.act_team_add_person(text, uuid, text, text, text[], boolean, jsonb), public.act_team_update_profile(uuid, uuid, text, text, text, text[], text, boolean, jsonb),
  public.act_team_deactivate(uuid, uuid, jsonb), public.act_team_reactivate(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.team_people(uuid), public.team_person_bookings(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.act_team_add_person(text, uuid, text, text, text[], boolean, jsonb), public.act_team_update_profile(uuid, uuid, text, text, text, text[], text, boolean, jsonb),
  public.act_team_deactivate(uuid, uuid, jsonb), public.act_team_reactivate(uuid, uuid, jsonb) TO authenticated, service_role;

INSERT INTO public.schema_migrations (version, name) VALUES ('037', 'team-people') ON CONFLICT DO NOTHING;

COMMIT;
