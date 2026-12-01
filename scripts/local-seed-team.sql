-- LOCAL ONLY (CMD-180): demo Team data for the Bright Smile test staff, so Home's attendance badges and card (CMD-163) can be seen.
-- Run after migration 028 and after local-create-test-users.sh:   psql "$DB_URL" -v ON_ERROR_STOP=1 -f scripts/local-seed-team.sql   (the users script runs it for you)
-- Dummy phone numbers only (the 98000000xx range is not a real operator block). Never run against a real database. Safe to re-run: it replaces its own rows.
-- What you will see today (Kathmandu), every day of the week, at any time after 10:15 am:
--   manager        on time   (09:00 shift, checked in 08:55)         front desk     on time   (08:30 shift, checked in 08:35)
--   dentist 301    late 12 min (10:00 shift, checked in 10:12; the practitioner login)
--   dentist 302    on leave today (sick, marked by the manager)       dentist 303    NOT checked in (06:00 shift) -> the "has not checked in" card
\set ON_ERROR_STOP on
DO $seed$
DECLARE
  o  constant uuid := '00000000-0000-0000-0000-000000000001'; b constant uuid := '00000000-0000-0000-0000-000000000101';
  d1 constant uuid := '00000000-0000-0000-0000-000000000301'; d2 constant uuid := '00000000-0000-0000-0000-000000000302'; d3 constant uuid := '00000000-0000-0000-0000-000000000303';
  v_today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date; u_mgr uuid; u_staff uuid; u_adm uuid; u_prac uuid; w int;
BEGIN
  IF to_regclass('public.staff_shift_pattern') IS NULL THEN RAISE NOTICE 'local-seed-team: migration 028 is not applied, nothing seeded'; RETURN; END IF;
  SELECT id INTO u_mgr   FROM public.users WHERE email = 'manager@clinicmd.test'      AND org_id = o;
  SELECT id INTO u_staff FROM public.users WHERE email = 'staff@clinicmd.test'        AND org_id = o;
  SELECT id INTO u_adm   FROM public.users WHERE email = 'admin@clinicmd.test'        AND org_id = o;
  SELECT id INTO u_prac  FROM public.users WHERE email = 'practitioner@clinicmd.test' AND org_id = o;
  UPDATE public.users SET phone = '+977 9800000001' WHERE id = u_adm;
  UPDATE public.users SET phone = '+977 9800000002' WHERE id = u_mgr;
  UPDATE public.users SET phone = '+977 9800000003' WHERE id = u_staff;
  UPDATE public.users SET phone = '+977 9800000004' WHERE id = u_prac;
  DELETE FROM public.leave_request WHERE branch_id = b; DELETE FROM public.staff_shift_override WHERE branch_id = b; DELETE FROM public.staff_shift_pattern WHERE branch_id = b;
  FOR w IN 0..6 LOOP
    IF u_mgr   IS NOT NULL THEN INSERT INTO public.staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (o, b, u_mgr,   w, '09:00', '18:00', '2026-01-01'); END IF;
    IF u_staff IS NOT NULL THEN INSERT INTO public.staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (o, b, u_staff, w, '08:30', '17:00', '2026-01-01'); END IF;
    INSERT INTO public.staff_shift_pattern (org_id, branch_id, dentist_id, weekday, start_time, end_time, break_start, break_end, applies_from) VALUES
      (o, b, d1, w, '10:00', '18:00', '13:00', '13:30', '2026-01-01'), (o, b, d2, w, '10:00', '18:00', NULL, NULL, '2026-01-01'), (o, b, d3, w, '06:00', '20:00', NULL, NULL, '2026-01-01');
  END LOOP;
  INSERT INTO public.leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, part, note, status, source, requested_by, decided_by, decided_at)
    VALUES (o, b, d2, 'sick', v_today, v_today, 'full', 'local seed', 'approved', 'manager', u_mgr, u_mgr, now());
  -- check-ins today: the old tables, as the old calendar and attendance page write them
  IF u_mgr   IS NOT NULL THEN INSERT INTO public.attendance (user_id, branch_id, date, check_in) VALUES (u_mgr,   b, v_today, (v_today + time '08:55') AT TIME ZONE 'Asia/Kathmandu') ON CONFLICT (user_id, date) DO UPDATE SET check_in = EXCLUDED.check_in, check_out = NULL; END IF;
  IF u_staff IS NOT NULL THEN INSERT INTO public.attendance (user_id, branch_id, date, check_in) VALUES (u_staff, b, v_today, (v_today + time '08:35') AT TIME ZONE 'Asia/Kathmandu') ON CONFLICT (user_id, date) DO UPDATE SET check_in = EXCLUDED.check_in, check_out = NULL; END IF;
  DELETE FROM public.dentist_attendance WHERE dentist_id = d1 AND date = v_today;
  INSERT INTO public.dentist_attendance (branch_id, dentist_id, date, status, check_in_time) VALUES (b, d1, v_today, 'Present', (v_today + time '10:12') AT TIME ZONE 'Asia/Kathmandu');
END $seed$;
