-- migration-028-team-data (CMD-180): the Team data behind Home's attendance badges and "has not checked in" card (CMD-163). No screens.
-- Brief: docs/briefs/CMD-180-team-data.md. Needs 011 (practitioner access, dentists (id, org_id) key), 012 (action_log, _act_* helpers), 025 (_home_scope, _home_today).
-- NOT applied to production. Rollback: migration-028-rollback.sql (drops the new tables, so every schedule, leave row and team rule is lost, and users.phone).
--
-- WHAT
--   users.phone                the number "Call Sanjay" dials. Nullable; prod stays empty until real numbers are entered (dummy numbers live in the LOCAL seed only).
--   team_rules                 one row per clinic: leave allowances, year start, late grace. No row = the defaults below (team_day reads them with COALESCE).
--   staff_shift_pattern        weekly hours per person per branch, optional break, every week or every 2 weeks, applies from / to.
--   staff_shift_override       one-day changes: hours, off, extra, other_branch (the row sits at the branch where the person works that day).
--   leave_request              leave for any person (login or practitioner): kind, days, full / morning / afternoon, status, who decided.
--   team_day(branch, date)     who is due when, who is on leave, who checked in, and a state per person (the read CMD-163 uses).
--   act_attendance_mark_leave  the ONE write: a manager or owner marks leave (approved at once) through the action layer: one action_log row.
-- NOT here (the Team screens ticket): writes for schedules, leave requests and decisions, leave balances, who-is-on-leave lists, every screen.
--
-- A person is keyed by user_id XOR dentist_id (CHECK). A practitioner who also has a login is keyed by dentist_id only (a trigger refuses user_id for a user with a
-- dentist_id), so one human has one key. People with no login and no practitioner profile (an assistant) are not representable yet (decided: later).
-- Old attendance (check-in) and dentist_attendance stay exactly as they are: team_day only READS them; nothing here writes to them (decided), so the calendar and
-- payroll are untouched. A dentist marked Absent / leave-like / Day Off in dentist_attendance still shows that way in team_day.
-- Weekday numbers follow extract(dow): 0 = Sunday ... 6 = Saturday. Times are Asia/Kathmandu (016 convention).
-- Reads of the tables: own rows, a manager of the branch, an admin (and admin_viewer, except overrides: their reason is for managers and the owner only). Nobody writes
-- these tables directly through the API (no write grant, like every table since 012).
-- Known limit: leave is matched to a person across branches inside team_day, but the leave TABLE is readable only where it was recorded (the person's own branch).

BEGIN;

-- 1. keys that composite foreign keys need (011 did the same for dentists) -------------------------------------------------------------------------------
ALTER TABLE public.users    ADD CONSTRAINT users_id_org_id_key    UNIQUE (id, org_id);
ALTER TABLE public.branches ADD CONSTRAINT branches_id_org_id_key UNIQUE (id, org_id);

-- 2. users.phone -------------------------------------------------------------------------------------------------------------------------------------------
ALTER TABLE public.users ADD COLUMN phone text;
ALTER TABLE public.users ADD CONSTRAINT users_phone_format CHECK (phone IS NULL OR phone ~ '^\+?[0-9][0-9 ()-]{5,19}$');

-- 3. team_rules --------------------------------------------------------------------------------------------------------------------------------------------
CREATE TABLE public.team_rules (
  org_id             uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  annual_days        integer NOT NULL DEFAULT 18 CHECK (annual_days BETWEEN 0 AND 366),
  sick_days          integer NOT NULL DEFAULT 12 CHECK (sick_days BETWEEN 0 AND 366),
  year_start_month   integer NOT NULL DEFAULT 7  CHECK (year_start_month BETWEEN 1 AND 12),   -- 1 Shrawan is mid-July: stored as a Gregorian month and day (17 July)
  year_start_day     integer NOT NULL DEFAULT 17 CHECK (year_start_day BETWEEN 1 AND 31),
  late_grace_minutes integer NOT NULL DEFAULT 10 CHECK (late_grace_minutes BETWEEN 0 AND 120),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT team_rules_day_in_month CHECK (year_start_day <= CASE year_start_month WHEN 2 THEN 28 WHEN 4 THEN 30 WHEN 6 THEN 30 WHEN 9 THEN 30 WHEN 11 THEN 30 ELSE 31 END)
);

-- 4. one-person guard shared by the three schedule / leave tables ---------------------------------------------------------------------------------------------
CREATE FUNCTION public._team_person_guard() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.users u WHERE u.id = NEW.user_id AND u.dentist_id IS NOT NULL) THEN
    RAISE EXCEPTION 'a practitioner with a login is keyed by dentist_id, not user_id' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;

