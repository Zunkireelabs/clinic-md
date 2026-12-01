-- migration-038-team-attendance (CMD-196, part 1: data). Needs 028 (team_day, leave_request, attendance), 012/016 (action layer, undo 'restore'), 034/035 not required.
-- Provisionally claimed in Plane (CMD-196). Apply to prod BEFORE the code that needs it reaches main. Rollback: migration-038-rollback.sql (drops the new columns: their data is lost).
--
-- 1. attendance.source / marked_by, dentist_attendance.source: how a check-in happened ('desk_pin', 'phone', 'manager') and who marked it. Nullable: old rows show no source.
--    Nothing in the repo inserts into `attendance` today (no desk PIN or phone flow yet: CMD-194); the one writer of dentist_attendance (api.js, the manager's Attendance panel)
--    now sends source = 'manager'. The two new actions below set it too.
-- 2. attendance_note: one note per person per day, for ANY row (also a person with no check-in, who has no attendance row to hold it). Written only by act_attendance_add_note.
-- 3. The state rule, once: _team_state / _team_late, and one date-range core, _team_range. team_day (single date) and team_month (a range) are both thin readers of it, so a
--    day's state in the month grid can never differ from team_day. team_day gets 3 more columns (source, marked_by_name, note); the rest is unchanged.
-- 4. Writes, each one action_log row, each undoable (undo kind 'restore', 24 hours) and each only for today and the past 7 days (Kathmandu):
--      act_attendance_mark_present(user|dentist, date, time, branch)   check a person in as the manager (source 'manager')
--      act_attendance_add_note(user|dentist, date, note, branch)       set the day's note
--      act_attendance_mark_leave(...)                                  028's action, now with the 7-day window and an undo (undo cancels the leave)
--    Who: a manager (their branches) and the owner. admin_viewer, front desk, practitioners and agents are refused. act_undo is untouched: _agent_snap / _agent_apply learn the
--    four tables, and the 'restore' undo already requires admin or (min_role manager and a manager).
--    Known limit: an undo may run up to 24 h after the action, so it can touch a day that has since left the 7-day window (it only undoes what the action did).
BEGIN;

-- 1. columns ----------------------------------------------------------------------------------------------------------------------------------------------------
ALTER TABLE public.attendance
  ADD COLUMN source    text CHECK (source IN ('desk_pin', 'phone', 'manager')),
  ADD COLUMN marked_by uuid REFERENCES public.users (id) ON DELETE SET NULL;
ALTER TABLE public.dentist_attendance
  ADD COLUMN source text CHECK (source IN ('desk_pin', 'phone', 'manager'));
CREATE INDEX idx_attendance_branch_date ON public.attendance (branch_id, date);   -- the month read filters by branch and a date range

-- 2. notes ------------------------------------------------------------------------------------------------------------------------------------------------------
CREATE TABLE public.attendance_note (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id     uuid NOT NULL,
  branch_id  uuid NOT NULL,
  user_id    uuid,
  dentist_id uuid,
  date       date NOT NULL,
  note       text NOT NULL CHECK (char_length(btrim(note)) BETWEEN 1 AND 500),
  written_by uuid,
  written_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT an_one_person CHECK ((user_id IS NULL) <> (dentist_id IS NULL)),
  FOREIGN KEY (branch_id, org_id)  REFERENCES public.branches (id, org_id) ON DELETE CASCADE,
  FOREIGN KEY (user_id, org_id)    REFERENCES public.users (id, org_id)    ON DELETE CASCADE,
  FOREIGN KEY (dentist_id, org_id) REFERENCES public.dentists (id, org_id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX an_person_date ON public.attendance_note (COALESCE(user_id, dentist_id), date);
CREATE TRIGGER an_person_guard BEFORE INSERT OR UPDATE OF user_id ON public.attendance_note FOR EACH ROW EXECUTE FUNCTION public._team_person_guard();
ALTER TABLE public.attendance_note ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.attendance_note FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.attendance_note TO authenticated, service_role;
CREATE POLICY an_read ON public.attendance_note FOR SELECT TO authenticated USING (
  org_id = (SELECT public.get_user_org_id()) AND (
    (SELECT public.get_user_role()::text) IN ('admin', 'admin_viewer')
    OR ((SELECT public.get_user_role()::text) = 'manager' AND branch_id = ANY ((SELECT public.get_user_branch_ids())::uuid[]))
    OR user_id = (SELECT auth.uid()) OR (dentist_id IS NOT NULL AND dentist_id = (SELECT public.get_user_dentist_id()))));

-- 3. the state rule, once ---------------------------------------------------------------------------------------------------------------------------------------
-- Both are 028's CASE, moved here unchanged (v_date -> p_date, v_today -> p_today, v_now -> p_now, d.x -> p_x).
CREATE FUNCTION public._team_state(p_date date, p_today date, p_now timestamptz, p_lid uuid, p_lp text, p_ost text, p_is_off boolean, p_present boolean,
                                   p_st time, p_ci timestamptz, p_due timestamptz, p_mid_ts timestamptz, p_grace integer) RETURNS text
    LANGUAGE sql IMMUTABLE SET search_path = public
    AS $$
  SELECT CASE
    WHEN (p_lid IS NOT NULL AND (p_lp = 'full' OR p_date <> p_today OR (p_lp = 'morning' AND p_now < p_mid_ts) OR (p_lp = 'afternoon' AND p_now >= p_mid_ts)))
         OR p_ost IN ('Leave', 'Annual Leave', 'Sick Leave') THEN 'on_leave'
    WHEN p_is_off OR p_ost = 'Day Off' THEN 'day_off'
    WHEN p_ost = 'Absent' THEN 'absent'
    WHEN p_present THEN CASE WHEN p_st IS NULL OR p_ci IS NULL THEN CASE WHEN p_st IS NULL THEN 'checked_in' ELSE 'on_time' END
                             WHEN p_ci > p_due + make_interval(mins => p_grace) THEN 'late' ELSE 'on_time' END
    WHEN p_st IS NULL THEN 'day_off'
    WHEN p_now > p_due + make_interval(mins => p_grace) THEN 'not_checked_in'
    ELSE 'not_due_yet'
  END $$;

CREATE FUNCTION public._team_late(p_present boolean, p_st time, p_ci timestamptz, p_due timestamptz, p_grace integer) RETURNS integer
    LANGUAGE sql IMMUTABLE SET search_path = public
    AS $$ SELECT CASE WHEN p_present AND p_st IS NOT NULL AND p_ci > p_due + make_interval(mins => p_grace) THEN floor(extract(epoch FROM p_ci - p_due) / 60)::int END $$;

-- the date-range core. 028's team_day body with the one date turned into a list of days. p_scope = the branches the caller may see (from _home_scope).
-- Who is returned (everyone for manager / admin / admin_viewer, only yourself otherwise) is decided here, as in 028. The phone is NOT gated here: team_day does that.
CREATE FUNCTION public._team_range(p_scope uuid[], p_from date, p_to date)
RETURNS TABLE (person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, phone text, day date, shift_start time, shift_end time, shift_source text,
               leave_id uuid, leave_kind text, leave_part text, checked_in_at timestamptz, checked_out_at timestamptz, state text, late_minutes integer,
               source text, marked_by_name text, note text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_org uuid := public.get_user_org_id(); v_today date := public._home_today();
  v_me uuid := auth.uid(); v_me_d uuid := public.get_user_dentist_id(); v_now timestamptz := now();
  v_all boolean := public.get_user_role()::text IN ('manager', 'admin', 'admin_viewer');
  v_grace int := COALESCE((SELECT t.late_grace_minutes FROM public.team_rules t WHERE t.org_id = public.get_user_org_id()), 10);
BEGIN
  RETURN QUERY
  WITH
  days AS (SELECT (p_from + i)::date AS d FROM generate_series(0, p_to - p_from) AS i),
  people AS (
    SELECT 'user'::text AS kind, u.id AS uid, NULL::uuid AS did, u.full_name AS nm, u.role::text AS rl, u.phone AS ph
      FROM public.users u WHERE u.org_id = v_org AND u.is_active IS NOT FALSE AND u.dentist_id IS NULL
    UNION ALL
    SELECT 'dentist', NULL::uuid, d.id, d.name, COALESCE(d."position", 'dentist'), (SELECT x.phone FROM public.users x WHERE x.dentist_id = d.id AND x.org_id = v_org)
      FROM public.dentists d WHERE d.org_id = v_org AND d.is_active),
  pat_valid AS (
    SELECT DISTINCT ON (s.branch_id, COALESCE(s.user_id, s.dentist_id), dd.d) dd.d AS d, s.branch_id AS bid, s.user_id AS uid, s.dentist_id AS did,
           s.start_time AS st, s.end_time AS en, s.every_n_weeks AS n, s.applies_from AS af
      FROM days dd
      JOIN public.staff_shift_pattern s ON s.org_id = v_org AND s.branch_id = ANY (p_scope) AND s.weekday = extract(dow FROM dd.d)::int
                                       AND s.applies_from <= dd.d AND (s.applies_to IS NULL OR s.applies_to >= dd.d)
     ORDER BY s.branch_id, COALESCE(s.user_id, s.dentist_id), dd.d, s.applies_from DESC),
  pat AS (
    SELECT p.* FROM pat_valid p
     WHERE ((p.d - (p.af - extract(dow FROM p.af)::int)) / 7) % p.n = 0
       AND NOT EXISTS (SELECT 1 FROM public.staff_shift_override o WHERE o.org_id = v_org AND o.date = p.d AND o.kind = 'other_branch' AND o.branch_id <> p.bid
                          AND COALESCE(o.user_id, o.dentist_id) = COALESCE(p.uid, p.did))),
  ovr AS (
    SELECT o.date AS d, o.branch_id AS bid, o.user_id AS uid, o.dentist_id AS did, o.kind, o.start_time AS st, o.end_time AS en
      FROM public.staff_shift_override o WHERE o.org_id = v_org AND o.branch_id = ANY (p_scope) AND o.date BETWEEN p_from AND p_to),
  shift AS (
    SELECT COALESCE(o.d, p.d) AS d, COALESCE(o.bid, p.bid) AS bid, COALESCE(o.uid, p.uid) AS uid, COALESCE(o.did, p.did) AS did,
           CASE WHEN o.bid IS NULL THEN p.st WHEN o.kind = 'off' THEN NULL ELSE o.st END AS st,
           CASE WHEN o.bid IS NULL THEN p.en WHEN o.kind = 'off' THEN NULL ELSE o.en END AS en,
           CASE WHEN o.bid IS NULL THEN 'pattern' ELSE 'override' END AS src, COALESCE(o.kind = 'off', false) AS is_off
      FROM pat p FULL JOIN ovr o ON o.d = p.d AND o.bid = p.bid AND COALESCE(o.uid, o.did) = COALESCE(p.uid, p.did)),
  lv AS (
    SELECT DISTINCT ON (COALESCE(l.user_id, l.dentist_id), dd.d) dd.d AS d, l.id AS lid, l.user_id AS uid, l.dentist_id AS did, l.kind AS lk, l.part AS lp, l.branch_id AS bid
      FROM days dd
      JOIN public.leave_request l ON l.org_id = v_org AND l.status = 'approved' AND dd.d BETWEEN l.from_date AND l.to_date
     ORDER BY COALESCE(l.user_id, l.dentist_id), dd.d, l.id),
  att AS (
    SELECT a.user_id AS uid, NULL::uuid AS did, a.date AS d, a.branch_id AS bid, a.check_in AS ci, a.check_out AS co, true AS present, NULL::text AS ost,
           a.source AS src, a.marked_by AS mb, NULL::text AS nt
      FROM public.attendance a WHERE a.date BETWEEN p_from AND p_to AND a.branch_id = ANY (p_scope)
    UNION ALL
    SELECT NULL::uuid, x.dentist_id, x.date, x.branch_id, x.check_in_time, x.check_out_time, x.status::text IN ('Present', '1st-Half Day', '2nd-Half Day') OR x.check_in_time IS NOT NULL,
           x.status::text, x.source, x.marked_by, x.notes
      FROM (SELECT DISTINCT ON (da.dentist_id, da.date) da.* FROM public.dentist_attendance da WHERE da.date BETWEEN p_from AND p_to AND da.branch_id = ANY (p_scope)
             ORDER BY da.dentist_id, da.date, da.created_at DESC) x),
  keys AS (
    SELECT s.d, s.bid, s.uid, s.did FROM shift s
    UNION SELECT a.d, a.bid, a.uid, a.did FROM att a
    UNION SELECT l.d, l.bid, l.uid, l.did FROM lv l WHERE l.bid = ANY (p_scope)),
  base AS (
    SELECT k.d, k.bid, pe.kind, pe.uid, pe.did, pe.nm, pe.rl, pe.ph, s.st, s.en, s.src, COALESCE(s.is_off, false) AS is_off,
           l.lid, l.lk, l.lp, a.ci, a.co, COALESCE(a.present, false) AS present, a.ost, a.src AS asrc, a.mb, a.nt,
           CASE WHEN s.st IS NULL THEN NULL ELSE s.st + (s.en - s.st) / 2 END AS mid
      FROM keys k
      JOIN people pe ON (pe.uid IS NOT NULL AND pe.uid = k.uid) OR (pe.did IS NOT NULL AND pe.did = k.did)
      LEFT JOIN shift s ON s.d = k.d AND s.bid = k.bid AND COALESCE(s.uid, s.did) = COALESCE(k.uid, k.did)
      LEFT JOIN lv l ON l.d = k.d AND COALESCE(l.uid, l.did) = COALESCE(k.uid, k.did)
      LEFT JOIN LATERAL (SELECT z.* FROM att z WHERE z.d = k.d AND COALESCE(z.uid, z.did) = COALESCE(k.uid, k.did) ORDER BY z.ci DESC NULLS LAST LIMIT 1) a ON true
     WHERE v_all OR (pe.uid IS NOT NULL AND pe.uid = v_me) OR (pe.did IS NOT NULL AND pe.did = v_me_d)),
  due AS (
    SELECT b.*,
           CASE WHEN b.lp = 'morning' THEN b.mid ELSE b.st END AS est,
           ((b.d + CASE WHEN b.lp = 'morning' THEN b.mid ELSE b.st END) AT TIME ZONE 'Asia/Kathmandu') AS due_ts,
           ((b.d + b.mid) AT TIME ZONE 'Asia/Kathmandu') AS mid_ts
      FROM base b)
  SELECT d.kind, d.uid, d.did, d.nm, d.rl, d.bid, d.ph, d.d,
         d.est, CASE WHEN d.lp = 'afternoon' THEN d.mid ELSE d.en END, d.src, d.lid,
         COALESCE(d.lk, CASE d.ost WHEN 'Annual Leave' THEN 'annual' WHEN 'Sick Leave' THEN 'sick' WHEN 'Leave' THEN 'other' END), d.lp,
         d.ci, d.co,
         public._team_state(d.d, v_today, v_now, d.lid, d.lp, d.ost, d.is_off, d.present, d.st, d.ci, d.due_ts, d.mid_ts, v_grace),
         public._team_late(d.present, d.st, d.ci, d.due_ts, v_grace),
         d.asrc,
         CASE WHEN d.mb IS NOT NULL THEN (SELECT x.full_name FROM public.users x WHERE x.id = d.mb) END,
         COALESCE((SELECT n.note FROM public.attendance_note n WHERE COALESCE(n.user_id, n.dentist_id) = COALESCE(d.uid, d.did) AND n.date = d.d), d.nt)
    FROM due d
   ORDER BY d.nm, d.bid, d.d;
END $$;

-- team_day: same signature, same rows as 028, plus source / marked_by_name / note. The RETURNS TABLE changes, so it is dropped and created again (Home reads columns by name).
DROP FUNCTION public.team_day(uuid, date);
CREATE FUNCTION public.team_day(p_branch uuid DEFAULT NULL, p_date date DEFAULT NULL)
RETURNS TABLE (person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, phone text, shift_start time, shift_end time, shift_source text,
               leave_id uuid, leave_kind text, leave_part text, checked_in_at timestamptz, checked_out_at timestamptz, state text, late_minutes integer,
               source text, marked_by_name text, note text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_role text := public.get_user_role()::text; v_me uuid := auth.uid(); v_me_d uuid := public.get_user_dentist_id();
  v_date date := COALESCE(p_date, public._home_today());
BEGIN
  RETURN QUERY
  SELECT r.person_kind, r.user_id, r.dentist_id, r.name, r.role, r.branch_id,
         CASE WHEN v_role IN ('manager', 'admin') OR (r.user_id IS NOT NULL AND r.user_id = v_me) OR (r.dentist_id IS NOT NULL AND r.dentist_id = v_me_d) THEN r.phone END,
         r.shift_start, r.shift_end, r.shift_source, r.leave_id, r.leave_kind, r.leave_part, r.checked_in_at, r.checked_out_at, r.state, r.late_minutes,
         r.source, r.marked_by_name, r.note
    FROM public._team_range(public._home_scope(p_branch), v_date, v_date) r
   ORDER BY r.name, r.branch_id;
END $$;

-- team_month: one row per person per day of [p_from, p_to] (default: this month, Kathmandu), at most 62 days. State, leave kind and late minutes are team_day's, by construction.
CREATE FUNCTION public.team_month(p_branch uuid DEFAULT NULL, p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, day date, has_shift boolean, state text, leave_kind text, leave_part text, late_minutes integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_from date := COALESCE(p_from, date_trunc('month', public._home_today())::date);
  v_to   date := COALESCE(p_to, (date_trunc('month', v_from) + interval '1 month - 1 day')::date);
BEGIN
  IF v_to < v_from OR v_to - v_from > 61 THEN RAISE EXCEPTION 'team_month: give a range of 1 to 62 days' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT r.person_kind, r.user_id, r.dentist_id, r.name, r.role, r.branch_id, r.day, r.shift_start IS NOT NULL, r.state, r.leave_kind, r.leave_part, r.late_minutes
    FROM public._team_range(public._home_scope(p_branch), v_from, v_to) r
   ORDER BY r.name, r.branch_id, r.day;
END $$;

-- 4. undo: the four tables the new actions change -----------------------------------------------------------------------------------------------------------
-- 016's functions with four more branches (attendance, dentist_attendance, leave_request, attendance_note). Everything else is as in 016.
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
  ELSIF p_table = 'attendance' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT branch_id, check_in, check_out, source, marked_by FROM public.attendance
      WHERE user_id = (p_pk ->> 'user_id')::uuid AND date = (p_pk ->> 'date')::date) s;
  ELSIF p_table = 'dentist_attendance' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT branch_id, status, check_in_time, check_out_time, source, marked_by FROM public.dentist_attendance
      WHERE dentist_id = (p_pk ->> 'dentist_id')::uuid AND date = (p_pk ->> 'date')::date) s;
  ELSIF p_table = 'leave_request' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT status FROM public.leave_request WHERE id = (p_pk ->> 'id')::uuid) s;
  ELSIF p_table = 'attendance_note' THEN
    SELECT to_jsonb(s) INTO v FROM (SELECT note FROM public.attendance_note WHERE id = (p_pk ->> 'id')::uuid) s;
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
  ELSIF p_table = 'attendance' THEN
    IF p_prior IS NULL THEN
      DELETE FROM public.attendance WHERE user_id = (p_pk ->> 'user_id')::uuid AND date = (p_pk ->> 'date')::date;
    ELSE
      UPDATE public.attendance SET branch_id = (p_prior ->> 'branch_id')::uuid, check_in = (p_prior ->> 'check_in')::timestamptz, check_out = (p_prior ->> 'check_out')::timestamptz,
             source = p_prior ->> 'source', marked_by = (p_prior ->> 'marked_by')::uuid
       WHERE user_id = (p_pk ->> 'user_id')::uuid AND date = (p_pk ->> 'date')::date;
    END IF;
  ELSIF p_table = 'dentist_attendance' THEN
    IF p_prior IS NULL THEN
      DELETE FROM public.dentist_attendance WHERE dentist_id = (p_pk ->> 'dentist_id')::uuid AND date = (p_pk ->> 'date')::date;
    ELSE
      UPDATE public.dentist_attendance SET branch_id = (p_prior ->> 'branch_id')::uuid, status = (p_prior ->> 'status')::public.attendance_status,
             check_in_time = (p_prior ->> 'check_in_time')::timestamptz, check_out_time = (p_prior ->> 'check_out_time')::timestamptz,
             source = p_prior ->> 'source', marked_by = (p_prior ->> 'marked_by')::uuid
       WHERE dentist_id = (p_pk ->> 'dentist_id')::uuid AND date = (p_pk ->> 'date')::date;
    END IF;
  ELSIF p_table = 'leave_request' THEN
    -- the only leave action with an undo is the manager's mark-as-leave, which creates an approved row: undoing it cancels it (the row stays, as leave.cancel leaves it)
    UPDATE public.leave_request SET status = 'cancelled', decided_by = NULL, decided_at = NULL, decline_reason = NULL WHERE id = (p_pk ->> 'id')::uuid;
  ELSIF p_table = 'attendance_note' THEN
    IF p_prior IS NULL THEN
      DELETE FROM public.attendance_note WHERE id = (p_pk ->> 'id')::uuid;
    ELSE
      UPDATE public.attendance_note SET note = p_prior ->> 'note' WHERE id = (p_pk ->> 'id')::uuid;
    END IF;
  ELSE
    RAISE EXCEPTION 'unknown restore table %', p_table;
  END IF;
END $$;

-- 5. the writes ---------------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public._att_in_window(p_date date) RETURNS boolean
    LANGUAGE sql STABLE SET search_path = public
    AS $$ SELECT p_date BETWEEN public._home_today() - 7 AND public._home_today() $$;

-- Who may change whose attendance, and for which day. Returns { ok, org, branch } or { ok: false, code, message }.
-- Checks in this order: role, exactly one person, the person is found (and not a practitioner given by login), the branch is in reach, then the 7-day window.
CREATE FUNCTION public._att_target(p_ctx jsonb, p_user uuid, p_dentist uuid, p_date date, p_branch uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
    AS $$
DECLARE v_org uuid; v_branch uuid; v_found boolean := false; v_ud uuid;
BEGIN
  IF p_ctx ->> 'kind' <> 'person' OR p_ctx ->> 'role' NOT IN ('manager', 'admin') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'FORBIDDEN', 'message', 'Only a manager or the owner can change attendance.');
  END IF;
  IF (p_user IS NULL) = (p_dentist IS NULL) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'INVALID_INPUT', 'message', 'Give exactly one of user_id and dentist_id.');
  END IF;
  IF p_dentist IS NOT NULL THEN
    SELECT d.org_id, d.branch_id, true INTO v_org, v_branch, v_found FROM public.dentists d WHERE d.id = p_dentist AND d.is_active;
  ELSE
    SELECT u.org_id, u.branch_id, u.dentist_id, true INTO v_org, v_branch, v_ud, v_found FROM public.users u WHERE u.id = p_user AND u.is_active IS NOT FALSE;
    IF v_found AND v_ud IS NOT NULL THEN
      RETURN jsonb_build_object('ok', false, 'code', 'INVALID_INPUT', 'message', 'This person is a practitioner: use dentist_id.');
    END IF;
  END IF;
  v_branch := COALESCE(p_branch, v_branch);
  IF NOT COALESCE(v_found, false) OR v_branch IS NULL OR NOT EXISTS (SELECT 1 FROM public.branches b WHERE b.id = v_branch AND b.org_id = v_org)
     OR NOT public._act_in_scope(p_ctx, v_org, v_branch) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'PERSON_NOT_FOUND', 'message', 'Person not found.');
  END IF;
  IF p_date IS NULL OR NOT public._att_in_window(p_date) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'OUT_OF_WINDOW', 'message', 'Attendance can be changed for today and the past 7 days only.');
  END IF;
  RETURN jsonb_build_object('ok', true, 'org', v_org, 'branch', v_branch);
END $$;

-- has this person already checked in that day? (any branch)
CREATE FUNCTION public._att_checked_in(p_user uuid, p_dentist uuid, p_date date) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
    AS $$
  SELECT CASE WHEN p_user IS NOT NULL THEN EXISTS (SELECT 1 FROM public.attendance a WHERE a.user_id = p_user AND a.date = p_date)
              ELSE EXISTS (SELECT 1 FROM public.dentist_attendance da WHERE da.dentist_id = p_dentist AND da.date = p_date
                              AND (da.check_in_time IS NOT NULL OR da.status::text IN ('Present', '1st-Half Day', '2nd-Half Day'))) END $$;

-- act_attendance_mark_present: check a person in as the manager. For today the time defaults to now; for an earlier day the time is required (Kathmandu clock).
CREATE FUNCTION public.act_attendance_mark_present(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_time time DEFAULT NULL,
                                                   p_branch uuid DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; t jsonb; v_inputs jsonb; c_org uuid; v_date date; v_org uuid; v_branch uuid; v_ci timestamptz; v_me uuid; v_pk jsonb; v_prior jsonb; v_id uuid; v_code text; v_msg text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_me := (ctx ->> 'user_id')::uuid; v_date := COALESCE(p_date, public._home_today());
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'date', v_date, 'time', p_time, 'branch_id', p_branch) || public._act_ctx_inputs(p_ctx, ctx);

  t := public._att_target(ctx, p_user_id, p_dentist_id, v_date, p_branch);
  IF NOT (t ->> 'ok')::boolean THEN
    RETURN public._act_finish(ctx, 'attendance.mark_present', c_org, NULL, v_inputs, false, NULL, t ->> 'code', t ->> 'message', NULL, NULL, 'attendance');
  END IF;
  v_org := (t ->> 'org')::uuid; v_branch := (t ->> 'branch')::uuid;

  IF p_time IS NULL AND v_date <> public._home_today() THEN
    RETURN public._act_finish(ctx, 'attendance.mark_present', v_org, v_branch, v_inputs, false, NULL, 'INVALID_INPUT', 'Give the time they arrived.', NULL, NULL, 'attendance');
  END IF;
  v_ci := CASE WHEN p_time IS NULL THEN now() ELSE (v_date + p_time) AT TIME ZONE 'Asia/Kathmandu' END;
  IF v_ci > now() + interval '1 minute' THEN
    RETURN public._act_finish(ctx, 'attendance.mark_present', v_org, v_branch, v_inputs, false, NULL, 'INVALID_INPUT', 'That time has not happened yet.', NULL, NULL, 'attendance');
  END IF;
  IF EXISTS (SELECT 1 FROM public.leave_request l WHERE l.status = 'approved' AND l.part = 'full' AND COALESCE(l.user_id, l.dentist_id) = COALESCE(p_user_id, p_dentist_id)
                AND v_date BETWEEN l.from_date AND l.to_date) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_present', v_org, v_branch, v_inputs, false, NULL, 'ON_LEAVE', 'This person is on leave that day. Cancel the leave first.', NULL, NULL, 'attendance');
  END IF;
  IF public._att_checked_in(p_user_id, p_dentist_id, v_date) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_present', v_org, v_branch, v_inputs, false, NULL, 'ALREADY_CHECKED_IN', 'This person has already checked in that day.', NULL, NULL, 'attendance');
  END IF;

  BEGIN
    IF p_user_id IS NOT NULL THEN
      v_pk := jsonb_build_object('user_id', p_user_id, 'date', v_date); v_prior := NULL;
      INSERT INTO public.attendance (user_id, branch_id, date, check_in, source, marked_by) VALUES (p_user_id, v_branch, v_date, v_ci, 'manager', v_me) RETURNING id INTO v_id;
    ELSE
      v_pk := jsonb_build_object('dentist_id', p_dentist_id, 'date', v_date); v_prior := public._agent_snap('dentist_attendance', v_pk);
      INSERT INTO public.dentist_attendance (branch_id, dentist_id, date, status, check_in_time, source, marked_by) VALUES (v_branch, p_dentist_id, v_date, 'Present', v_ci, 'manager', v_me)
        ON CONFLICT (dentist_id, date) DO UPDATE SET branch_id = EXCLUDED.branch_id, status = 'Present', check_in_time = EXCLUDED.check_in_time, check_out_time = NULL,
                                                     source = 'manager', marked_by = EXCLUDED.marked_by
        RETURNING id INTO v_id;
    END IF;
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    IF v_code = '23505' THEN v_code := 'ALREADY_CHECKED_IN'; v_msg := 'This person has already checked in that day.'; END IF;
    RETURN public._act_finish(ctx, 'attendance.mark_present', v_org, v_branch, v_inputs, false, NULL, v_code, v_msg, NULL, NULL, 'attendance');
  END;
  RETURN public._act_finish(ctx, 'attendance.mark_present', v_org, v_branch, v_inputs, true,
    jsonb_build_object('date', v_date, 'checked_in_at', v_ci), NULL, NULL, v_id,
    jsonb_build_object('kind', 'restore', 'expires_at', now() + interval '24 hours', 'min_role', 'manager',
                       'rows', jsonb_build_array(public._agent_undo_row(CASE WHEN p_user_id IS NOT NULL THEN 'attendance' ELSE 'dentist_attendance' END, v_pk, v_prior))),
    CASE WHEN p_user_id IS NOT NULL THEN 'attendance' ELSE 'dentist_attendance' END);