-- 5. staff_shift_pattern -----------------------------------------------------------------------------------------------------------------------------------
CREATE TABLE public.staff_shift_pattern (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id        uuid NOT NULL,
  branch_id     uuid NOT NULL,
  user_id       uuid,
  dentist_id    uuid,
  weekday       smallint NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  start_time    time NOT NULL,
  end_time      time NOT NULL,
  break_start   time,
  break_end     time,
  every_n_weeks smallint NOT NULL DEFAULT 1 CHECK (every_n_weeks IN (1, 2)),
  applies_from  date NOT NULL,
  applies_to    date,
  created_by    uuid,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ssp_one_person CHECK ((user_id IS NULL) <> (dentist_id IS NULL)),
  CONSTRAINT ssp_hours CHECK (end_time > start_time),
  CONSTRAINT ssp_break CHECK ((break_start IS NULL) = (break_end IS NULL) AND (break_start IS NULL OR (break_end > break_start AND break_start >= start_time AND break_end <= end_time))),
  CONSTRAINT ssp_dates CHECK (applies_to IS NULL OR applies_to >= applies_from),
  FOREIGN KEY (branch_id, org_id)  REFERENCES public.branches (id, org_id) ON DELETE CASCADE,
  FOREIGN KEY (user_id, org_id)    REFERENCES public.users (id, org_id)    ON DELETE CASCADE,
  FOREIGN KEY (dentist_id, org_id) REFERENCES public.dentists (id, org_id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX ssp_person_day ON public.staff_shift_pattern (branch_id, COALESCE(user_id, dentist_id), weekday, applies_from);
CREATE INDEX ssp_branch_weekday ON public.staff_shift_pattern (branch_id, weekday);
CREATE TRIGGER ssp_person_guard BEFORE INSERT OR UPDATE OF user_id ON public.staff_shift_pattern FOR EACH ROW EXECUTE FUNCTION public._team_person_guard();

-- 6. staff_shift_override ----------------------------------------------------------------------------------------------------------------------------------
CREATE TABLE public.staff_shift_override (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id     uuid NOT NULL,
  branch_id  uuid NOT NULL,
  user_id    uuid,
  dentist_id uuid,
  date       date NOT NULL,
  kind       text NOT NULL CHECK (kind IN ('hours', 'off', 'extra', 'other_branch')),
  start_time time,
  end_time   time,
  reason     text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sso_one_person CHECK ((user_id IS NULL) <> (dentist_id IS NULL)),
  CONSTRAINT sso_hours CHECK (CASE WHEN kind = 'off' THEN start_time IS NULL AND end_time IS NULL ELSE start_time IS NOT NULL AND end_time IS NOT NULL AND end_time > start_time END),
  FOREIGN KEY (branch_id, org_id)  REFERENCES public.branches (id, org_id) ON DELETE CASCADE,
  FOREIGN KEY (user_id, org_id)    REFERENCES public.users (id, org_id)    ON DELETE CASCADE,
  FOREIGN KEY (dentist_id, org_id) REFERENCES public.dentists (id, org_id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX sso_person_date ON public.staff_shift_override (branch_id, COALESCE(user_id, dentist_id), date);
CREATE INDEX sso_date ON public.staff_shift_override (org_id, date);
CREATE TRIGGER sso_person_guard BEFORE INSERT OR UPDATE OF user_id ON public.staff_shift_override FOR EACH ROW EXECUTE FUNCTION public._team_person_guard();

-- 7. leave_request -----------------------------------------------------------------------------------------------------------------------------------------
CREATE TABLE public.leave_request (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id         uuid NOT NULL,
  branch_id      uuid NOT NULL,                       -- the person's own branch (where the request was recorded)
  user_id        uuid,
  dentist_id     uuid,
  kind           text NOT NULL CHECK (kind IN ('annual', 'sick', 'unpaid', 'other')),
  from_date      date NOT NULL,
  to_date        date NOT NULL,
  part           text NOT NULL DEFAULT 'full' CHECK (part IN ('full', 'morning', 'afternoon')),
  note           text,
  status         text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'declined', 'cancelled')),
  source         text NOT NULL DEFAULT 'request' CHECK (source IN ('request', 'manager')),
  requested_by   uuid,
  decided_by     uuid,
  decided_at     timestamptz,
  decline_reason text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lr_one_person CHECK ((user_id IS NULL) <> (dentist_id IS NULL)),
  CONSTRAINT lr_dates CHECK (to_date >= from_date),
  CONSTRAINT lr_half_day_is_one_day CHECK (part = 'full' OR from_date = to_date),
  CONSTRAINT lr_decision CHECK ((status IN ('approved', 'declined')) = (decided_by IS NOT NULL AND decided_at IS NOT NULL)),
  FOREIGN KEY (branch_id, org_id)  REFERENCES public.branches (id, org_id) ON DELETE CASCADE,
  FOREIGN KEY (user_id, org_id)    REFERENCES public.users (id, org_id)    ON DELETE CASCADE,
  FOREIGN KEY (dentist_id, org_id) REFERENCES public.dentists (id, org_id) ON DELETE CASCADE
);
CREATE INDEX lr_person ON public.leave_request (COALESCE(user_id, dentist_id), from_date, to_date) WHERE status = 'approved';
CREATE INDEX lr_branch_from ON public.leave_request (branch_id, from_date);
CREATE TRIGGER lr_person_guard BEFORE INSERT OR UPDATE OF user_id ON public.leave_request FOR EACH ROW EXECUTE FUNCTION public._team_person_guard();

-- no two APPROVED leaves of one person may overlap (btree_gist is not installed, so a trigger with a per-person advisory lock instead of an exclusion constraint;
-- a morning and an afternoon half day on one date therefore also refuse each other: acceptable until a screen needs it)
CREATE FUNCTION public._leave_no_overlap() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.status = 'approved' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(COALESCE(NEW.user_id, NEW.dentist_id)::text, 28));
    IF EXISTS (SELECT 1 FROM public.leave_request l
                WHERE l.id <> NEW.id AND l.status = 'approved' AND COALESCE(l.user_id, l.dentist_id) = COALESCE(NEW.user_id, NEW.dentist_id)
                  AND l.from_date <= NEW.to_date AND l.to_date >= NEW.from_date) THEN
      RAISE EXCEPTION 'this person already has approved leave on those days' USING ERRCODE = '23P01';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER lr_no_overlap BEFORE INSERT OR UPDATE ON public.leave_request FOR EACH ROW EXECUTE FUNCTION public._leave_no_overlap();

-- 8. RLS: read only, no write grant for any API role --------------------------------------------------------------------------------------------------------
ALTER TABLE public.team_rules           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_shift_pattern  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_shift_override ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leave_request        ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.team_rules, public.staff_shift_pattern, public.staff_shift_override, public.leave_request FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.team_rules, public.staff_shift_pattern, public.staff_shift_override, public.leave_request TO authenticated, service_role;

-- the rules (late grace, allowances) are not secret: anyone signed in at the clinic reads them
CREATE POLICY team_rules_read ON public.team_rules FOR SELECT TO authenticated USING (org_id = public.get_user_org_id());

-- own rows (a person reads their own schedule and leave), a manager the rows of their branches, an admin / admin_viewer the clinic's
CREATE POLICY ssp_read ON public.staff_shift_pattern FOR SELECT TO authenticated USING (
  org_id = public.get_user_org_id() AND (
    public.get_user_role()::text IN ('admin', 'admin_viewer')
    OR (public.get_user_role()::text = 'manager' AND branch_id = ANY (public.get_user_branch_ids()))
    OR user_id = auth.uid() OR (dentist_id IS NOT NULL AND dentist_id = public.get_user_dentist_id())));
CREATE POLICY lr_read ON public.leave_request FOR SELECT TO authenticated USING (
  org_id = public.get_user_org_id() AND (
    public.get_user_role()::text IN ('admin', 'admin_viewer')
    OR (public.get_user_role()::text = 'manager' AND branch_id = ANY (public.get_user_branch_ids()))
    OR user_id = auth.uid() OR (dentist_id IS NOT NULL AND dentist_id = public.get_user_dentist_id())));
-- one-day changes carry a reason that is for managers and the owner only: nobody else reads this table (a person sees the resulting hours through team_day)
CREATE POLICY sso_read ON public.staff_shift_override FOR SELECT TO authenticated USING (
  org_id = public.get_user_org_id() AND (
    public.get_user_role()::text = 'admin'
    OR (public.get_user_role()::text = 'manager' AND branch_id = ANY (public.get_user_branch_ids()))));

-- 9. team_day ----------------------------------------------------------------------------------------------------------------------------------------------
-- One row per person and branch that has a shift, an approved leave, or a check-in on p_date (default today, Kathmandu). No shift row and nothing else = no row
-- (so a person nobody scheduled shows no badge and no card). Shift: a one-day change at that branch beats the weekly pattern; of several patterns the one with the latest
-- applies_from that is valid on the date; "every 2 weeks" counts whole weeks (Sunday to Saturday) from the applies_from week; a person who works another branch that
-- day (other_branch change elsewhere) has no pattern shift here. A half day: morning leave moves the due time to the shift's midpoint, afternoon leave ends the shift there.
-- state: on_leave | day_off | absent | on_time | late (check-in more than late_grace_minutes after the due time) | checked_in (no shift to compare) |
--        not_checked_in (now is past the due time + grace, no check-in) | not_due_yet.
-- Check-ins are READ from attendance (users) and dentist_attendance (dentists, latest row of the day). A dentist_attendance row of Absent, Day Off or a leave status counts too.
-- SECURITY DEFINER because the attendance policies differ by role; the caller is checked first: _home_scope raises 42501 for anyone who is not signed-in staff and for a
-- branch outside their scope. A manager, admin or admin_viewer gets every person in the branches asked for; staff and practitioners get only their OWN row. Phone: managers,
-- owners and the person themself.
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

-- 10. act_attendance_mark_leave: the one write -------------------------------------------------------------------------------------------------------------
-- A manager (their branches) or an admin marks leave for one person on one day (default today); it is approved at once (source 'manager'). Agents and every other role are
-- refused: marking leave is a human decision. Refuses a day the person already has approved leave (LEAVE_OVERLAP) and, for today, a person who already checked in
-- (ALREADY_CHECKED_IN). One action_log row, target leave_request. No undo for now (act_undo would need a new kind): the Team screens ticket adds edit / cancel.
-- p_kind defaults to 'other' (not counted against annual or sick days); the Home card has no choice on the board.
CREATE FUNCTION public.act_attendance_mark_leave(p_user_id uuid DEFAULT NULL, p_dentist_id uuid DEFAULT NULL, p_date date DEFAULT NULL, p_kind text DEFAULT 'other',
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

-- 11. grants -----------------------------------------------------------------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.team_day(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.team_day(uuid, date) TO authenticated;
REVOKE ALL ON FUNCTION public.act_attendance_mark_leave(uuid, uuid, date, text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_attendance_mark_leave(uuid, uuid, date, text, text, text, jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public._team_person_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public._leave_no_overlap() FROM PUBLIC, anon, authenticated, service_role;

INSERT INTO public.schema_migrations (version, name) VALUES ('028', 'team-data') ON CONFLICT DO NOTHING;

COMMIT;