END $$;

-- act_attendance_add_note: set the note of a person's day (any row, also with no check-in). A new note replaces the old one; undo puts the old one (or none) back.
CREATE FUNCTION public.act_attendance_add_note(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_note text DEFAULT NULL,
                                               p_branch uuid DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; t jsonb; v_inputs jsonb; c_org uuid; v_date date; v_org uuid; v_branch uuid; v_note text; v_id uuid; v_pk jsonb; v_prior jsonb; v_code text; v_msg text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid; v_date := COALESCE(p_date, public._home_today()); v_note := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'date', v_date, 'note', p_note, 'branch_id', p_branch) || public._act_ctx_inputs(p_ctx, ctx);

  t := public._att_target(ctx, p_user_id, p_dentist_id, v_date, p_branch);
  IF NOT (t ->> 'ok')::boolean THEN
    RETURN public._act_finish(ctx, 'attendance.add_note', c_org, NULL, v_inputs, false, NULL, t ->> 'code', t ->> 'message', NULL, NULL, 'attendance_note');
  END IF;
  v_org := (t ->> 'org')::uuid; v_branch := (t ->> 'branch')::uuid;
  IF v_note IS NULL OR char_length(v_note) > 500 THEN
    RETURN public._act_finish(ctx, 'attendance.add_note', v_org, v_branch, v_inputs, false, NULL, 'INVALID_INPUT', 'Write a note, up to 500 characters.', NULL, NULL, 'attendance_note');
  END IF;

  BEGIN
    SELECT n.id INTO v_id FROM public.attendance_note n WHERE COALESCE(n.user_id, n.dentist_id) = COALESCE(p_user_id, p_dentist_id) AND n.date = v_date FOR UPDATE;
    IF v_id IS NULL THEN
      v_id := gen_random_uuid(); v_pk := jsonb_build_object('id', v_id); v_prior := NULL;
      INSERT INTO public.attendance_note (id, org_id, branch_id, user_id, dentist_id, date, note, written_by) VALUES (v_id, v_org, v_branch, p_user_id, p_dentist_id, v_date, v_note, (ctx ->> 'user_id')::uuid);
    ELSE
      v_pk := jsonb_build_object('id', v_id); v_prior := public._agent_snap('attendance_note', v_pk);
      UPDATE public.attendance_note SET note = v_note, branch_id = v_branch, written_by = (ctx ->> 'user_id')::uuid, written_at = now() WHERE id = v_id;
    END IF;
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    RETURN public._act_finish(ctx, 'attendance.add_note', v_org, v_branch, v_inputs, false, NULL, v_code, v_msg, NULL, NULL, 'attendance_note');
  END;
  RETURN public._act_finish(ctx, 'attendance.add_note', v_org, v_branch, v_inputs, true, jsonb_build_object('note_id', v_id, 'date', v_date), NULL, NULL, v_id,
    jsonb_build_object('kind', 'restore', 'expires_at', now() + interval '24 hours', 'min_role', 'manager',
                       'rows', jsonb_build_array(public._agent_undo_row('attendance_note', v_pk, v_prior))),
    'attendance_note');
END $$;

-- act_attendance_mark_leave: 028's action (same signature and results) with the 7-day window, the already-checked-in rule for every day of the window, and an undo.
CREATE OR REPLACE FUNCTION public.act_attendance_mark_leave(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_kind text DEFAULT 'other',
                                                            p_part text DEFAULT 'full', p_note text DEFAULT NULL, p_ctx jsonb DEFAULT NULL)
    RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $$
DECLARE
  ctx jsonb; t jsonb; v_inputs jsonb; v_org uuid; v_branch uuid; v_date date; v_id uuid := gen_random_uuid(); v_code text; v_msg text; c_org uuid;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN
    RETURN jsonb_build_object('ok', false, 'action_id', NULL, 'data', NULL, 'error', jsonb_build_object('code', ctx ->> 'code', 'message', ctx ->> 'message'));
  END IF;
  c_org := (ctx ->> 'org_id')::uuid;
  v_date := COALESCE(p_date, public._home_today());
  v_inputs := jsonb_build_object('user_id', p_user_id, 'dentist_id', p_dentist_id, 'date', v_date, 'kind', p_kind, 'part', p_part, 'note', p_note) || public._act_ctx_inputs(p_ctx, ctx);

  -- 028 checked kind / part before looking the person up; the helper checks role and person first. Both orders end in the same codes for the same mistakes, except that a
  -- bad kind on an unknown person now says PERSON_NOT_FOUND. The role check still comes first.
  IF ctx ->> 'kind' = 'person' AND ctx ->> 'role' IN ('manager', 'admin') AND (p_kind IS NULL OR p_kind NOT IN ('annual', 'sick', 'unpaid', 'other') OR p_part IS NULL OR p_part NOT IN ('full', 'morning', 'afternoon'))
     AND (p_user_id IS NULL) <> (p_dentist_id IS NULL) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, 'INVALID_INPUT', 'kind must be annual, sick, unpaid or other; part must be full, morning or afternoon.', NULL, NULL, 'leave_request');
  END IF;
  t := public._att_target(ctx, p_user_id, p_dentist_id, v_date, NULL);
  IF NOT (t ->> 'ok')::boolean THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', c_org, NULL, v_inputs, false, NULL, t ->> 'code', t ->> 'message', NULL, NULL, 'leave_request');
  END IF;
  v_org := (t ->> 'org')::uuid; v_branch := (t ->> 'branch')::uuid;

  IF public._att_checked_in(p_user_id, p_dentist_id, v_date) THEN
    RETURN public._act_finish(ctx, 'attendance.mark_leave', v_org, v_branch, v_inputs, false, NULL, 'ALREADY_CHECKED_IN', 'This person has already checked in that day.', NULL, NULL, 'leave_request');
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
    jsonb_build_object('leave_id', v_id, 'date', v_date, 'kind', p_kind, 'part', p_part), NULL, NULL, v_id,
    jsonb_build_object('kind', 'restore', 'expires_at', now() + interval '24 hours', 'min_role', 'manager',
                       'rows', jsonb_build_array(public._agent_undo_row('leave_request', jsonb_build_object('id', v_id), NULL))),
    'leave_request');
END $$;

-- grants -------------------------------------------------------------------------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.team_day(uuid, date), public.team_month(uuid, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.team_day(uuid, date), public.team_month(uuid, date, date) TO authenticated;
REVOKE ALL ON FUNCTION public.act_attendance_mark_present(uuid, uuid, date, time, uuid, jsonb), public.act_attendance_add_note(uuid, uuid, date, text, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_attendance_mark_present(uuid, uuid, date, time, uuid, jsonb), public.act_attendance_add_note(uuid, uuid, date, text, uuid, jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public._team_state(date, date, timestamptz, uuid, text, text, boolean, boolean, time, timestamptz, timestamptz, timestamptz, integer),
                       public._team_late(boolean, time, timestamptz, timestamptz, integer), public._team_range(uuid[], date, date),
                       public._att_in_window(date), public._att_target(jsonb, uuid, uuid, date, uuid), public._att_checked_in(uuid, uuid, date)
  FROM PUBLIC, anon, authenticated, service_role;

INSERT INTO public.schema_migrations (version, name) VALUES ('038', 'team-attendance') ON CONFLICT DO NOTHING;

COMMIT;
