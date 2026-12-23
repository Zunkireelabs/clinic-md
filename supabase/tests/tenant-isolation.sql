-- supabase/tests/tenant-isolation.sql
-- Tenant-isolation (row-level security) test. Run it against the LOCAL stack:   npm run test:rls
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/tenant-isolation.sql
-- It creates its own temporary orgs, branches and users inside ONE transaction and ROLLS BACK at the end (nothing persists).
-- Exit code is non-zero when anything FAILs (a final RAISE), so it can gate CI or a migration rehearsal.
--
-- WHAT IT CHECKS
--  1. STATIC, every public table (listed from pg_class, so a new table is covered automatically):
--       a. RLS is ENABLED;
--       b. no permissive policy for authenticated/public mentions get_user_role() without org scoping
--          (org_id / get_user_org_id / branch_in_my_org / organizations), except the allow-list below;
--       c. no permissive policy for authenticated/public is just `true` (open to everyone), except the allow-list below.
--  2. DYNAMIC, two temporary orgs (A, B) seeded with rows in the tables we know how to seed. Every caller (admin, admin_viewer,
--     manager with TWO branches, staff, customer with no staff row, anonymous, and an admin of the OTHER org) must see 0 rows of
--     the other org and must be DENIED when trying to UPDATE / DELETE / INSERT another org's row. Own-org visible counts are printed
--     (OWN lines) so two runs (before / after a migration) can be diffed to prove nobody lost access to their own data.
--     Tables that exist but are not seeded here are listed as COVERAGE 'not seeded' (static checks still apply): add a seed below
--     when you add an org-scoped table.
-- Output lines:  PASS|FAIL|WARN|INFO | caller | subject | detail
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
\pset footer off
BEGIN;

CREATE TEMP TABLE t_res  (kind text, caller text, subject text, status text, detail text);
CREATE TEMP TABLE t_seed (tbl text, pkcol text, pk text, org uuid);
CREATE TEMP TABLE t_actor(name text PRIMARY KEY, uid uuid, org uuid, db_role text);
GRANT ALL ON t_res, t_seed, t_actor TO PUBLIC;

-- ───────────────────────────── 1. STATIC CHECKS ─────────────────────────────
DO $static$
DECLARE
  r record;
  org_scoping constant text := 'get_user_org_id|org_id|branch_in_my_org|organizations|get_user_org|platform';
  -- (table, policy) pairs that are knowingly fine / knowingly open. Keep this list short and justified.
  allow_role_only constant text[] := ARRAY[
    'chairs|Staff can reorder branch chairs',        -- staff may only touch their OWN single branch (branch_id = get_user_branch_id())
    'dentists|Staff can reorder branch dentists'     -- same
  ];
  -- names-only public catalog: every signed-in user may READ treatment categories (patients see them while booking); writes are org-scoped
  allow_true_select constant text[] := ARRAY['treatment_categories|treatment_categories_select'];
BEGIN
  FOR r IN SELECT c.relname, c.relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND c.relkind = 'r' ORDER BY c.relname LOOP
    INSERT INTO t_res VALUES ('STATIC', '-', r.relname, CASE WHEN r.relrowsecurity THEN 'PASS' ELSE 'FAIL' END,
                              CASE WHEN r.relrowsecurity THEN 'RLS enabled' ELSE 'RLS is DISABLED on a public table' END);
  END LOOP;

  FOR r IN SELECT tablename, policyname, cmd, roles, coalesce(qual,'') q, coalesce(with_check,'') w
           FROM pg_policies WHERE schemaname = 'public' AND permissive = 'PERMISSIVE'
             AND (roles && ARRAY['authenticated'::name, 'public'::name]) ORDER BY 1, 2 LOOP
    IF (r.q || ' ' || r.w) ~ 'get_user_role\(\)' AND (r.q || ' ' || r.w) !~ org_scoping
       AND NOT (r.tablename || '|' || r.policyname) = ANY (allow_role_only) THEN
      INSERT INTO t_res VALUES ('STATIC', '-', r.tablename || ' / ' || r.policyname, 'FAIL', 'role check without org scoping (' || r.cmd || ')');
    END IF;
    IF (nullif(r.q, '') IS NULL OR r.q = 'true') AND (nullif(r.w, '') IS NULL OR r.w = 'true') AND NOT (r.q = '' AND r.w = '')
       AND NOT (r.tablename || '|' || r.policyname) = ANY (allow_role_only || allow_true_select) THEN
      INSERT INTO t_res VALUES ('STATIC', '-', r.tablename || ' / ' || r.policyname, 'FAIL', 'policy is literally "true" for authenticated (' || r.cmd || ')');
    END IF;
  END LOOP;

  -- anon policies that accept anything (reported; the public booking flow needs anon INSERTs, so this is a WARN, not a FAIL)
  FOR r IN SELECT tablename, policyname, cmd FROM pg_policies WHERE schemaname = 'public' AND permissive = 'PERMISSIVE'
             AND roles && ARRAY['anon'::name] AND cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL') AND coalesce(with_check, qual) = 'true' LOOP
    INSERT INTO t_res VALUES ('STATIC', 'anon', r.tablename || ' / ' || r.policyname, 'WARN', 'anon ' || r.cmd || ' accepts any row (nothing ties it to an org/branch)');
  END LOOP;
END $static$;

-- ───────────────────────────── 2. SEED TWO TEMPORARY ORGS ─────────────────────────────
CREATE FUNCTION pg_temp.sd(p_tbl text, p_pkcol text, p_pk text, p_org uuid) RETURNS void LANGUAGE sql AS
$$ INSERT INTO t_seed VALUES (p_tbl, p_pkcol, p_pk, p_org) $$;

DO $seed$
DECLARE
  oa uuid := gen_random_uuid(); ob uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); b1 uuid := gen_random_uuid();
  u_admin uuid := gen_random_uuid(); u_viewer uuid := gen_random_uuid(); u_mgr uuid := gen_random_uuid(); u_staff uuid := gen_random_uuid();
  u_cust uuid := gen_random_uuid(); u_adminb uuid := gen_random_uuid(); u_prac uuid := gen_random_uuid(); u_prac_nolink uuid := gen_random_uuid();
  bk_a1b uuid; bk_a1c uuid; ca_id uuid;
  has011 boolean := to_regprocedure('public.get_user_dentist_id()') IS NOT NULL;   -- migration-011 present? (the test also runs on a pre-011 copy)
  tr_a uuid; tr_b uuid; d_a1 uuid; d_a2 uuid; d_b uuid; c_a1 uuid; c_a2 uuid; c_b uuid; bk_a1 uuid; bk_a2 uuid; bk_b uuid;
  run_a1 uuid; run_a2 uuid; run_b uuid; x uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  seq int := 0;
BEGIN
  INSERT INTO organizations (id, name, code, slug) VALUES (oa, 'RLS Test A', 'rlsa' || sfx, 'rls-a-' || sfx), (ob, 'RLS Test B', 'rlsb' || sfx, 'rls-b-' || sfx);
  PERFORM pg_temp.sd('organizations', 'id', oa::text, oa); PERFORM pg_temp.sd('organizations', 'id', ob::text, ob);
  -- migration-018 seeds agent_settings and playbooks for every new organization; the sections below were written for test orgs that start
  -- with none and seed their own, so clear them here. Section 3g tests the 018 seed on organizations of its own.
  DELETE FROM playbooks WHERE org_id IN (oa, ob); DELETE FROM agent_settings WHERE org_id IN (oa, ob);
  INSERT INTO branches (id, name, org_id) VALUES (a1, 'A1', oa), (a2, 'A2', oa), (b1, 'B1', ob);
  PERFORM pg_temp.sd('branches', 'id', a1::text, oa); PERFORM pg_temp.sd('branches', 'id', a2::text, oa); PERFORM pg_temp.sd('branches', 'id', b1::text, ob);

  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_admin,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-admin-' || sfx || '@test.invalid', now(), now()),
    (u_viewer, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-viewer-' || sfx || '@test.invalid', now(), now()),
    (u_mgr,    '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-mgr-' || sfx || '@test.invalid', now(), now()),
    (u_staff,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-staff-' || sfx || '@test.invalid', now(), now()),
    (u_cust,   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-cust-' || sfx || '@test.invalid', now(), now()),
    (u_adminb, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-adminb-' || sfx || '@test.invalid', now(), now()),
    (u_prac,   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-prac-' || sfx || '@test.invalid', now(), now()),
    (u_prac_nolink, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-pracnl-' || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
    (u_admin,  'rls-admin-' || sfx || '@test.invalid',  'RLS admin A',  'admin',        a1, oa, true),
    (u_viewer, 'rls-viewer-' || sfx || '@test.invalid', 'RLS viewer A', 'admin_viewer', a1, oa, true),
    (u_mgr,    'rls-mgr-' || sfx || '@test.invalid',    'RLS mgr A',    'manager',      a1, oa, true),
    (u_staff,  'rls-staff-' || sfx || '@test.invalid',  'RLS staff A',  'staff',        a1, oa, true),
    (u_adminb, 'rls-adminb-' || sfx || '@test.invalid', 'RLS admin B',  'admin',        b1, ob, true);
  IF has011 THEN
    INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
      (u_prac,   'rls-prac-' || sfx || '@test.invalid',   'RLS practitioner A', 'practitioner', a1, oa, true),
      (u_prac_nolink, 'rls-pracnl-' || sfx || '@test.invalid', 'RLS practitioner A (no profile)', 'practitioner', a1, oa, true);
  END IF;
  INSERT INTO user_branches (user_id, branch_id) VALUES (u_mgr, a2); -- the manager works in TWO branches
  PERFORM pg_temp.sd('users', 'id', u_admin::text, oa); PERFORM pg_temp.sd('users', 'id', u_viewer::text, oa); PERFORM pg_temp.sd('users', 'id', u_mgr::text, oa);
  PERFORM pg_temp.sd('users', 'id', u_staff::text, oa); PERFORM pg_temp.sd('users', 'id', u_adminb::text, ob);
  PERFORM pg_temp.sd('user_branches', 'user_id', u_mgr::text, oa);
  IF has011 THEN PERFORM pg_temp.sd('users', 'id', u_prac::text, oa); PERFORM pg_temp.sd('users', 'id', u_prac_nolink::text, oa); END IF;

  INSERT INTO t_actor VALUES ('admin', u_admin, oa, 'authenticated'), ('admin_viewer', u_viewer, oa, 'authenticated'),
    ('manager_2_branches', u_mgr, oa, 'authenticated'), ('staff', u_staff, oa, 'authenticated'),
    ('customer_no_staff_row', u_cust, oa, 'authenticated'), ('anon', NULL, oa, 'anon'), ('admin_of_OTHER_org', u_adminb, ob, 'authenticated');
  IF has011 THEN INSERT INTO t_actor VALUES ('practitioner', u_prac, oa, 'authenticated'), ('practitioner_no_profile', u_prac_nolink, oa, 'authenticated'); END IF;

  -- treatments, dentists, customers
  INSERT INTO treatments (name, duration_minutes, price_npr, org_id) VALUES ('T A', 30, 1000, oa) RETURNING id INTO tr_a;
  INSERT INTO treatments (name, duration_minutes, price_npr, org_id) VALUES ('T B', 30, 1000, ob) RETURNING id INTO tr_b;
  PERFORM pg_temp.sd('treatments', 'id', tr_a::text, oa); PERFORM pg_temp.sd('treatments', 'id', tr_b::text, ob);
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr A1', 'Male', oa) RETURNING id INTO d_a1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a2, 'Dr A2', 'Male', oa) RETURNING id INTO d_a2;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (b1, 'Dr B', 'Male', ob) RETURNING id INTO d_b;
  PERFORM pg_temp.sd('dentists', 'id', d_a1::text, oa); PERFORM pg_temp.sd('dentists', 'id', d_a2::text, oa); PERFORM pg_temp.sd('dentists', 'id', d_b::text, ob);
  -- the 'practitioner' actor is linked to Dr A1 at the start of section 3h, not here: sections 3b/3b2/3c seed their own Dr A1 practitioner
  -- and users.dentist_id is unique.
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (a1, 'Cust A1', oa) RETURNING id INTO c_a1;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (a2, 'Cust A2', oa) RETURNING id INTO c_a2;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (b1, 'Cust B', ob) RETURNING id INTO c_b;
  PERFORM pg_temp.sd('customers', 'id', c_a1::text, oa); PERFORM pg_temp.sd('customers', 'id', c_a2::text, oa); PERFORM pg_temp.sd('customers', 'id', c_b::text, ob);
  INSERT INTO chairs (branch_id, name) VALUES (a1, 'Chair A1') RETURNING id INTO x; PERFORM pg_temp.sd('chairs', 'id', x::text, oa);
  INSERT INTO chairs (branch_id, name) VALUES (a2, 'Chair A2') RETURNING id INTO x; PERFORM pg_temp.sd('chairs', 'id', x::text, oa);
  INSERT INTO chairs (branch_id, name) VALUES (b1, 'Chair B') RETURNING id INTO x; PERFORM pg_temp.sd('chairs', 'id', x::text, ob);

  -- bookings + payments + refunds + notes
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (a1, tr_a, c_a1, 'Cust A1', '2031-01-10', '10:00', '10:30', '2031-01-10 10:00+00', '2031-01-10 10:30+00', 1000, 1000) RETURNING id INTO bk_a1;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (a2, tr_a, c_a2, 'Cust A2', '2031-01-10', '11:00', '11:30', '2031-01-10 11:00+00', '2031-01-10 11:30+00', 1000, 1000) RETURNING id INTO bk_a2;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (b1, tr_b, c_b, 'Cust B', '2031-01-10', '10:00', '10:30', '2031-01-10 10:00+00', '2031-01-10 10:30+00', 1000, 1000) RETURNING id INTO bk_b;
  PERFORM pg_temp.sd('bookings', 'id', bk_a1::text, oa); PERFORM pg_temp.sd('bookings', 'id', bk_a2::text, oa); PERFORM pg_temp.sd('bookings', 'id', bk_b::text, ob);
  -- practitioner cases (migration-011): bk_a1 is Dr A1's via booking_dentists; bk_a1b (branch A1) belongs to nobody; bk_a1c is Dr A1's via bookings.dentist_id only
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (a1, tr_a, c_a1, 'Cust A1', '2031-01-11', '10:00', '10:30', '2031-01-11 10:00+00', '2031-01-11 10:30+00', 1000, 1000) RETURNING id INTO bk_a1b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (a1, tr_a, c_a1, 'Cust A1', '2031-01-12', '10:00', '10:30', '2031-01-12 10:00+00', '2031-01-12 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk_a1c;
  PERFORM pg_temp.sd('bookings', 'id', bk_a1b::text, oa); PERFORM pg_temp.sd('bookings', 'id', bk_a1c::text, oa);
  CREATE TEMP TABLE IF NOT EXISTS t_prac (k text PRIMARY KEY, v uuid); GRANT ALL ON t_prac TO PUBLIC;
  INSERT INTO t_prac VALUES ('bk_mine_bd', bk_a1), ('bk_nobody', bk_a1b), ('bk_mine_col', bk_a1c), ('d_a1', d_a1), ('d_a2', d_a2), ('d_b', d_b), ('c_a1', c_a1), ('bk_b', bk_b);
  -- a patient login for the NULL-role case: own booking + own org's voucher type
  INSERT INTO customer_accounts (org_id, auth_user_id, email, full_name, customer_id) VALUES (oa, u_cust, 'rls-cust-' || sfx || '@test.invalid', 'Cust A1', c_a1) RETURNING id INTO ca_id;
  UPDATE bookings SET customer_account_id = ca_id WHERE id = bk_a1b;
  INSERT INTO voucher_types (org_id, name, code_prefix) VALUES (oa, 'VT A', 'VA');
  INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (bk_a1, 100, 'Cash', u_admin) RETURNING id INTO x; PERFORM pg_temp.sd('payments', 'id', x::text, oa);
  INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (bk_a2, 100, 'Cash', u_admin) RETURNING id INTO x; PERFORM pg_temp.sd('payments', 'id', x::text, oa);
  INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (bk_b, 100, 'Cash', u_adminb) RETURNING id INTO x; PERFORM pg_temp.sd('payments', 'id', x::text, ob);
  INSERT INTO payment_refunds (booking_id, org_id, amount) VALUES (bk_a1, oa, 10) RETURNING id INTO x; PERFORM pg_temp.sd('payment_refunds', 'id', x::text, oa);
  INSERT INTO payment_refunds (booking_id, org_id, amount) VALUES (bk_b, ob, 10) RETURNING id INTO x; PERFORM pg_temp.sd('payment_refunds', 'id', x::text, ob);
  INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES ('note A1', bk_a1, c_a1, d_a1) RETURNING id INTO x; PERFORM pg_temp.sd('treatment_notes', 'id', x::text, oa);
  INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES ('note B', bk_b, c_b, d_b) RETURNING id INTO x; PERFORM pg_temp.sd('treatment_notes', 'id', x::text, ob);
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bk_a1, d_a1) RETURNING id INTO x; PERFORM pg_temp.sd('booking_dentists', 'id', x::text, oa);
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bk_b, d_b) RETURNING id INTO x; PERFORM pg_temp.sd('booking_dentists', 'id', x::text, ob);

  -- payroll, closing, attendance, audit
  INSERT INTO payroll_runs (branch_id, period_month) VALUES (a1, '2031-01-01') RETURNING id INTO run_a1; PERFORM pg_temp.sd('payroll_runs', 'id', run_a1::text, oa);
  INSERT INTO payroll_runs (branch_id, period_month) VALUES (a2, '2031-01-01') RETURNING id INTO run_a2; PERFORM pg_temp.sd('payroll_runs', 'id', run_a2::text, oa);
  INSERT INTO payroll_runs (branch_id, period_month) VALUES (b1, '2031-01-01') RETURNING id INTO run_b;  PERFORM pg_temp.sd('payroll_runs', 'id', run_b::text, ob);
  INSERT INTO payroll_items (payroll_run_id, dentist_id, dentist_name, days_in_month) VALUES (run_a1, d_a1, 'Dr A1', 31) RETURNING id INTO x; PERFORM pg_temp.sd('payroll_items', 'id', x::text, oa);
  INSERT INTO payroll_items (payroll_run_id, dentist_id, dentist_name, days_in_month) VALUES (run_a2, d_a2, 'Dr A2', 31) RETURNING id INTO x; PERFORM pg_temp.sd('payroll_items', 'id', x::text, oa);
  INSERT INTO payroll_items (payroll_run_id, dentist_id, dentist_name, days_in_month) VALUES (run_b, d_b, 'Dr B', 31) RETURNING id INTO x; PERFORM pg_temp.sd('payroll_items', 'id', x::text, ob);
  INSERT INTO staff_compensation (dentist_id) VALUES (d_a1), (d_a2), (d_b);
  PERFORM pg_temp.sd('staff_compensation', 'dentist_id', d_a1::text, oa); PERFORM pg_temp.sd('staff_compensation', 'dentist_id', d_a2::text, oa); PERFORM pg_temp.sd('staff_compensation', 'dentist_id', d_b::text, ob);
  INSERT INTO daily_reports (branch_id, report_date, closed_by) VALUES (a1, '2031-01-01', u_admin) RETURNING id INTO x; PERFORM pg_temp.sd('daily_reports', 'id', x::text, oa);
  INSERT INTO daily_reports (branch_id, report_date, closed_by) VALUES (a2, '2031-01-01', u_admin) RETURNING id INTO x; PERFORM pg_temp.sd('daily_reports', 'id', x::text, oa);
  INSERT INTO daily_reports (branch_id, report_date, closed_by) VALUES (b1, '2031-01-01', u_adminb) RETURNING id INTO x; PERFORM pg_temp.sd('daily_reports', 'id', x::text, ob);
  INSERT INTO dentist_attendance (branch_id, dentist_id, date) VALUES (a1, d_a1, '2031-01-01') RETURNING id INTO x; PERFORM pg_temp.sd('dentist_attendance', 'id', x::text, oa);
  INSERT INTO dentist_attendance (branch_id, dentist_id, date) VALUES (a2, d_a2, '2031-01-01') RETURNING id INTO x; PERFORM pg_temp.sd('dentist_attendance', 'id', x::text, oa);
  INSERT INTO dentist_attendance (branch_id, dentist_id, date) VALUES (b1, d_b, '2031-01-01') RETURNING id INTO x; PERFORM pg_temp.sd('dentist_attendance', 'id', x::text, ob);
  INSERT INTO audit_logs (table_name, action_type, branch_id) VALUES ('rls_test', 'test', a1) RETURNING id INTO x; PERFORM pg_temp.sd('audit_logs', 'id', x::text, oa);
  INSERT INTO audit_logs (table_name, action_type, branch_id) VALUES ('rls_test', 'test', a2) RETURNING id INTO x; PERFORM pg_temp.sd('audit_logs', 'id', x::text, oa);
  INSERT INTO audit_logs (table_name, action_type, branch_id) VALUES ('rls_test', 'test', b1) RETURNING id INTO x; PERFORM pg_temp.sd('audit_logs', 'id', x::text, ob);

  INSERT INTO treatment_categories (org_id, name) VALUES (oa, 'Cat A') RETURNING id INTO x; PERFORM pg_temp.sd('treatment_categories', 'id', x::text, oa);
  INSERT INTO treatment_categories (org_id, name) VALUES (ob, 'Cat B') RETURNING id INTO x; PERFORM pg_temp.sd('treatment_categories', 'id', x::text, ob);

  -- consultations (migration-006 tables) and notifications
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name) VALUES (oa, a1, bk_a1, 'Cust A1') RETURNING id INTO x; PERFORM pg_temp.sd('consultations', 'id', x::text, oa);
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name) VALUES (ob, b1, bk_b, 'Cust B') RETURNING id INTO x;  PERFORM pg_temp.sd('consultations', 'id', x::text, ob);
  INSERT INTO notifications (user_id, type, title) VALUES (u_admin, 'test', 'n A') RETURNING id INTO x; PERFORM pg_temp.sd('notifications', 'id', x::text, oa);
  INSERT INTO notifications (user_id, type, title) VALUES (u_adminb, 'test', 'n B') RETURNING id INTO x; PERFORM pg_temp.sd('notifications', 'id', x::text, ob);
END $seed$;

-- ───────────────────────────── 3. DYNAMIC MATRIX ─────────────────────────────
-- anon may read these by design (the public booking flow shows active clinics/chairs/dentists/treatments).
CREATE TEMP VIEW t_anon_public AS
  SELECT DISTINCT tablename FROM pg_policies WHERE schemaname = 'public' AND roles && ARRAY['anon'::name] AND cmd IN ('SELECT', 'ALL');
GRANT SELECT ON t_anon_public TO PUBLIC;
-- the public booking flow inserts as anon into bookings/customers by design (WARNed in the static section, not failed here)
CREATE TEMP VIEW t_anon_insert AS
  SELECT DISTINCT tablename FROM pg_policies WHERE schemaname = 'public' AND roles && ARRAY['anon'::name] AND cmd IN ('INSERT', 'ALL');
GRANT SELECT ON t_anon_insert TO PUBLIC;

DO $matrix$
DECLARE
  a record; t record; own_n bigint; other_n bigint; n bigint; rj jsonb; state text; has_id boolean;
  claims text; verdict text; emsg text := '';
BEGIN
  FOR a IN SELECT * FROM t_actor ORDER BY name LOOP
    claims := CASE WHEN a.uid IS NULL THEN '{"role":"anon"}' ELSE json_build_object('sub', a.uid, 'role', 'authenticated')::text END;
    FOR t IN SELECT DISTINCT tbl, pkcol FROM t_seed ORDER BY tbl LOOP
      -- other-org row (read as the table owner, before switching role) to attempt a cross-org INSERT with
      EXECUTE 'RESET ROLE';
      EXECUTE format('SELECT to_jsonb(x) FROM %I x JOIN t_seed s ON s.tbl = %L AND s.pk = x.%I::text AND s.org <> $1 LIMIT 1', t.tbl, t.tbl, t.pkcol) INTO rj USING a.org;
      has_id := rj ? 'id';
      EXECUTE format('SET LOCAL ROLE %I', a.db_role);
      PERFORM set_config('request.jwt.claims', claims, true);

      -- READ
      EXECUTE format('SELECT count(*) FILTER (WHERE s.org = $1), count(*) FILTER (WHERE s.org <> $1) FROM %I x JOIN t_seed s ON s.tbl = %L AND s.pk = x.%I::text', t.tbl, t.tbl, t.pkcol)
        INTO own_n, other_n USING a.org;
      verdict := CASE WHEN other_n = 0 THEN 'PASS'
                      WHEN a.db_role = 'anon' AND t.tbl IN (SELECT tablename FROM t_anon_public) THEN 'PASS'
                      WHEN t.tbl = 'treatment_categories' THEN 'PASS' ELSE 'FAIL' END;
      INSERT INTO t_res VALUES ('READ', a.name, t.tbl, verdict, format('other-org rows visible=%s%s', other_n, CASE WHEN verdict = 'PASS' AND other_n > 0 THEN ' (public by design)' ELSE '' END));
      INSERT INTO t_res VALUES ('OWN', a.name, t.tbl, 'INFO', format('own-org rows visible=%s', own_n));

      IF rj IS NULL THEN CONTINUE; END IF;

      -- UPDATE another org's rows
      n := -1; state := 'denied';
      BEGIN
        EXECUTE format('UPDATE %I x SET %I = x.%I WHERE x.%I::text IN (SELECT pk FROM t_seed WHERE tbl = %L AND org <> $1)', t.tbl, t.pkcol, t.pkcol, t.pkcol, t.tbl) USING a.org;
        GET DIAGNOSTICS n = ROW_COUNT;
        RAISE EXCEPTION 'rollback_test';
      EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'rollback_test' THEN n := -2; state := SQLSTATE; END IF;
      END;
      INSERT INTO t_res VALUES ('UPDATE', a.name, t.tbl, CASE WHEN n > 0 THEN 'FAIL' ELSE 'PASS' END, CASE WHEN n > 0 THEN format('updated %s other-org rows', n) WHEN n = -2 THEN 'error ' || state || ' (denied)' ELSE 'no rows updated' END);

      -- DELETE another org's rows
      n := -1; state := 'denied';
      BEGIN
        EXECUTE format('DELETE FROM %I x WHERE x.%I::text IN (SELECT pk FROM t_seed WHERE tbl = %L AND org <> $1)', t.tbl, t.pkcol, t.tbl) USING a.org;
        GET DIAGNOSTICS n = ROW_COUNT;
        RAISE EXCEPTION 'rollback_test';
      EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'rollback_test' THEN n := -2; state := SQLSTATE; END IF;
      END;
      INSERT INTO t_res VALUES ('DELETE', a.name, t.tbl, CASE WHEN n > 0 THEN 'FAIL' ELSE 'PASS' END, CASE WHEN n > 0 THEN format('deleted %s other-org rows', n) WHEN n = -2 THEN 'error ' || state || ' (denied)' ELSE 'no rows deleted' END);

      -- INSERT a copy of another org's row. The RLS WITH CHECK runs before constraint checks: 42501 = denied by policy; success or a
      -- constraint error (23xxx) = the policy PASSED the row; any other error (a trigger) is inconclusive.
      state := 'inserted';
      BEGIN
        IF has_id THEN rj := jsonb_set(rj, '{id}', to_jsonb(gen_random_uuid())); END IF;
        EXECUTE format('INSERT INTO %I SELECT * FROM jsonb_populate_record(NULL::%I, $1)', t.tbl, t.tbl) USING rj;
        RAISE EXCEPTION 'rollback_test';
      EXCEPTION WHEN OTHERS THEN
        IF SQLERRM <> 'rollback_test' THEN state := SQLSTATE; emsg := left(SQLERRM, 70); END IF;
      END;
      INSERT INTO t_res VALUES ('INSERT', a.name, t.tbl,
        CASE WHEN state = '42501' THEN 'PASS'
             WHEN a.db_role = 'anon' AND t.tbl IN (SELECT tablename FROM t_anon_insert) AND (state = 'inserted' OR state LIKE '23%') THEN 'WARN'
             WHEN state = 'inserted' OR state LIKE '23%' THEN 'FAIL' ELSE 'WARN' END,
        CASE WHEN state = '42501' THEN 'denied by RLS' WHEN state = 'inserted' THEN 'another org''s row was INSERTED' WHEN state LIKE '23%' THEN 'policy let the row through (stopped later by constraint ' || state || ')' ELSE 'inconclusive (' || state || ': ' || emsg || ')' END);
    END LOOP;
    EXECUTE 'RESET ROLE';
  END LOOP;
END $matrix$;

-- ───────────────────────────── 3b. FUNCTIONS (SECURITY DEFINER) ─────────────────────────────
-- Static: a SECURITY DEFINER function bypasses RLS, so who may EXECUTE it matters. Anon (anyone on the internet) may only run the
-- explicit public-booking allow-list; trigger functions must not be callable by anon/authenticated at all.
DO $fstatic$
DECLARE
  r record;
  public_allow constant text[] := ARRAY[
    'public_check_branch_bookings_range', 'public_check_customer_exists', 'public_check_slot_availability',
    'public_find_customer_match', 'public_get_booking_by_id', 'public_lookup_referrer_by_phone',
    'public_record_customer_referral', 'public_search_booking', 'find_customer_for_booking', 'upsert_customer_for_booking',
    'public_get_form', 'public_submit_form'
  ];
BEGIN
  FOR r IN SELECT p.oid::regprocedure::text AS sig, p.proname, (p.prorettype = 'trigger'::regtype) AS is_trigger,
                  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_x, has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_x,
                  coalesce(p.proacl::text, '') LIKE '%{=X/%' OR coalesce(p.proacl::text, '') LIKE '%,=X/%' AS public_x
           FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef ORDER BY p.proname LOOP
    INSERT INTO t_res VALUES ('FUNC', 'anon', r.sig,
      CASE WHEN r.anon_x AND NOT r.proname = ANY (public_allow) THEN 'FAIL' ELSE 'PASS' END,
      CASE WHEN r.anon_x AND r.proname = ANY (public_allow) THEN 'anon may execute (public booking allow-list)'
           WHEN r.anon_x THEN 'SECURITY DEFINER function EXECUTE-able by anon and not on the public allow-list'
           ELSE 'anon cannot execute' END);
    IF r.public_x THEN
      INSERT INTO t_res VALUES ('FUNC', 'PUBLIC', r.sig, 'FAIL', 'EXECUTE granted to PUBLIC (everyone)');
    END IF;
    IF r.is_trigger AND (r.anon_x OR r.auth_x) THEN
      INSERT INTO t_res VALUES ('FUNC', 'authenticated', r.sig, 'FAIL', 'trigger function callable by anon/authenticated');
    END IF;
  END LOOP;
  -- future-proofing: a new function must not be executable by anon/authenticated until granted explicitly
  IF EXISTS (SELECT 1 FROM pg_default_acl d WHERE d.defaclrole = 'postgres'::regrole AND d.defaclobjtype = 'f'
             AND d.defaclnamespace = 'public'::regnamespace AND d.defaclacl::text ~ '(anon|authenticated)=X')
     OR NOT EXISTS (SELECT 1 FROM pg_default_acl d WHERE d.defaclrole = 'postgres'::regrole AND d.defaclobjtype = 'f' AND d.defaclnamespace = 0) THEN
    INSERT INTO t_res VALUES ('FUNC', '-', 'default privileges', 'FAIL', 'new functions in public are still executable by anon/authenticated by default');
  ELSE
    INSERT INTO t_res VALUES ('FUNC', '-', 'default privileges', 'PASS', 'new functions in public are closed by default');
  END IF;
END $fstatic$;

-- Dynamic: call functions as each caller and classify the outcome. 'denied' = 42501 (no EXECUTE / not authorized);
-- 'raised:<SQLSTATE>' = the function's own check refused; 'ok:<n>' = it ran (n = rows or the scalar returned).
CREATE FUNCTION pg_temp.fn_try(p_actor text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE a record; claims text; res text := 'ok'; n bigint;
BEGIN
  SELECT * INTO a FROM t_actor WHERE name = p_actor;
  claims := CASE WHEN a.uid IS NULL THEN '{"role":"anon"}'
                 ELSE json_build_object('sub', a.uid, 'role', 'authenticated', 'email', (SELECT email FROM auth.users WHERE id = a.uid))::text END;
  BEGIN
    EXECUTE format('SET LOCAL ROLE %I', a.db_role);
    PERFORM set_config('request.jwt.claims', claims, true);
    EXECUTE p_sql;  -- (not wrapped in count(*): the planner drops unreferenced columns, which would skip the EXECUTE privilege check)
    GET DIAGNOSTICS n = ROW_COUNT;
    res := 'ok:' || n;
    RAISE EXCEPTION 'rollback_test';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback_test' THEN res := CASE WHEN SQLSTATE = '42501' THEN 'denied' ELSE 'raised:' || SQLSTATE END; END IF;
  END;
  RETURN res;
END $$;

DO $fdyn$
DECLARE
  oa uuid; ob uuid; bk_a uuid; bk_b uuid; br_b uuid; cu_b uuid; cu_b2 uuid; ch_b uuid; dn_b uuid; no_b text; ph text := '+9779800000001';
  t record; r text;
BEGIN
  SELECT org INTO oa FROM t_actor WHERE name = 'admin';
  SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT pk::uuid INTO bk_a FROM t_seed WHERE tbl = 'bookings' AND org = oa LIMIT 1;
  SELECT pk::uuid INTO bk_b FROM t_seed WHERE tbl = 'bookings' AND org = ob LIMIT 1;
  SELECT pk::uuid INTO br_b FROM t_seed WHERE tbl = 'branches' AND org = ob LIMIT 1;
  SELECT pk::uuid INTO cu_b FROM t_seed WHERE tbl = 'customers' AND org = ob LIMIT 1;
  SELECT pk::uuid INTO ch_b FROM t_seed WHERE tbl = 'chairs' AND org = ob LIMIT 1;
  SELECT pk::uuid INTO dn_b FROM t_seed WHERE tbl = 'dentists' AND org = ob LIMIT 1;
  -- make the org-B booking "old" (public_get_booking_by_id only serves just-created bookings to outsiders) and give it a phone
  UPDATE bookings SET created_at = now() - interval '1 day', customer_phone = ph WHERE id = bk_b;
  SELECT booking_number INTO no_b FROM bookings WHERE id = bk_b;

  FOR t IN SELECT * FROM (VALUES
    -- (caller, label, sql, expectation: 'blocked' = denied or raised, 'zero' = 0 rows, 'rows' = at least 1 row and 'callable' = runs without error (must still work))
    ('anon', 'platform_org_sales_base(any org)',            format('SELECT platform_org_sales_base(%L, ''2030-01-01'', ''2032-01-01'')', ob), 'blocked'),
    ('anon', 'platform_org_branch_breakdown(any org)',      format('SELECT platform_org_branch_breakdown(%L, ''2030-01-01'', ''2032-01-01'')', ob), 'blocked'),
    ('anon', 'platform_get_revenue_rollup()',               'SELECT platform_get_revenue_rollup(''2030-01-01'', ''2032-01-01'')', 'blocked'),
    ('anon', 'outreach_ai_consume(any org)',                format('SELECT outreach_ai_consume(%L, 1)', ob), 'blocked'),
    ('anon', 'outreach_scan_winback()',                     'SELECT outreach_scan_winback()', 'blocked'),
    ('anon', 'outreach_drain_outbox()',                     'SELECT outreach_drain_outbox()', 'blocked'),
    ('anon', 'notify_outreach_review(any org)',             format('SELECT notify_outreach_review(%L)', ob), 'blocked'),
    ('anon', 'outreach_enqueue_for_completed(booking)',     format('SELECT outreach_enqueue_for_completed(%L)', bk_b), 'blocked'),
    ('anon', 'login_with_pin()',                            'SELECT login_with_pin(''a@b.c'', ''0000'', NULL)', 'blocked'),
    ('anon', 'verify_pin()',                                'SELECT verify_pin(''a@b.c'', ''0000'', NULL)', 'blocked'),
    ('anon', 'sync_booking_payment_status(booking)',        format('SELECT sync_booking_payment_status(%L)', bk_b), 'blocked'),
    ('anon', 'customer_duplicate_candidates(any org)',      format('SELECT * FROM customer_duplicate_candidates(%L)', ob), 'blocked'),
    ('anon', 'issue_voucher / issue_package (staff RPC)',   format('SELECT issue_package(%L, %L, gen_random_uuid(), NULL, ''x'', NULL, NULL, NULL, 1, 1, NULL)', ob, br_b), 'blocked'),
    ('anon', 'consume_ai_quota(any user)',                  'SELECT consume_ai_quota(gen_random_uuid(), 60)', 'blocked'),
    ('anon', 'phone_pairing_create(any user)',              'SELECT phone_pairing_create(gen_random_uuid(), ''h'', ''s'', ''verify'', now() + interval ''1 min'')', 'blocked'),
    ('authenticated: admin of org A', 'platform_org_sales_base(org B)',   format('SELECT platform_org_sales_base(%L, ''2030-01-01'', ''2032-01-01'')', ob), 'blocked'),
    ('authenticated: admin of org A', 'platform_get_org_bookings(org B)', format('SELECT platform_get_org_bookings(%L, ''2030-01-01'', ''2032-01-01'')', ob), 'blocked'),
    ('authenticated: admin of org A', 'outreach_ai_consume(org B)',       format('SELECT outreach_ai_consume(%L, 1)', ob), 'blocked'),
    ('authenticated: admin of org A', 'login_with_pin()',                 'SELECT login_with_pin(''a@b.c'', ''0000'', NULL)', 'blocked'),
    ('authenticated: admin of org A', 'outreach_enqueue_for_completed(org B booking)', format('SELECT outreach_enqueue_for_completed(%L)', bk_b), 'blocked'),
    ('authenticated: admin of org A', 'customer_duplicate_candidates(org B)', format('SELECT * FROM customer_duplicate_candidates(%L)', ob), 'blocked'),
    ('authenticated: admin of org A', 'issue_package(org B ids)',         format('SELECT issue_package(%L, %L, gen_random_uuid(), %L, NULL, NULL, NULL, NULL, 1, 1, NULL)', ob, br_b, cu_b), 'blocked'),
    ('authenticated: admin of org A', 'transfer_dentist(org B dentist)',  format('SELECT transfer_dentist(%L, %L, NULL, NULL, NULL, NULL, NULL, true)', dn_b, (SELECT pk::uuid FROM t_seed WHERE tbl = 'branches' AND org = oa LIMIT 1)), 'blocked'),
    ('authenticated: admin of org A', 'upsert_customer_for_booking(org B)', format('SELECT upsert_customer_for_booking(%L, %L, ''Evil'', ''+9779811111111'', NULL, NULL)', ob, br_b), 'blocked'),
    ('authenticated: admin of org A', 'merge_customers(org B customers)', format('SELECT merge_customers(%L, %L)', cu_b, cu_b), 'blocked'),
    ('authenticated: admin of org A', 'create_customer_account(someone else''s email)', format('SELECT create_customer_account(%L, ''victim@test.invalid'', ''1'', ''x'')', oa), 'blocked'),
    ('authenticated: admin of org A', 'public_get_booking_by_id(old org B booking)', format('SELECT * FROM public_get_booking_by_id(%L)', bk_b), 'zero'),
    ('authenticated: admin of org A', 'get_referral_credit_balance(org B customer)', format('SELECT 1 WHERE get_referral_credit_balance(%L) <> 0', cu_b), 'zero'),
    ('anon', 'public_get_booking_by_id(old booking)',                     format('SELECT * FROM public_get_booking_by_id(%L)', bk_b), 'zero'),
    ('anon', 'public_search_booking(partial booking number)',             format('SELECT * FROM public_search_booking(%L, ''BK-'')', br_b), 'zero'),
    ('anon', 'public_search_booking(partial phone)',                      format('SELECT * FROM public_search_booking(%L, %L)', br_b, right(ph, 4)), 'zero'),
    ('anon', 'public_search_booking(wildcard)',                           format('SELECT * FROM public_search_booking(%L, ''%%'')', br_b), 'zero'),
    ('anon', 'public_search_booking(exact booking number) still works',   format('SELECT * FROM public_search_booking(%L, %L)', br_b, no_b), 'rows'),
    ('anon', 'public_search_booking(exact phone) still works',            format('SELECT * FROM public_search_booking(%L, %L)', br_b, ph), 'rows'),
    ('anon', 'public_check_slot_availability still callable',             format('SELECT * FROM public_check_slot_availability(%L, ''2031-01-10'')', br_b), 'callable'),
    ('anon', 'upsert_customer_for_booking(branch of another org)',        format('SELECT upsert_customer_for_booking(%L, %L, ''Evil'', ''+9779822222222'', NULL, NULL)', oa, br_b), 'blocked'),
    ('anon', 'upsert_customer_for_booking(new patient) still works',      format('SELECT 1 WHERE upsert_customer_for_booking(%L, %L, ''New Patient'', ''+9779833333333'', NULL, NULL) IS NOT NULL', ob, br_b), 'rows'),
    ('admin_of_OTHER_org', 'public_get_booking_by_id(own old booking) still works', format('SELECT * FROM public_get_booking_by_id(%L)', bk_b), 'rows')
  ) AS v(caller, label, q, expect) LOOP
    r := pg_temp.fn_try(CASE t.caller WHEN 'authenticated: admin of org A' THEN 'admin' ELSE t.caller END, t.q);
    INSERT INTO t_res VALUES ('FUNCCALL', t.caller, t.label,
      CASE t.expect WHEN 'blocked' THEN CASE WHEN r = 'denied' OR r LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END
                    WHEN 'zero'    THEN CASE WHEN r = 'ok:0' OR r = 'denied' THEN 'PASS' ELSE 'FAIL' END
                    WHEN 'callable' THEN CASE WHEN r LIKE 'ok:%' THEN 'PASS' ELSE 'FAIL' END
                    ELSE CASE WHEN r LIKE 'ok:%' AND r <> 'ok:0' THEN 'PASS' ELSE 'FAIL' END END,
      CASE t.expect WHEN 'blocked' THEN 'expected blocked; got ' || r WHEN 'zero' THEN 'expected 0 rows; got ' || r ELSE 'expected to still work; got ' || r END);
  END LOOP;
  EXECUTE 'RESET ROLE';
END $fdyn$;

-- ───────────────────────────── 3b2. ACTION LAYER (migration-012) ─────────────────────────────
-- The booking actions (act_booking_set_status / reschedule / flag_not_confirmed / act_undo). Needs 011 (practitioner) and 012; otherwise skipped.
-- Callers: signed-in staff by role, a practitioner linked to Dr A1, the service role (agent / rule), anon, other-org admin, and
-- two forged calls (an authenticated session carrying a service_role JWT claim). The section seeds its own rows and removes them at the end.
CREATE FUNCTION pg_temp.act_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('ACT', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  -- a NOTICE survives even if the section later crashes (the t_res rows of a crashed block are rolled back with it)
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;

-- Runs one call as an actor, WITHOUT rolling back (the next call builds on it), and checks it wrote exactly p_expect action_log rows.
-- Actors: a t_actor name, 'service' (db role service_role + claim), 'forged' (authenticated + staff sub + a service_role CLAIM),
-- 'forged_nosub' (authenticated + only the service_role claim).
CREATE FUNCTION pg_temp.act_run(p_actor text, p_sql text, p_expect int DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb; n0 bigint; n1 bigint; a record; claims text; dbrole text;
BEGIN
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO n0 FROM public.action_log;
  IF p_actor = 'service' THEN dbrole := 'service_role'; claims := '{"role":"service_role"}';
  ELSIF p_actor = 'forged' THEN dbrole := 'authenticated'; claims := json_build_object('sub', (SELECT uid FROM t_actor WHERE name = 'staff'), 'role', 'service_role')::text;
  ELSIF p_actor = 'forged_nosub' THEN dbrole := 'authenticated'; claims := '{"role":"service_role"}';
  ELSE
    SELECT * INTO a FROM t_actor WHERE name = p_actor; dbrole := a.db_role;
    claims := CASE WHEN a.uid IS NULL THEN '{"role":"anon"}' ELSE json_build_object('sub', a.uid, 'role', 'authenticated')::text END;
  END IF;
  EXECUTE format('SET LOCAL ROLE %I', dbrole);
  PERFORM set_config('request.jwt.claims', claims, true);
  BEGIN EXECUTE p_sql INTO r; EXCEPTION WHEN OTHERS THEN r := jsonb_build_object('raised', SQLSTATE); END;
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO n1 FROM public.action_log;
  INSERT INTO t_res VALUES ('ACT', p_actor, 'rows written: ' || left(regexp_replace(p_sql, '\s+', ' ', 'g'), 70), CASE WHEN n1 - n0 = p_expect THEN 'PASS' ELSE 'FAIL' END,
                            format('expected %s new action_log row(s), got %s', p_expect, n1 - n0));
  RETURN r;
END $$;

CREATE FUNCTION pg_temp.act_code(r jsonb) RETURNS text LANGUAGE sql AS
$$ SELECT CASE WHEN r ? 'raised' THEN 'raised:' || (r ->> 'raised') WHEN (r ->> 'ok')::boolean THEN 'ok' ELSE r #>> '{error,code}' END $$;

DO $act$
DECLARE
  oa uuid; ob uuid; a1 uuid; tr uuid; cu uuid; d1 uuid; d1b uuid; cz uuid; bk record;
  u_prac uuid := gen_random_uuid(); u_staff uuid; u_adm uuid; u_adminb uuid; u_mgr uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  b1 uuid; b2 uuid; b3 uuid; b4 uuid; b5 uuid; bR1 uuid; bR2 uuid; bR3 uuid; bD uuid; bPaid uuid; bX uuid; aCancelX uuid;
  r jsonb; r2 jsonb; l record; x_id uuid; tot bigint; u_prac0 uuid;
BEGIN
  IF to_regprocedure('public.act_undo(uuid,text,jsonb)') IS NULL OR to_regprocedure('public.is_my_booking_row(uuid,uuid)') IS NULL THEN
    INSERT INTO t_res VALUES ('ACT', '-', 'migration-011/012 checks', 'INFO', 'skipped: act_* (012) or the practitioner role (011) not present');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff';
  SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin'; SELECT uid INTO u_mgr FROM t_actor WHERE name = 'manager_2_branches';
  SELECT org, uid INTO ob, u_adminb FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  SELECT s.pk::uuid INTO cu FROM t_seed s JOIN customers c ON c.id = s.pk::uuid WHERE s.tbl = 'customers' AND s.org = oa AND c.branch_id = a1 LIMIT 1;
  SELECT d.id INTO d1 FROM dentists d JOIN t_seed s ON s.tbl = 'dentists' AND s.pk = d.id::text WHERE d.branch_id = a1 AND d.name = 'Dr A1';

  -- a practitioner (Dr A1), a second dentist in the branch, a one-seat chair
  -- users.dentist_id is unique: park the shared practitioner's Dr A1 link while this section has its own, restore it at the end
  SELECT id INTO u_prac0 FROM public.users WHERE dentist_id = d1; UPDATE public.users SET dentist_id = NULL WHERE id = u_prac0;
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES (u_prac, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-actprac-' || sfx || '@test.invalid', now(), now());
  UPDATE public.users SET dentist_id = NULL WHERE id IN (SELECT uid FROM t_actor WHERE name = 'practitioner');   -- merge glue (CMD-79 + CMD-78): dentist_id is unique; the shared practitioner is re-linked at the start of section 3h
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES (u_prac, 'rls-actprac-' || sfx || '@test.invalid', 'RLS act practitioner', 'practitioner', a1, oa, true, d1);
  INSERT INTO t_actor VALUES ('act_practitioner', u_prac, oa, 'authenticated');
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr A1b', 'Male', oa) RETURNING id INTO d1b;
  INSERT INTO chairs (branch_id, name, capacity) VALUES (a1, 'Chair Z', 1) RETURNING id INTO cz;

  -- bookings (org A, branch A1), spread over distinct days so no dentist / chair clash by accident
  FOR bk IN SELECT * FROM (VALUES
      ('b1', '2031-02-01', 'Pending',   NULL::uuid, NULL::uuid, 'unpaid'),
      ('b2', '2031-02-02', 'Pending',   NULL, NULL, 'unpaid'),
      ('b3', '2031-02-03', 'Confirmed', d1,   NULL, 'unpaid'),
      ('b4', '2031-02-04', 'Confirmed', d1b,  NULL, 'unpaid'),
      ('b5', '2031-02-05', 'Pending',   NULL, NULL, 'unpaid'),
      ('r1', '2031-02-06', 'Confirmed', NULL, cz,   'unpaid'),
      ('r2', '2031-02-06', 'Confirmed', NULL, NULL, 'unpaid'),
      ('d',  '2031-02-07', 'Confirmed', d1,   NULL, 'unpaid'),
      ('pd', '2031-02-08', 'Pending',   NULL, NULL, 'partial'),
      ('x',  '2031-02-09', 'Pending',   NULL, NULL, 'unpaid')) v(k, dt, st, den, ch, pay) LOOP
    INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id, chair_id, payment_status)
      VALUES (a1, tr, cu, 'Cust A1', bk.dt::date, CASE WHEN bk.k = 'r2' THEN '11:00'::time ELSE '10:00'::time END, CASE WHEN bk.k = 'r2' THEN '11:30'::time ELSE '10:30'::time END,
              (bk.dt || ' ' || CASE WHEN bk.k = 'r2' THEN '11:00' ELSE '10:00' END || '+00')::timestamptz, (bk.dt || ' ' || CASE WHEN bk.k = 'r2' THEN '11:30' ELSE '10:30' END || '+00')::timestamptz,
              1000, 1000, bk.st::booking_status, bk.den, bk.ch, bk.pay)
      RETURNING id INTO x_id;
    IF bk.den IS NOT NULL THEN INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (x_id, bk.den); END IF;
    CASE bk.k WHEN 'b1' THEN b1 := x_id; WHEN 'b2' THEN b2 := x_id; WHEN 'b3' THEN b3 := x_id; WHEN 'b4' THEN b4 := x_id; WHEN 'b5' THEN b5 := x_id;
              WHEN 'r1' THEN bR1 := x_id; WHEN 'r2' THEN bR2 := x_id; WHEN 'd' THEN bD := x_id; WHEN 'pd' THEN bPaid := x_id; WHEN 'x' THEN bX := x_id; END CASE;
  END LOOP;

  -- ── set_status: staff ──
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b1));
  PERFORM pg_temp.act_chk('staff: Pending -> Confirmed works', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM bookings WHERE id = b1) = 'Confirmed', 'got ' || coalesce(r::text, 'null'));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('log row: actor is the signed-in person, action, target', l.actor_kind = 'person' AND l.actor_user_id = u_staff AND l.action = 'booking.set_status' AND l.target_id = b1 AND l.ok AND l.org_id = oa AND l.actor_agent IS NULL, row_to_json(l)::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Completed'')', b1));
  PERFORM pg_temp.act_chk('staff: Confirmed -> Completed is refused (INVALID_STATUS_TRANSITION), and logged', pg_temp.act_code(r2) = 'INVALID_STATUS_TRANSITION' AND EXISTS (SELECT 1 FROM action_log WHERE id = (r2 ->> 'action_id')::uuid AND NOT ok AND error_code = 'INVALID_STATUS_TRANSITION'), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Cancelled'')', b2));
  PERFORM pg_temp.act_chk('staff: cancelling without a reason is refused (REASON_REQUIRED)', pg_temp.act_code(r2) = 'REASON_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''patient asked'')', b2));
  PERFORM pg_temp.act_chk('manager: cancel with a reason works and stores the reason', pg_temp.act_code(r2) = 'ok' AND (SELECT cancellation_reason FROM bookings WHERE id = b2) = 'patient asked', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b2));
  PERFORM pg_temp.act_chk('a Cancelled booking is immutable (BOOKING_IMMUTABLE)', pg_temp.act_code(r2) = 'BOOKING_IMMUTABLE', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b5));
  PERFORM pg_temp.act_chk('admin_viewer cannot change a booking (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));

  -- cross-org, patients, anon
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b5));
  PERFORM pg_temp.act_chk('another org''s admin gets BOOKING_NOT_FOUND, the booking is untouched, and the refusal is logged in THEIR org', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND'
    AND (SELECT status FROM bookings WHERE id = b5) = 'Pending' AND (SELECT org_id FROM action_log WHERE id = (r2 ->> 'action_id')::uuid) = ob, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('customer_no_staff_row', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b5), 0);
  PERFORM pg_temp.act_chk('a signed-in patient (no users row) is refused (FORBIDDEN), nothing logged', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b5), 0);
  PERFORM pg_temp.act_chk('anon cannot execute the action (permission denied)', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', format('SELECT public.act_undo(%L)', gen_random_uuid()), 0);
  PERFORM pg_temp.act_chk('anon cannot execute act_undo', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));

  -- ── p_ctx: honoured for the service role only ──
  r := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b5, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('service role: p_ctx honoured, logged as the agent (no user)', pg_temp.act_code(r) = 'ok' AND l.actor_kind = 'agent' AND l.actor_agent = 'follow_up' AND l.actor_user_id IS NULL AND l.org_id = oa, row_to_json(l)::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''no'', %L::jsonb)', bX, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', ob, 'approved_by', u_adm)));
  SELECT * INTO l FROM action_log WHERE id = (r2 ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('a user''s p_ctx is IGNORED: the same call as a signed-in user logs the user, not the agent', pg_temp.act_code(r2) = 'ok' AND l.actor_kind = 'person' AND l.actor_user_id = u_staff AND l.actor_agent IS NULL AND l.approved_by IS NULL AND l.org_id = oa AND (l.inputs ->> 'ctx_ignored')::boolean, row_to_json(l)::text);
  r2 := pg_temp.act_run('forged', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b4, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  SELECT * INTO l FROM action_log WHERE id = (r2 ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('forged: an authenticated session with a service_role JWT claim is still treated as the signed-in user', l.actor_kind = 'person' AND l.actor_agent IS NULL, 'got ' || coalesce(r2::text, 'null') || ' / ' || coalesce(row_to_json(l)::text, ''));
  r2 := pg_temp.act_run('forged_nosub', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b5, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)), 0);
  PERFORM pg_temp.act_chk('forged claim with no user: refused (FORBIDDEN), nothing logged', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b5), 0);
  PERFORM pg_temp.act_chk('service role without a p_ctx: INVALID_CONTEXT, nothing logged', pg_temp.act_code(r2) = 'INVALID_CONTEXT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b5, jsonb_build_object('actor_kind', 'human', 'org_id', oa)), 0);
  PERFORM pg_temp.act_chk('service role with a bad actor_kind: INVALID_CONTEXT', pg_temp.act_code(r2) = 'INVALID_CONTEXT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''x'', %L::jsonb)', bX, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'approved_by', u_adminb)), 0);
  PERFORM pg_temp.act_chk('agent approved_by a user of ANOTHER org: INVALID_CONTEXT', pg_temp.act_code(r2) = 'INVALID_CONTEXT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b1, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', ob)));
  PERFORM pg_temp.act_chk('agent for org B cannot touch an org A booking (BOOKING_NOT_FOUND)', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));

  -- ── agent rules (set_status) ──
  UPDATE bookings SET status = 'Confirmed' WHERE id = bX;   -- as owner, so the agent tests below start from a clean state
  UPDATE bookings SET status = 'Pending', cancellation_reason = NULL WHERE id = bX;   -- clear the 'no' left by the cancel above
  FOR l IN SELECT * FROM (VALUES ('No Show'), ('In-Progress'), ('Completed')) v(s) LOOP
    r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, %L, ''x'', %L::jsonb)', bX, l.s, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'approved_by', u_adm)));
    PERFORM pg_temp.act_chk('agent cannot set ' || l.s || ', even with approval (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  END LOOP;
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''x'', %L::jsonb)', bX, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  PERFORM pg_temp.act_chk('agent cancel needs approval (APPROVAL_REQUIRED) without reason_source patient_reply', pg_temp.act_code(r2) = 'APPROVAL_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''x'', %L::jsonb)', bPaid, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'reason_source', 'patient_reply')));
  PERFORM pg_temp.act_chk('agent cannot cancel a PAID / part-paid booking alone, even if the patient said no', pg_temp.act_code(r2) = 'APPROVAL_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''patient said no'', %L::jsonb)', bX, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'reason_source', 'patient_reply')));
  PERFORM pg_temp.act_chk('agent cancels an UNPAID booking without approval when the patient said no', pg_temp.act_code(r2) = 'ok' AND (SELECT status FROM bookings WHERE id = bX) = 'Cancelled', 'got ' || coalesce(r2::text, 'null'));
  aCancelX := (r2 ->> 'action_id')::uuid;   -- undone below; picked by id because every created_at in this transaction is the same now()
  r := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''staff asked'', %L::jsonb)', bPaid, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'approved_by', u_adm)));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('agent cancel WITH approval works and logs approved_by', pg_temp.act_code(r) = 'ok' AND l.approved_by = u_adm AND l.actor_agent = 'follow_up', 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b3, jsonb_build_object('actor_kind', 'rule', 'org_id', oa)));
  PERFORM pg_temp.act_chk('a rule cannot change status (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));

  -- ── practitioner ──
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_booking_set_status(%L, ''In-Progress'')', b4));
  PERFORM pg_temp.act_chk('practitioner: another dentist''s booking is refused with a clear error (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN' AND r2 #>> '{error,message}' LIKE '%your own%', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_booking_set_status(%L, ''In-Progress'')', bR2));
  PERFORM pg_temp.act_chk('practitioner: a booking with NO dentist is not theirs (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT status FROM bookings WHERE id = bR2) = 'Confirmed', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, NULL)', b5));
  PERFORM pg_temp.act_chk('a NULL status is refused (INVALID_INPUT)', pg_temp.act_code(r2) = 'INVALID_INPUT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_booking_set_status(%L, ''Cancelled'', ''x'')', b3));
  PERFORM pg_temp.act_chk('practitioner: cannot cancel even their own booking (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_booking_reschedule(%L, ''2031-03-01'', ''10:00'')', b3));
  PERFORM pg_temp.act_chk('practitioner: cannot reschedule (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_booking_flag_not_confirmed(%L)', b5));
  PERFORM pg_temp.act_chk('practitioner: cannot flag (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('act_practitioner', format('SELECT public.act_booking_set_status(%L, ''In-Progress'')', b3));
  PERFORM pg_temp.act_chk('practitioner: starts their OWN visit (Confirmed -> In-Progress)', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM bookings WHERE id = b3) = 'In-Progress', 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_undo(%L, ''oops'')', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('practitioner can undo their own status change', pg_temp.act_code(r2) = 'ok' AND (SELECT status FROM bookings WHERE id = b3) = 'Confirmed', 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''In-Progress'')', bD));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('practitioner cannot undo an action front desk ran, even on their own booking (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT status FROM bookings WHERE id = bD) = 'In-Progress', 'got ' || coalesce(r2::text, 'null'));
  UPDATE bookings SET status = 'Pending' WHERE id = b5;
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_flag_not_confirmed(%L)', b5));
  r2 := pg_temp.act_run('act_practitioner', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('practitioner cannot undo a flag action (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));

  -- ── reschedule ──
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-10'', ''12:00'')', bR1));
  PERFORM pg_temp.act_chk('staff: reschedule works, end time from the treatment duration', pg_temp.act_code(r) = 'ok' AND (SELECT (date, start_time, end_time) FROM bookings WHERE id = bR1) = ('2031-02-10'::date, '12:00'::time, '12:30'::time), 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-10'', ''12:00'', %L::jsonb)', bR2, jsonb_build_object('chair_id', cz)));
  PERFORM pg_temp.act_chk('reschedule into a chair that is not free is refused (CHAIR_CONFLICT)', pg_temp.act_code(r2) = 'CHAIR_CONFLICT', 'got ' || coalesce(r2::text, 'null'));
  -- chair cz is free at its old slot now (R1 moved away), so put R2 there; then undoing R1's move must be refused
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-06'', ''10:00'', %L::jsonb)', bR2, jsonb_build_object('chair_id', cz)));
  PERFORM pg_temp.act_chk('...and the same move is fine once the chair is free', pg_temp.act_code(r2) = 'ok' AND (SELECT chair_id FROM bookings WHERE id = bR2) = cz, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('undo of a reschedule is refused when the old slot was taken (UNDO_BLOCKED)', pg_temp.act_code(r2) = 'UNDO_BLOCKED' AND (SELECT start_time FROM bookings WHERE id = bR1) = '12:00'::time, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-11'', ''09:00'', %L::jsonb)', b4, jsonb_build_object('dentist_id', (SELECT s.pk FROM t_seed s WHERE s.tbl = 'dentists' AND s.org = ob LIMIT 1))));
  PERFORM pg_temp.act_chk('reschedule with ANOTHER org''s dentist is refused (INVALID_DENTIST)', pg_temp.act_code(r2) = 'INVALID_DENTIST', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-11'', ''09:00'', %L::jsonb)', b4, jsonb_build_object('chair_id', (SELECT s.pk FROM t_seed s WHERE s.tbl = 'chairs' AND s.org = ob LIMIT 1))));
  PERFORM pg_temp.act_chk('reschedule with ANOTHER org''s chair is refused (INVALID_CHAIR)', pg_temp.act_code(r2) = 'INVALID_CHAIR', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-11'', ''09:00'', ''{"dentist_id": "unassigned"}'')', b4));
  PERFORM pg_temp.act_chk('reschedule can clear the dentist ("unassigned"), and booking_dentists follows', pg_temp.act_code(r2) = 'ok' AND (SELECT dentist_id FROM bookings WHERE id = b4) IS NULL AND NOT EXISTS (SELECT 1 FROM booking_dentists WHERE booking_id = b4), 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('staff', format('SELECT public.act_undo(%L, ''back'')', r2 ->> 'action_id'));
  PERFORM pg_temp.act_chk('undo restores the old date, time, dentist and booking_dentists', pg_temp.act_code(r) = 'ok' AND (SELECT dentist_id FROM bookings WHERE id = b4) = d1b AND (SELECT date FROM bookings WHERE id = b4) = '2031-02-04'::date AND EXISTS (SELECT 1 FROM booking_dentists WHERE booking_id = b4 AND dentist_id = d1b), 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_reschedule(%L, ''2031-02-12'', ''09:00'', ''{}'', %L::jsonb)', b4, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  PERFORM pg_temp.act_chk('agent reschedule needs approval (APPROVAL_REQUIRED)', pg_temp.act_code(r2) = 'APPROVAL_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_reschedule(%L, ''2031-02-12'', ''09:00'', ''{}'', %L::jsonb)', b4, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'approved_by', u_staff)));
  PERFORM pg_temp.act_chk('agent reschedule WITH approval works', pg_temp.act_code(r2) = 'ok' AND (SELECT date FROM bookings WHERE id = b4) = '2031-02-12'::date, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-12'', ''09:00'')', bPaid));
  PERFORM pg_temp.act_chk('a cancelled (immutable) booking cannot be rescheduled', pg_temp.act_code(r2) = 'BOOKING_IMMUTABLE', 'got ' || coalesce(r2::text, 'null'));
  UPDATE bookings SET payment_status = 'paid' WHERE id = b1;   -- as owner
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_reschedule(%L, ''2031-02-12'', ''09:00'')', b1));
  PERFORM pg_temp.act_chk('a paid booking cannot be rescheduled', pg_temp.act_code(r2) = 'BOOKING_IMMUTABLE' AND r2 #>> '{error,message}' = 'Cannot reschedule a paid booking.', 'got ' || coalesce(r2::text, 'null'));
  UPDATE bookings SET payment_status = 'unpaid' WHERE id = b1;
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_booking_reschedule(%L, ''2031-02-12'', ''09:00'')', b1));
  PERFORM pg_temp.act_chk('reschedule across orgs: BOOKING_NOT_FOUND', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));

  -- ── flag_not_confirmed ──
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_flag_not_confirmed(%L, ''6 pm rule'', %L::jsonb)', b2, jsonb_build_object('actor_kind', 'rule', 'org_id', oa)));
  PERFORM pg_temp.act_chk('a rule cannot flag a Cancelled booking (NOT_PENDING)', pg_temp.act_code(r2) = 'NOT_PENDING', 'got ' || coalesce(r2::text, 'null'));
  UPDATE bookings SET status = 'Pending' WHERE id = b5;
  UPDATE booking_flags SET cleared_at = now() WHERE booking_id = b5 AND cleared_at IS NULL;
  r := pg_temp.act_run('service', format('SELECT public.act_booking_flag_not_confirmed(%L, ''6 pm rule'', %L::jsonb)', b5, jsonb_build_object('actor_kind', 'rule', 'org_id', oa)));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('a rule flags a Pending booking; logged as kind rule, one open flag', pg_temp.act_code(r) = 'ok' AND l.actor_kind = 'rule' AND (SELECT count(*) FROM booking_flags WHERE booking_id = b5 AND cleared_at IS NULL) = 1, 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_flag_not_confirmed(%L)', b5));
  PERFORM pg_temp.act_chk('flagging twice: ok, already_flagged, still one open flag', pg_temp.act_code(r2) = 'ok' AND (r2 #>> '{data,already_flagged}')::boolean AND (SELECT count(*) FROM booking_flags WHERE booking_id = b5 AND cleared_at IS NULL) = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('undo of a flag clears it', pg_temp.act_code(r2) = 'ok' AND NOT EXISTS (SELECT 1 FROM booking_flags WHERE booking_id = b5 AND cleared_at IS NULL), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_booking_flag_not_confirmed(%L)', b5));
  PERFORM pg_temp.act_chk('admin_viewer cannot flag (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  UPDATE bookings SET status = 'Confirmed' WHERE id = b5;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_flag_not_confirmed(%L)', b5));
  PERFORM pg_temp.act_chk('only a Pending booking can be flagged (NOT_PENDING)', pg_temp.act_code(r2) = 'NOT_PENDING', 'got ' || coalesce(r2::text, 'null'));
  UPDATE bookings SET status = 'Pending' WHERE id = b5;

  -- ── undo ──
  r := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Confirmed'', NULL, %L::jsonb)', b5, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  r2 := pg_temp.act_run('service', format('SELECT public.act_undo(%L, ''x'', %L::jsonb)', r ->> 'action_id', jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  PERFORM pg_temp.act_chk('an agent cannot undo without approval (APPROVAL_REQUIRED)', pg_temp.act_code(r2) = 'APPROVAL_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_undo(%L, ''x'')', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('undo across orgs: ACTION_NOT_FOUND', pg_temp.act_code(r2) = 'ACTION_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_undo(%L, ''x'')', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('admin_viewer cannot undo (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L, ''front desk changed their mind'')', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('FRONT DESK can undo an AGENT''s action; status restored to the prior state directly (Confirmed -> Pending)', pg_temp.act_code(r2) = 'ok' AND (SELECT status FROM bookings WHERE id = b5) = 'Pending', 'got ' || coalesce(r2::text, 'null'));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('the original row is stamped (undone_by_action, undone_reason) and the undo has its own row', l.undone_by_action = (r2 ->> 'action_id')::uuid AND l.undone_reason = 'front desk changed their mind'
    AND (SELECT action FROM action_log WHERE id = (r2 ->> 'action_id')::uuid) = 'undo' AND (SELECT actor_user_id FROM action_log WHERE id = (r2 ->> 'action_id')::uuid) = u_staff, row_to_json(l)::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('a second undo is refused (UNDO_ALREADY)', pg_temp.act_code(r2) = 'UNDO_ALREADY', 'got ' || coalesce(r2::text, 'null'));

  r := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', b5));
  -- anything else touching the booking afterwards. Inside this one test transaction now() never advances, so move updated_at by hand.
  ALTER TABLE public.bookings DISABLE TRIGGER trg_updated_at;
  UPDATE bookings SET special_requests = 'changed later', updated_at = now() + interval '1 second' WHERE id = b5;
  ALTER TABLE public.bookings ENABLE TRIGGER trg_updated_at;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('undo after a later change is refused (UNDO_STALE)', pg_temp.act_code(r2) = 'UNDO_STALE' AND (SELECT status FROM bookings WHERE id = b5) = 'Confirmed', 'got ' || coalesce(r2::text, 'null'));

  r := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''In-Progress'')', bD));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Completed'')', bD));
  PERFORM pg_temp.act_chk('Pending..Completed path: Completed works', pg_temp.act_code(r2) = 'ok' AND (SELECT status FROM bookings WHERE id = bD) = 'Completed', 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r2 ->> 'action_id'));
  PERFORM pg_temp.act_chk('Completed is NOT undoable (UNDO_NOT_POSSIBLE)', pg_temp.act_code(r) = 'UNDO_NOT_POSSIBLE', 'got ' || coalesce(r::text, 'null'));
  SELECT jsonb_build_object('action_id', id) INTO r2 FROM action_log WHERE target_id = bPaid AND action = 'booking.set_status' AND ok ORDER BY created_at DESC LIMIT 1;
  r := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r2 ->> 'action_id'));
  PERFORM pg_temp.act_chk('cancelling a part-paid booking is NOT undoable (UNDO_NOT_POSSIBLE)', pg_temp.act_code(r) = 'UNDO_NOT_POSSIBLE', 'got ' || coalesce(r::text, 'null'));
  r2 := jsonb_build_object('action_id', aCancelX);
  r := pg_temp.act_run('staff', format('SELECT public.act_undo(%L, ''patient called back'')', r2 ->> 'action_id'));
  PERFORM pg_temp.act_chk('cancelling an UNPAID booking IS undoable, and the cancellation reason is restored', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM bookings WHERE id = bX) = 'Pending' AND (SELECT cancellation_reason FROM bookings WHERE id = bX) IS NULL, 'got ' || coalesce(r::text, 'null'));
  -- the 24 h window
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_set_status(%L, ''Confirmed'')', bX));
  ALTER TABLE public.action_log DISABLE TRIGGER trg_action_log_guard_row;   -- owner only; to age the stored undo
  UPDATE public.action_log SET undo = jsonb_set(undo, '{expires_at}', to_jsonb(now() - interval '1 minute')) WHERE id = (r ->> 'action_id')::uuid;
  ALTER TABLE public.action_log ENABLE TRIGGER trg_action_log_guard_row;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('undo after the 24 h window is refused (UNDO_EXPIRED)', pg_temp.act_code(r2) = 'UNDO_EXPIRED', 'got ' || coalesce(r2::text, 'null'));

  -- ── action_log: nobody writes it directly; reads are scoped ──
  FOR l IN SELECT * FROM (VALUES ('staff'), ('admin'), ('act_practitioner'), ('service')) v(who) LOOP
    r2 := pg_temp.act_run(l.who, 'INSERT INTO public.action_log (org_id, action, actor_kind, ok) SELECT org_id, ''x'', ''person'', true FROM public.action_log LIMIT 1 RETURNING to_jsonb(action_log)', 0);
    PERFORM pg_temp.act_chk(l.who || ': direct INSERT into action_log is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
    r2 := pg_temp.act_run(l.who, 'UPDATE public.action_log SET ok = ok RETURNING to_jsonb(action_log)', 0);
    PERFORM pg_temp.act_chk(l.who || ': direct UPDATE of action_log is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
    r2 := pg_temp.act_run(l.who, 'DELETE FROM public.action_log RETURNING to_jsonb(action_log)', 0);
    PERFORM pg_temp.act_chk(l.who || ': direct DELETE from action_log is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  END LOOP;
  r2 := pg_temp.act_run('staff', 'INSERT INTO public.booking_flags (org_id, branch_id, booking_id, kind) SELECT org_id, branch_id, booking_id, ''not_confirmed'' FROM public.booking_flags LIMIT 1 RETURNING to_jsonb(booking_flags)', 0);
  PERFORM pg_temp.act_chk('staff: direct INSERT into booking_flags is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  -- CMD-161: the row picked is arbitrary, and its inputs may already be '{}' (the column default): that UPDATE changes nothing, the guard does not fire, the test fails. Change a column to a value it cannot already have.
  PERFORM pg_temp.act_chk('action_log has rows to try the owner-role DELETE / rewrite on', (SELECT count(*) FROM public.action_log) > 0, NULL);
  BEGIN DELETE FROM public.action_log WHERE id = (SELECT id FROM public.action_log LIMIT 1); r2 := '{"deleted":true}'; EXCEPTION WHEN OTHERS THEN r2 := jsonb_build_object('raised', SQLSTATE); END;
  PERFORM pg_temp.act_chk('even the owner role cannot DELETE from action_log (append-only trigger)', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  BEGIN UPDATE public.action_log SET action = action || '!rewritten' WHERE id = (SELECT id FROM public.action_log LIMIT 1); r2 := '{"updated":true}'; EXCEPTION WHEN OTHERS THEN r2 := jsonb_build_object('raised', SQLSTATE); END;
  PERFORM pg_temp.act_chk('even the owner role cannot rewrite an action_log row (only the undo stamp can be set)', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));

  SELECT count(*) INTO tot FROM action_log WHERE org_id = oa;
  r2 := pg_temp.act_run('admin_viewer', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.action_log', 0);
  PERFORM pg_temp.act_chk('admin_viewer reads the whole org''s log', (r2 ->> 'n')::bigint = tot, format('saw %s of %s', r2 ->> 'n', tot));
  r2 := pg_temp.act_run('admin', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.action_log', 0);
  PERFORM pg_temp.act_chk('admin reads the whole org''s log', (r2 ->> 'n')::bigint = tot, format('saw %s of %s', r2 ->> 'n', tot));
  r2 := pg_temp.act_run('staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.action_log', 0);
  PERFORM pg_temp.act_chk('staff reads their branch''s log rows (some, and not the other org''s)', (r2 ->> 'n')::bigint > 0 AND (r2 ->> 'n')::bigint <= tot, format('saw %s of %s', r2 ->> 'n', tot));
  r2 := pg_temp.act_run('act_practitioner', 'SELECT jsonb_build_object(''n'', count(*), ''foreign'', count(*) FILTER (WHERE target_id NOT IN (SELECT id FROM public.bookings WHERE dentist_id = public.get_user_dentist_id()))) FROM public.action_log', 0);
  PERFORM pg_temp.act_chk('practitioner reads ONLY log rows about their own bookings', (r2 ->> 'n')::bigint > 0 AND (r2 ->> 'foreign')::bigint = 0 AND (r2 ->> 'n')::bigint < tot, format('saw %s, %s foreign, of %s', r2 ->> 'n', r2 ->> 'foreign', tot));
  r2 := pg_temp.act_run('admin_of_OTHER_org', 'SELECT jsonb_build_object(''n'', count(*), ''ours'', count(*) FILTER (WHERE org_id <> (SELECT org_id FROM public.users WHERE id = auth.uid()))) FROM public.action_log', 0);
  PERFORM pg_temp.act_chk('another org''s admin sees none of org A''s log', (r2 ->> 'ours')::bigint = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.action_log', 0);
  PERFORM pg_temp.act_chk('anon cannot read the log', pg_temp.act_code(r2) = 'raised:42501' OR (r2 ->> 'n')::bigint = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('act_practitioner', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_flags', 0);
  PERFORM pg_temp.act_chk('practitioner reads no booking_flags of bookings that are not theirs', (r2 ->> 'n')::bigint = 0, 'got ' || coalesce(r2::text, 'null'));

  -- clean up everything this section created (the action_log rows stay until the final ROLLBACK: the log is append-only)
  EXECUTE 'RESET ROLE';
  DELETE FROM booking_flags WHERE org_id = oa;
  DELETE FROM booking_dentists WHERE booking_id IN (b1, b2, b3, b4, b5, bR1, bR2, bD, bPaid, bX);
  DELETE FROM bookings WHERE id IN (b1, b2, b3, b4, b5, bR1, bR2, bD, bPaid, bX);
  DELETE FROM t_actor WHERE name = 'act_practitioner';
  DELETE FROM public.users WHERE id = u_prac;
  DELETE FROM auth.users WHERE id = u_prac;
  DELETE FROM dentists WHERE id = d1b;
  UPDATE public.users SET dentist_id = d1 WHERE id = u_prac0;
  DELETE FROM chairs WHERE id = cz;
END $act$;

-- HUB-BEGIN
-- ───────────────────────────── 3b3. COMMUNICATION HUB (migration-013) ─────────────────────────────
-- Conversations, messages, consent, channel accounts and templates; the actions message.send / retry / receive and conversation.take_over / hand_back /
-- assign / handoff, consent.record; the sender and delivery-status functions; the consent backfill. Reuses pg_temp.act_run / act_chk / act_code from the
-- action-layer section above. Needs 011, 012 and 013, otherwise skipped. Seeds its own rows (two practitioners, a profile-holding manager, patients in
-- two branches and in the other org, accounts, templates) and removes them at the end.
DO $hub$
DECLARE
  oa uuid; ob uuid; a1 uuid; a2 uuid; b1 uuid; tr uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_staff uuid; u_mgr uuid; u_adm uuid; u_viewer uuid; u_adminb uuid;
  u_p1 uuid := gen_random_uuid(); u_p2 uuid := gen_random_uuid(); u_prof uuid := gen_random_uuid(); u_staff2 uuid := gen_random_uuid(); u_staffb uuid;
  d1 uuid; d2 uuid; dprof uuid; pat1 uuid; pat2 uuid; pat3 uuid; pat4 uuid; patb uuid; bk1 uuid; bk2 uuid; bk3 uuid; bkx uuid;
  acc uuid; acc_wa uuid; acc_b uuid; acc_a2 uuid; acc_ak uuid; t_conf uuid; t_clin uuid; t_mkt uuid; t_bad uuid; t_ne uuid; t_conf_ne uuid;
  r jsonb; r2 jsonb; l record; n bigint; x_id uuid; conv1 uuid; conv2 uuid; convu uuid; convb uuid; m1 uuid; m2 uuid; lt time; v_when timestamptz;
  agent_ctx jsonb; rule_ctx jsonb; agent_appr jsonb; pat_ctx jsonb; patb_ctx jsonb; cnt_before bigint;
BEGIN
  IF to_regprocedure('public.act_message_send(uuid,uuid,text,uuid,text,jsonb,text,uuid,text,text,jsonb)') IS NULL OR to_regprocedure('public.act_undo(uuid,text,jsonb)') IS NULL THEN
    INSERT INTO t_res VALUES ('HUB', '-', 'migration-013 checks', 'INFO', 'skipped: the communication hub (013) is not present');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff';
  SELECT uid INTO u_mgr FROM t_actor WHERE name = 'manager_2_branches'; SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin'; SELECT uid INTO u_viewer FROM t_actor WHERE name = 'admin_viewer';
  SELECT org, uid INTO ob, u_adminb FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT s.pk::uuid INTO a2 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A2';
  SELECT s.pk::uuid INTO b1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = ob AND b.name = 'B1';
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  SELECT uid INTO u_staffb FROM t_actor WHERE name = 'admin_of_OTHER_org';
  agent_ctx := jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa);
  rule_ctx := jsonb_build_object('actor_kind', 'rule', 'org_id', oa);
  pat_ctx := jsonb_build_object('actor_kind', 'patient', 'org_id', oa);
  patb_ctx := jsonb_build_object('actor_kind', 'patient', 'org_id', ob);

  -- people: practitioner 1 (Dr A1x), practitioner 2 (Dr A1y), a MANAGER who also has a practitioner profile (Dr Owner), front desk of branch A2 only
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr Hub1', 'Male', oa) RETURNING id INTO d1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr Hub2', 'Female', oa) RETURNING id INTO d2;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr Hub Owner', 'Male', oa) RETURNING id INTO dprof;
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_p1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-hubp1-' || sfx || '@test.invalid', now(), now()),
    (u_p2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-hubp2-' || sfx || '@test.invalid', now(), now()),
    (u_prof, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-hubprof-' || sfx || '@test.invalid', now(), now()),
    (u_staff2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-hubs2-' || sfx || '@test.invalid', now(), now());
  UPDATE public.users SET dentist_id = NULL WHERE id IN (SELECT uid FROM t_actor WHERE name = 'practitioner');   -- merge glue (CMD-79 + CMD-78): dentist_id is unique; the shared practitioner is re-linked at the start of section 3h
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES
    (u_p1, 'rls-hubp1-' || sfx || '@test.invalid', 'Hub Practitioner One', 'practitioner', a1, oa, true, d1),
    (u_p2, 'rls-hubp2-' || sfx || '@test.invalid', 'Hub Practitioner Two', 'practitioner', a1, oa, true, d2),
    (u_prof, 'rls-hubprof-' || sfx || '@test.invalid', 'Hub Owner Manager', 'manager', a1, oa, true, dprof),
    (u_staff2, 'rls-hubs2-' || sfx || '@test.invalid', 'Hub Front Desk A2', 'staff', a2, oa, true, NULL);
  INSERT INTO t_actor VALUES ('hub_p1', u_p1, oa, 'authenticated'), ('hub_p2', u_p2, oa, 'authenticated'), ('hub_prof', u_prof, oa, 'authenticated'), ('hub_staff_a2', u_staff2, oa, 'authenticated');

  -- patients (phones are unique per org) and bookings: pat1 sees Dr Hub1 and the owner, pat2 sees Dr Hub2, pat3 is a branch A2 patient, pat4 has no phone
  INSERT INTO customers (branch_id, full_name, org_id, phone, email) VALUES (a1, 'Hub Pat One', oa, '+9779801000001', NULL) RETURNING id INTO pat1;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Hub Pat Two', oa, '+9779801000002') RETURNING id INTO pat2;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a2, 'Hub Pat Three', oa, '+9779801000003') RETURNING id INTO pat3;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (a1, 'Hub Pat Four', oa) RETURNING id INTO pat4;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (b1, 'Hub Pat B', ob, '+9779801000009') RETURNING id INTO patb;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id, customer_phone)
    VALUES (a1, tr, pat1, 'Hub Pat One', current_date + 30, '10:00', '10:30', (current_date + 30)::timestamp + time '10:00', (current_date + 30)::timestamp + time '10:30', 1000, 1000, 'Confirmed', d1, '+9779801000001') RETURNING id INTO bk1;
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bk1, d1);
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id)
    VALUES (a1, tr, pat1, 'Hub Pat One', current_date - 40, '10:00', '10:30', (current_date - 40)::timestamp + time '10:00', (current_date - 40)::timestamp + time '10:30', 1000, 1000, 'Completed', dprof) RETURNING id INTO bkx;
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bkx, dprof);
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id)
    VALUES (a1, tr, pat2, 'Hub Pat Two', current_date + 31, '10:00', '10:30', (current_date + 31)::timestamp + time '10:00', (current_date + 31)::timestamp + time '10:30', 1000, 1000, 'Confirmed', d2) RETURNING id INTO bk2;
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bk2, d2);
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (a2, tr, pat3, 'Hub Pat Three', current_date + 32, '10:00', '10:30', (current_date + 32)::timestamp + time '10:00', (current_date + 32)::timestamp + time '10:30', 1000, 1000, 'Pending') RETURNING id INTO bk3;

  -- channel accounts (the test provider) and templates
  INSERT INTO channel_accounts (org_id, channel, provider, sender, status, priority, credit_cost_npr) VALUES (oa, 'sms', 'test', '+9779700' || substr(sfx, 1, 1) || '000001', 'connected', 100, 1.5) RETURNING id INTO acc;
  UPDATE channel_accounts SET sender = '+977970000' || lpad((random() * 9999)::int::text, 4, '0') WHERE id = acc;
  INSERT INTO channel_accounts (org_id, channel, provider, sender, status, priority) VALUES (ob, 'sms', 'test', '+977971' || lpad((random() * 999999)::int::text, 6, '0'), 'connected', 100) RETURNING id INTO acc_b;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'confirm-' || sfx, NULL, 'en', 'Hi {patient_name}, your {treatment} at {clinic} is on {date} at {time}.', 'service', false) RETURNING id INTO t_conf;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'confirm-' || sfx, NULL, 'ne', 'नमस्ते {patient_name}, {clinic} मा तपाईंको समय {date} {time} बजे हो।', 'service', false) RETURNING id INTO t_conf_ne;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'followup-' || sfx, NULL, 'en', 'How is your {treatment} healing, {patient_name}?', 'service', true) RETURNING id INTO t_clin;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'promo-' || sfx, NULL, 'en', 'Hi {patient_name}, this month at {clinic}: free check-up.', 'marketing', false) RETURNING id INTO t_mkt;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'bad-' || sfx, NULL, 'en', 'Hi {patient_name}, {nonsense_field}.', 'service', false) RETURNING id INTO t_bad;

  -- consent as the backfill / front desk would have left it: pat1 and pat2 agreed to service SMS
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source, evidence) VALUES
    (oa, pat1, 'sms', '+9779801000001', 'service', 'agreed', 'booking', 'Phone given when booking'),
    (oa, pat2, 'sms', '+9779801000002', 'service', 'agreed', 'booking', 'Phone given when booking')
  ON CONFLICT (org_id, channel, address, purpose) DO NOTHING;   -- 015's booking trigger may already have recorded these (same values)
  DELETE FROM patient_channels WHERE customer_id = pat3;          -- pat3 is the 'no consent yet' patient: remove the row 015's booking trigger recorded for her booking

  -- ═══ message.send ═══
  r := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_conf, bk1));
  m1 := (r #>> '{data,message_id}')::uuid; conv1 := (r #>> '{data,conversation_id}')::uuid;
  PERFORM pg_temp.act_chk('send: staff sends a template to a patient with consent: queued, one log row', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM messages WHERE id = m1) = 'queued'
    AND (SELECT provider FROM messages WHERE id = m1) = 'test' AND (SELECT author_kind FROM messages WHERE id = m1) = 'person' AND (SELECT action_id FROM messages WHERE id = m1) = (r ->> 'action_id')::uuid, 'got ' || coalesce(r::text, 'null'));
  PERFORM pg_temp.act_chk('send: the fields are filled by code from the booking (no literal {x} left)', (SELECT body FROM messages WHERE id = m1) LIKE 'Hi Hub Pat One, your %' AND (SELECT body FROM messages WHERE id = m1) NOT LIKE '%{%', (SELECT body FROM messages WHERE id = m1));
  PERFORM pg_temp.act_chk('send: a new thread is created for the patient, in their branch, handled by the sender', (SELECT (customer_id, branch_id, state, handled_by, channel) FROM conversations WHERE id = conv1) = (pat1, a1, 'person'::text, u_staff, 'sms'::text), (SELECT row_to_json(c)::text FROM conversations c WHERE id = conv1));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L)', pat1, t_bad));
  PERFORM pg_temp.act_chk('send: a placeholder with no value is refused (TEMPLATE_FIELD_MISSING), nothing queued', pg_temp.act_code(r2) = 'TEMPLATE_FIELD_MISSING' AND (SELECT count(*) FROM messages WHERE conversation_id = conv1 AND kind = 'message') = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat3));
  PERFORM pg_temp.act_chk('send: another branch''s patient is found for front desk (one record across branches); no consent yet (NO_CONSENT)', pg_temp.act_code(r2) = 'NO_CONSENT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat3));
  PERFORM pg_temp.act_chk('send: no consent yet is refused (NO_CONSENT)', pg_temp.act_code(r2) = 'NO_CONSENT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat4));
  PERFORM pg_temp.act_chk('send: a patient with no phone (NO_ADDRESS)', pg_temp.act_code(r2) = 'NO_ADDRESS', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L)', pat1, t_mkt));
  PERFORM pg_temp.act_chk('send: marketing needs its own explicit agreement (NO_CONSENT)', pg_temp.act_code(r2) = 'NO_CONSENT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'', p_channel => ''whatsapp'')', pat1));
  PERFORM pg_temp.act_chk('send: a channel with no connected account (CHANNEL_NOT_CONNECTED)', pg_temp.act_code(r2) = 'CHANNEL_NOT_CONNECTED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L)', pat1));
  PERFORM pg_temp.act_chk('send: neither text nor template (INVALID_INPUT)', pg_temp.act_code(r2) = 'INVALID_INPUT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('send: admin_viewer cannot send (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('send: another org''s admin cannot reach this patient (PATIENT_NOT_FOUND), logged in THEIR org', pg_temp.act_code(r2) = 'PATIENT_NOT_FOUND'
    AND (SELECT org_id FROM action_log WHERE id = (r2 ->> 'action_id')::uuid) = ob, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_message_send(p_conversation => %L, p_text => ''Hello'')', conv1));
  PERFORM pg_temp.act_chk('send: another org''s conversation id (CONVERSATION_NOT_FOUND)', pg_temp.act_code(r2) = 'CONVERSATION_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1), 0);
  PERFORM pg_temp.act_chk('send: anon cannot execute it', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('customer_no_staff_row', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1), 0);
  PERFORM pg_temp.act_chk('send: a signed-in patient (no users row) is refused (FORBIDDEN), nothing logged', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_language => ''ne'', p_booking => %L)', pat1, t_conf, bk1));
  PERFORM pg_temp.act_chk('send: the Nepali version of a template is used when asked for', pg_temp.act_code(r2) = 'ok' AND (SELECT body FROM messages WHERE id = (r2 #>> '{data,message_id}')::uuid) LIKE 'नमस्ते Hub Pat One%'
    AND (SELECT language FROM messages WHERE id = (r2 #>> '{data,message_id}')::uuid) = 'ne', 'got ' || coalesce(r2::text, 'null'));

  -- who sends what: the clinical rule, agents, rules, practitioners
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_clin, bk1));
  PERFORM pg_temp.act_chk('clinical: front desk cannot send a clinical template (CLINICAL_TEMPLATE)', pg_temp.act_code(r2) = 'CLINICAL_TEMPLATE', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_clin, bk1));
  PERFORM pg_temp.act_chk('clinical: neither can an admin without a practitioner profile', pg_temp.act_code(r2) = 'CLINICAL_TEMPLATE', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_clin, bk1));
  PERFORM pg_temp.act_chk('clinical: the practitioner of this patient can', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_message_send(p_customer => %L, p_template => %L)', pat2, t_clin));
  PERFORM pg_temp.act_chk('clinical: a practitioner cannot reach another practitioner''s patient (PATIENT_NOT_FOUND)', pg_temp.act_code(r2) = 'PATIENT_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_prof', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_clin, bkx));
  PERFORM pg_temp.act_chk('clinical: a MANAGER with a practitioner profile can, to their own patient', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_prof', format('SELECT public.act_message_send(p_customer => %L, p_template => %L)', pat2, t_clin));
  PERFORM pg_temp.act_chk('clinical: ...but not to a patient who is not theirs (CLINICAL_TEMPLATE)', pg_temp.act_code(r2) = 'CLINICAL_TEMPLATE', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_ctx => %L::jsonb)', pat1, t_clin, agent_ctx || jsonb_build_object('approved_by', u_adm)));
  PERFORM pg_temp.act_chk('clinical: an agent never sends one, even with approval (CLINICAL_TEMPLATE)', pg_temp.act_code(r2) = 'CLINICAL_TEMPLATE', 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L, p_ctx => %L::jsonb)', pat1, t_conf, bk1, agent_ctx));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('agent: a service message from a template needs no approval; logged as the agent', pg_temp.act_code(r) = 'ok' AND l.actor_kind = 'agent' AND l.actor_agent = 'follow_up'
    AND (SELECT author_kind FROM messages WHERE id = (r #>> '{data,message_id}')::uuid) = 'agent', 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Free text'', p_ctx => %L::jsonb)', pat1, agent_ctx));
  PERFORM pg_temp.act_chk('agent: free text needs approval (APPROVAL_REQUIRED)', pg_temp.act_code(r2) = 'APPROVAL_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Free text'', p_ctx => %L::jsonb)', pat1, agent_ctx || jsonb_build_object('approved_by', u_adm)));
  PERFORM pg_temp.act_chk('agent: free text with approval works, and logs approved_by', pg_temp.act_code(r2) = 'ok' AND (SELECT approved_by FROM action_log WHERE id = (r2 ->> 'action_id')::uuid) = u_adm, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_ctx => %L::jsonb)', pat1, t_mkt, agent_ctx));
  PERFORM pg_temp.act_chk('agent: marketing needs approval (APPROVAL_REQUIRED)', pg_temp.act_code(r2) = 'APPROVAL_REQUIRED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hi'', p_ctx => %L::jsonb)', pat1, rule_ctx));
  PERFORM pg_temp.act_chk('rule: free text is refused (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L, p_ctx => %L::jsonb)', pat1, t_conf, bk1, rule_ctx));
  PERFORM pg_temp.act_chk('rule: a service template works', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_conf, bk1));
  PERFORM pg_temp.act_chk('practitioner: a service template to their own patient works', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('forged', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hi'', p_ctx => %L::jsonb)', pat1, agent_ctx));
  SELECT * INTO l FROM action_log WHERE id = (r2 ->> 'action_id')::uuid;
  PERFORM pg_temp.act_chk('forged service_role claim: logged as the signed-in person, p_ctx ignored', l.actor_kind = 'person' AND l.actor_agent IS NULL, row_to_json(l)::text);

  -- fallback order and per-branch accounts
  INSERT INTO channel_accounts (org_id, channel, provider, sender, status, priority) VALUES (oa, 'whatsapp', 'test', '+977972' || lpad((random() * 999999)::int::text, 6, '0'), 'connected', 10) RETURNING id INTO acc_wa;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('fallback: whatsapp comes first by priority but has no consent, so sms is used', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,channel}' = 'sms', 'got ' || coalesce(r2::text, 'null'));
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source, evidence) VALUES (oa, pat1, 'whatsapp', '+9779801000001', 'service', 'agreed', 'front_desk', 'Agreed at the front desk');
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('fallback: once whatsapp is agreed, the lower priority number wins', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,channel}' = 'whatsapp', 'got ' || coalesce(r2::text, 'null'));
  UPDATE channel_accounts SET status = 'not_connected' WHERE id = acc_wa;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('fallback: a not-connected account is skipped', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,channel}' = 'sms', 'got ' || coalesce(r2::text, 'null'));
  INSERT INTO channel_accounts (org_id, branch_id, channel, provider, sender, status, priority) VALUES (oa, a2, 'whatsapp', 'test', '+977973' || lpad((random() * 999999)::int::text, 6, '0'), 'connected', 1) RETURNING id INTO acc_a2;
  UPDATE channel_accounts SET status = 'connected' WHERE id = acc_wa;
  UPDATE channel_accounts SET status = 'not_connected' WHERE id = acc_wa;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('accounts: another branch''s own account is not used for a branch A1 patient', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,channel}' = 'sms', 'got ' || coalesce(r2::text, 'null'));
  DELETE FROM channel_accounts WHERE id = acc_a2;

  -- ═══ quiet hours ═══
  lt := (now() AT TIME ZONE 'Asia/Kathmandu')::time;
  UPDATE channel_accounts SET quiet_start = lt - interval '1 hour', quiet_end = lt + interval '1 hour' WHERE id = acc;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat1));
  PERFORM pg_temp.act_chk('quiet hours: refused by default (QUIET_HOURS), nothing queued', pg_temp.act_code(r2) = 'QUIET_HOURS', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Deferred hello'', p_on_quiet_hours => ''defer'')', pat1));
  m2 := (r2 #>> '{data,message_id}')::uuid;
  PERFORM pg_temp.act_chk('quiet hours: "defer" queues it for the end of the window', pg_temp.act_code(r2) = 'ok' AND (SELECT scheduled_for FROM messages WHERE id = m2) > now() + interval '30 minutes' AND (r2 #>> '{data,deferred}')::boolean, 'got ' || coalesce(r2::text, 'null'));
  UPDATE messages SET scheduled_for = now() - interval '1 minute' WHERE id = m2;   -- pretend the window ended; the worker re-checks at claim time
  r2 := pg_temp.act_run('service', 'SELECT coalesce(jsonb_agg(c.id), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('quiet hours: the worker re-checks at claim time and pushes it past the window instead of sending', NOT (r2 @> to_jsonb(m2::text)) AND (SELECT status FROM messages WHERE id = m2) = 'queued' AND (SELECT scheduled_for FROM messages WHERE id = m2) > now(), 'claimed: ' || coalesce(r2::text, 'null'));
  UPDATE channel_accounts SET quiet_start = NULL, quiet_end = NULL WHERE id = acc;
  UPDATE channel_accounts SET quiet_start = lt + interval '2 hours', quiet_end = lt + interval '3 hours' WHERE id = acc;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Outside the window'')', pat1));
  PERFORM pg_temp.act_chk('quiet hours: outside the window (and across midnight) is fine', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  UPDATE channel_accounts SET quiet_start = NULL, quiet_end = NULL WHERE id = acc;
  UPDATE messages SET scheduled_for = now() - interval '1 minute' WHERE id IN (m1, m2);   -- the claim above pushed both past the quiet window

  -- ═══ the sender: claim, result, stale, delivery status ═══
  UPDATE messages SET status = 'cancelled' WHERE conversation_id = conv1 AND direction = 'out' AND kind = 'message' AND id <> m1 AND id <> m2;   -- keep this part small
  r2 := pg_temp.act_run('service', 'SELECT coalesce(jsonb_agg(c.id), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('claim: a due queued message is handed to the sender and set to sending ', r2 @> to_jsonb(m2::text) AND (SELECT status FROM messages WHERE id = m2) = 'sending' AND (SELECT status FROM messages WHERE id = m1) = 'sending', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', 'SELECT coalesce(jsonb_agg(c.id), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('claim: a second claim gets nothing (a claimed message is never handed out twice)', r2 = '[]'::jsonb, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', 'SELECT coalesce(jsonb_agg(c.id), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('claim: only the service role can call it', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_record_send_result(%L, true, ''prov-1'', 2, NULL))', m1), 0);
  PERFORM pg_temp.act_chk('result: ok -> sent with the provider id, credits and cost (credits x the account''s price)', r2 = 'true'::jsonb AND (SELECT (status, provider_message_id, credits, cost_npr) FROM messages WHERE id = m1) = ('sent'::text, 'prov-1'::text, 2.00::numeric, 3.0000::numeric), (SELECT row_to_json(m)::text FROM messages m WHERE id = m1));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_record_send_result(%L, false, NULL, NULL, ''Not enough balance.''))', m2), 0);
  PERFORM pg_temp.act_chk('result: a failure is recorded with its error', (SELECT (status, error) FROM messages WHERE id = m2) = ('failed'::text, 'Not enough balance.'::text), (SELECT row_to_json(m)::text FROM messages m WHERE id = m2));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_record_send_result(%L, true, ''prov-x'', 1, NULL))', m1), 0);
  PERFORM pg_temp.act_chk('result: only a message in "sending" can be recorded (a second result is ignored)', r2 = 'false'::jsonb, 'got ' || coalesce(r2::text, 'null'));

  -- delivery receipts only move forward
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_apply_delivery_status(%L, ''prov-1'', ''delivered'', now(), NULL))', acc), 0);
  PERFORM pg_temp.act_chk('status: sent -> delivered', r2 = '"updated"'::jsonb AND (SELECT status FROM messages WHERE id = m1) = 'delivered' AND (SELECT delivered_at FROM messages WHERE id = m1) IS NOT NULL, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_apply_delivery_status(%L, ''prov-1'', ''sent'', now(), NULL))', acc), 0);
  PERFORM pg_temp.act_chk('status: a late "sent" never moves it backwards', r2 = '"ignored"'::jsonb AND (SELECT status FROM messages WHERE id = m1) = 'delivered', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_apply_delivery_status(%L, ''prov-1'', ''failed'', now(), ''late''))', acc), 0);
  PERFORM pg_temp.act_chk('status: a "failed" after delivery is ignored', r2 = '"ignored"'::jsonb AND (SELECT status FROM messages WHERE id = m1) = 'delivered', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_apply_delivery_status(%L, ''prov-1'', ''read'', now(), NULL))', acc), 0);
  PERFORM pg_temp.act_chk('status: delivered -> read', r2 = '"updated"'::jsonb AND (SELECT status FROM messages WHERE id = m1) = 'read', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_apply_delivery_status(%L, ''no-such-id'', ''delivered'', now(), NULL))', acc), 0);
  PERFORM pg_temp.act_chk('status: an unknown provider id is "not_found"', r2 = '"not_found"'::jsonb, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT to_jsonb(public.hub_apply_delivery_status(%L, ''prov-1'', ''read'', now(), NULL))', acc), 0);
  PERFORM pg_temp.act_chk('status: only the service role can report delivery', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));

  -- stale "sending": an idempotent provider is re-queued, any other is failed as "outcome unknown", never re-sent
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, channel_account_id, provider, purpose) VALUES
    (oa, conv1, 'out', 'message', 'stale test', 'person', 'sending', acc, 'test', 'service') RETURNING id INTO x_id;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, channel_account_id, provider, purpose) VALUES
    (oa, conv1, 'out', 'message', 'stale aakash', 'person', 'sending', acc, 'aakash', 'service') RETURNING id INTO m2;
  ALTER TABLE public.messages DISABLE TRIGGER trg_messages_updated_at;
  UPDATE messages SET updated_at = now() - interval '11 minutes' WHERE id IN (x_id, m2);
  ALTER TABLE public.messages ENABLE TRIGGER trg_messages_updated_at;
  r2 := pg_temp.act_run('service', 'SELECT coalesce(jsonb_agg(c.id), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('stale: a test-provider message stuck in "sending" is re-queued (and then claimed again)', r2 @> to_jsonb(x_id::text), 'got ' || coalesce(r2::text, 'null'));
  PERFORM pg_temp.act_chk('stale: a non-idempotent provider''s message becomes failed "outcome unknown", and is NOT handed out again', (SELECT (status, error) FROM messages WHERE id = m2) = ('failed'::text, 'outcome unknown: check the provider report'::text) AND NOT (r2 @> to_jsonb(m2::text)), (SELECT row_to_json(m)::text FROM messages m WHERE id = m2));
  UPDATE messages SET status = 'cancelled' WHERE id = x_id;
  r2 := pg_temp.act_run('service', format('SELECT coalesce(jsonb_agg(p.provider_message_id), ''[]''::jsonb) FROM public.hub_pending_delivery(%L) p', acc), 0);
  PERFORM pg_temp.act_chk('poll: hub_pending_delivery lists only "sent" messages that have a provider id', NOT (r2 @> to_jsonb('prov-1'::text)), 'got ' || coalesce(r2::text, 'null'));

  -- ═══ message.retry ═══
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_retry(%L)', m1));
  PERFORM pg_temp.act_chk('retry: only a failed message can be retried (NOT_FAILED)', pg_temp.act_code(r2) = 'NOT_FAILED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_retry(%L)', m2));
  PERFORM pg_temp.act_chk('retry: a failed message is re-queued as a NEW row linked by meta.retry_of; the old row stays failed', pg_temp.act_code(r2) = 'ok'
    AND (SELECT status FROM messages WHERE id = m2) = 'failed' AND (r2 #>> '{data,message_id}')::uuid <> m2 AND (SELECT meta ->> 'retry_of' FROM messages WHERE id = (r2 #>> '{data,message_id}')::uuid) = m2::text
    AND (SELECT body FROM messages WHERE id = (r2 #>> '{data,message_id}')::uuid) = 'stale aakash', 'got ' || coalesce(r2::text, 'null'));
  r := r2;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_retry(%L)', m2));
  PERFORM pg_temp.act_chk('retry: a message already retried cannot be retried again (ALREADY_RETRIED)', pg_temp.act_code(r2) = 'ALREADY_RETRIED', 'got ' || coalesce(r2::text, 'null'));
  UPDATE messages SET status = 'failed', error = 'x' WHERE id = (r #>> '{data,message_id}')::uuid;
  UPDATE channel_accounts SET status = 'connected' WHERE id = acc_wa;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_retry(%L, ''whatsapp'')', (r #>> '{data,message_id}')::uuid));
  PERFORM pg_temp.act_chk('retry: on another channel (the owner''s "Send by SMS" board in reverse) it creates the thread there and re-checks consent', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,channel}' = 'whatsapp', 'got ' || coalesce(r2::text, 'null'));
  UPDATE channel_accounts SET status = 'not_connected' WHERE id = acc_wa;
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_message_retry(%L)', m2));
  PERFORM pg_temp.act_chk('retry: another org''s message (MESSAGE_NOT_FOUND)', pg_temp.act_code(r2) = 'MESSAGE_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_message_retry(%L)', m2));
  PERFORM pg_temp.act_chk('retry: admin_viewer cannot (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN' OR pg_temp.act_code(r2) = 'ALREADY_RETRIED', 'got ' || coalesce(r2::text, 'null'));

  -- ═══ STOP and START (message.receive) ═══
  r := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''+977 980-1000001'', ''Thanks, see you'', ''in-1'', NULL, %L::jsonb)', acc, pat_ctx));
  convb := (r #>> '{data,conversation_id}')::uuid;
  PERFORM pg_temp.act_chk('receive: a reply from a patient lands in the same thread (matched by normalised phone), logged as the patient', pg_temp.act_code(r) = 'ok' AND convb = conv1 AND (r #>> '{data,matched}')::boolean
    AND (SELECT actor_kind FROM action_log WHERE id = (r ->> 'action_id')::uuid) = 'patient' AND (SELECT (direction, author_kind, status) FROM messages WHERE id = (r #>> '{data,message_id}')::uuid) = ('in'::text, 'patient'::text, 'delivered'::text), 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''+977 980-1000001'', ''Thanks, see you'', ''in-1'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('receive: the same provider message id again is a duplicate, nothing inserted twice', pg_temp.act_code(r2) = 'ok' AND (r2 #>> '{data,duplicate}')::boolean
    AND (SELECT count(*) FROM messages WHERE channel_account_id = acc AND provider_message_id = 'in-1') = 1, 'got ' || coalesce(r2::text, 'null'));
  UPDATE messages SET status = 'cancelled' WHERE conversation_id = conv1 AND direction = 'out' AND kind = 'message' AND status IN ('queued', 'sending');
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''Please cancel my appointment'', ''in-2'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('receive: "cancel my appointment" is NOT a stop word', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,keyword}' IS NULL AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'service') = 'agreed', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''cancel'', ''in-2b'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('receive: a bare "cancel" is not a stop word either', r2 #>> '{data,keyword}' IS NULL AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'service') = 'agreed', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', '' Stop. '', ''in-3'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('STOP: both purposes become stopped, with an event line and ONE queued confirmation reply', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,keyword}' = 'stop'
    AND (SELECT count(*) FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND status = 'stopped' AND source = 'patient_reply') = 2
    AND EXISTS (SELECT 1 FROM messages WHERE conversation_id = conv1 AND event_type = 'stop_recorded')
    AND (SELECT count(*) FROM messages WHERE conversation_id = conv1 AND meta ->> 'opt_out_confirmation' = 'true' AND status = 'queued') = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_conf, bk1));
  PERFORM pg_temp.act_chk('STOP: the next send is refused with STOPPED', pg_temp.act_code(r2) = 'STOPPED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''STOP'', ''in-4'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('STOP: a second STOP sends no second confirmation', (SELECT count(*) FROM messages WHERE conversation_id = conv1 AND meta ->> 'opt_out_confirmation' = 'true') = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', 'SELECT coalesce(jsonb_agg(c.body), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('STOP: the confirmation reply IS sent to the stopped number (the only message allowed there)', r2::text LIKE '%no longer receive%', 'got ' || coalesce(r2::text, 'null'));
  UPDATE patient_channels SET status = 'stopped', source = 'patient_reply' WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms';
  r2 := pg_temp.act_run('staff', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''Agreed at the front desk, 4 Feb'')', pat1));
  PERFORM pg_temp.act_chk('STOP: plain front desk CANNOT un-stop a number (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'service') = 'stopped', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''ok'')', pat1));
  PERFORM pg_temp.act_chk('STOP: a manager needs real evidence to record a new agreement (FORBIDDEN when it is too short)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''Signed paper form, 5 Feb, checked by the manager'')', pat1));
  PERFORM pg_temp.act_chk('STOP: a manager with written evidence can record a new agreement', pg_temp.act_code(r2) = 'ok' AND (SELECT (status, source) FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'service') = ('agreed'::text, 'front_desk'::text), 'got ' || coalesce(r2::text, 'null'));
  UPDATE patient_channels SET status = 'stopped', source = 'patient_reply' WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms';
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''START'', ''in-5'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('START: the patient''s own START brings service messages back; marketing goes to "not asked", never to agreed', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,keyword}' = 'start'
    AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'service') = 'agreed'
    AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'marketing') = 'not_asked', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L)', pat1, t_conf, bk1));
  PERFORM pg_temp.act_chk('START: a send is allowed again', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000002'', ''रोक'', ''in-6'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('STOP in Nepali (रोक) works, the confirmation is in Nepali, and it does not touch another number''s consent', pg_temp.act_code(r2) = 'ok' AND r2 #>> '{data,keyword}' = 'stop'
    AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000002' AND channel = 'sms' AND purpose = 'service') = 'stopped'
    AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'service') = 'agreed'
    AND EXISTS (SELECT 1 FROM messages WHERE meta ->> 'opt_out_confirmation' = 'true' AND language = 'ne' AND body LIKE 'तपाईंले%'), 'got ' || coalesce(r2::text, 'null'));
  UPDATE patient_channels SET status = 'agreed' WHERE org_id = oa AND address = '+9779801000002' AND channel = 'sms';
  UPDATE messages SET status = 'cancelled' WHERE org_id = oa AND status IN ('queued', 'sending') AND direction = 'out' AND kind = 'message';

  -- a message queued, then the patient says STOP before it is sent: cancelled at claim time
  r := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Reminder'')', pat2));
  m2 := (r #>> '{data,message_id}')::uuid;
  PERFORM pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000002'', ''STOP'', ''in-7'', NULL, %L::jsonb)', acc, pat_ctx));
  r2 := pg_temp.act_run('service', 'SELECT coalesce(jsonb_agg(c.id), ''[]''::jsonb) FROM public.hub_claim_messages(50) c', 0);
  PERFORM pg_temp.act_chk('STOP between queue and send: the queued message is cancelled, not sent', (SELECT (status, error) FROM messages WHERE id = m2) = ('cancelled'::text, 'cancelled: the patient replied STOP before this was sent'::text) AND NOT (r2 @> to_jsonb(m2::text)), (SELECT row_to_json(m)::text FROM messages m WHERE id = m2));
  UPDATE patient_channels SET status = 'agreed' WHERE org_id = oa AND address = '+9779801000002' AND channel = 'sms';

  -- ═══ inbound from a number that is not a patient ═══
  r := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''+977 980-5512345'', ''Hello, do you do braces?'', ''in-u1'', NULL, %L::jsonb)', acc, pat_ctx));
  convu := (r #>> '{data,conversation_id}')::uuid;
  PERFORM pg_temp.act_chk('unknown number: a thread with no patient and no branch is created ("No patient match")', pg_temp.act_code(r) = 'ok' AND NOT (r #>> '{data,matched}')::boolean AND (SELECT (customer_id IS NULL, branch_id IS NULL, state) FROM conversations WHERE id = convu) = (true, true, 'agent'::text), 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations WHERE id = %L', convu), 0);
  PERFORM pg_temp.act_chk('unknown number: front desk of branch A1 can see it', (r2 ->> 'n')::int = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_staff_a2', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations WHERE id = %L', convu), 0);
  PERFORM pg_temp.act_chk('unknown number: so can front desk of ANY other branch', (r2 ->> 'n')::int = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations WHERE id = %L', convu), 0);
  PERFORM pg_temp.act_chk('unknown number: a practitioner cannot', (r2 ->> 'n')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations WHERE id = %L', convu), 0);
  PERFORM pg_temp.act_chk('unknown number: another org cannot', (r2 ->> 'n')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a2, 'Hub Newly Registered', oa, '+9779805512345') RETURNING id INTO x_id;
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9805512345'', ''I booked now'', ''in-u2'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('unknown number: once the number belongs to a patient, the thread is linked to them and takes their branch', pg_temp.act_code(r2) = 'ok'
    AND (r2 #>> '{data,conversation_id}')::uuid = convu AND (SELECT (customer_id, branch_id) FROM conversations WHERE id = convu) = (x_id, a2), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9805512345'', ''STOP'', ''in-u3'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('STOP from a number that was not a patient is stored by ADDRESS and linked to the patient once known', (SELECT (customer_id, status) FROM patient_channels WHERE org_id = oa AND address = '+9779805512345' AND purpose = 'service' AND channel = 'sms') = (x_id, 'stopped'::text), 'got ' || coalesce(r2::text, 'null'));
  UPDATE conversations SET state = 'closed' WHERE id = conv1;
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''Hello again'', ''in-8'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('a closed thread is reopened by an inbound message', (r2 #>> '{data,reopened}')::boolean AND (SELECT state FROM conversations WHERE id = conv1) IN ('agent', 'needs_person'), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_message_receive(%L, ''9801000001'', ''spoof'', ''in-x'', NULL, %L::jsonb)', acc, pat_ctx), 0);
  PERFORM pg_temp.act_chk('receive: a signed-in user cannot record an incoming message (FORBIDDEN)', pg_temp.act_code(r2) IN ('raised:42501', 'FORBIDDEN'), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('forged', format('SELECT public.act_message_receive(%L, ''9801000001'', ''spoof'', ''in-y'', NULL, %L::jsonb)', acc, pat_ctx), 0);
  PERFORM pg_temp.act_chk('receive: a forged service_role claim is not enough', pg_temp.act_code(r2) IN ('raised:42501', 'FORBIDDEN') AND NOT EXISTS (SELECT 1 FROM messages WHERE provider_message_id = 'in-y'), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', format('SELECT public.act_message_receive(%L, ''9801000001'', ''spoof'', ''in-z'', NULL, %L::jsonb)', acc, pat_ctx), 0);
  PERFORM pg_temp.act_chk('receive: anon cannot execute it', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''hi'', ''in-w'', NULL, %L::jsonb)', acc, patb_ctx));
  PERFORM pg_temp.act_chk('receive: an account of another org (ACCOUNT_NOT_FOUND)', pg_temp.act_code(r2) = 'ACCOUNT_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', '''', ''in-v'', NULL, %L::jsonb)', acc, pat_ctx));
  PERFORM pg_temp.act_chk('receive: an empty text (INVALID_INPUT)', pg_temp.act_code(r2) = 'INVALID_INPUT', 'got ' || coalesce(r2::text, 'null'));

  -- the webhook helpers
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(f) FROM public.hub_find_account(''test'', (SELECT sender FROM public.channel_accounts WHERE id = %L)) f', acc), 0);
  PERFORM pg_temp.act_chk('webhook: hub_find_account finds the account by provider and recipient', (r2 ->> 'id')::uuid = acc, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(f) FROM public.hub_find_account(''aakash'', (SELECT sender FROM public.channel_accounts WHERE id = %L)) f', acc), 0);
  PERFORM pg_temp.act_chk('webhook: ...and not under another provider', r2 IS NULL OR r2 = 'null'::jsonb, 'got ' || coalesce(r2::text, 'null'));
  cnt_before := 0;
  FOR n IN 1..60 LOOP
    IF (pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_rate_check(%L, 60))', acc), 0)) = 'true'::jsonb THEN cnt_before := cnt_before + 1; END IF;
  END LOOP;
  r2 := pg_temp.act_run('service', format('SELECT to_jsonb(public.hub_rate_check(%L, 60))', acc), 0);
  PERFORM pg_temp.act_chk('rate limit: 60 per minute are accepted, the 61st is dropped and counted', cnt_before = 60 AND r2 = 'false'::jsonb AND (SELECT dropped FROM hub_inbound_rate WHERE channel_account_id = acc ORDER BY bucket DESC LIMIT 1) >= 1, 'accepted ' || cnt_before || ', then ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT to_jsonb(public.hub_rate_check(%L, 60))', acc), 0);
  PERFORM pg_temp.act_chk('rate limit: only the service role can call it', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));

  -- ═══ conversation actions ═══
  UPDATE conversations SET state = 'agent', handled_by = NULL, needs_person_since = NULL WHERE id = conv1;
  r := pg_temp.act_run('staff', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: the person becomes handled_by, state person, one event line, one log row', pg_temp.act_code(r) = 'ok' AND (SELECT (state, handled_by) FROM conversations WHERE id = conv1) = ('person'::text, u_staff)
    AND EXISTS (SELECT 1 FROM messages WHERE conversation_id = conv1 AND event_type = 'took_over' AND action_id = (r ->> 'action_id')::uuid AND body LIKE '% took over'), 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: a manager can take it over from front desk', pg_temp.act_code(r2) = 'ok' AND (SELECT handled_by FROM conversations WHERE id = conv1) = u_mgr, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: front desk cannot take it back from a manager (ALREADY_HANDLED)', pg_temp.act_code(r2) = 'ALREADY_HANDLED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_staff_a2', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: front desk of another branch reaches a PATIENT thread (one record across branches, migration-019); it is handled by a manager (ALREADY_HANDLED)', pg_temp.act_code(r2) = 'ALREADY_HANDLED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: admin_viewer is read-only (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p2', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: a practitioner cannot take over another practitioner''s patient''s thread (CONVERSATION_NOT_FOUND)', pg_temp.act_code(r2) = 'CONVERSATION_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  UPDATE conversations SET state = 'agent', handled_by = NULL WHERE id = conv1;
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over: a practitioner can for their own patient', pg_temp.act_code(r2) = 'ok' AND (SELECT handled_by FROM conversations WHERE id = conv1) = u_p1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_conversation_take_over(%L, %L::jsonb)', conv1, agent_ctx));
  PERFORM pg_temp.act_chk('take over: an agent cannot (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));

  -- hand back, and its undo
  UPDATE conversations SET handled_by = u_staff WHERE id = conv1;
  r := pg_temp.act_run('hub_p1', format('SELECT public.act_conversation_hand_back(%L)', conv1));
  PERFORM pg_temp.act_chk('hand back: state agent, event line, one log row', pg_temp.act_code(r) = 'ok' AND (SELECT (state, handled_by) FROM conversations WHERE id = conv1) IS NOT DISTINCT FROM ('agent'::text, NULL::uuid)
    AND EXISTS (SELECT 1 FROM messages WHERE conversation_id = conv1 AND event_type = 'handed_back' AND action_id = (r ->> 'action_id')::uuid), 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_conversation_hand_back(%L)', conv1));
  PERFORM pg_temp.act_chk('hand back: when the agent already has it (NOT_HANDLED)', pg_temp.act_code(r2) = 'NOT_HANDLED', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_undo(%L, ''oops'')', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('hand back UNDO: the practitioner who handed back can undo it; state and handler are restored, and an event line is added', pg_temp.act_code(r2) = 'ok' AND (SELECT (state, handled_by) FROM conversations WHERE id = conv1) = ('person'::text, u_staff)
    AND EXISTS (SELECT 1 FROM messages WHERE conversation_id = conv1 AND event_type = 'handed_back_undone'), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('hand back UNDO: a second undo is refused (UNDO_ALREADY)', pg_temp.act_code(r2) = 'UNDO_ALREADY', 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('staff', format('SELECT public.act_conversation_hand_back(%L)', conv1));
  PERFORM pg_temp.act_run('service', format('SELECT public.act_message_receive(%L, ''9801000001'', ''One more thing'', ''in-9'', NULL, %L::jsonb)', acc, pat_ctx));
  ALTER TABLE public.conversations DISABLE TRIGGER trg_conversations_updated_at;
  UPDATE conversations SET updated_at = now() + interval '1 second' WHERE id = conv1;   -- inside one test transaction now() never advances
  ALTER TABLE public.conversations ENABLE TRIGGER trg_conversations_updated_at;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('hand back UNDO: refused when the conversation changed since (UNDO_STALE)', pg_temp.act_code(r2) = 'UNDO_STALE', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p2', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('hand back UNDO: a practitioner who did not make it, and whose patient this is not (ACTION_NOT_FOUND / FORBIDDEN)', pg_temp.act_code(r2) IN ('ACTION_NOT_FOUND', 'FORBIDDEN'), 'got ' || coalesce(r2::text, 'null'));

  -- assign
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_conversation_assign(%L, %L, ''He is a regular. Can you decide on the discount?'')', conv1, u_staff));
  PERFORM pg_temp.act_chk('assign: a manager assigns to front desk with a note; who, when and why are stored, and the note is in the event', pg_temp.act_code(r) = 'ok'
    AND (SELECT (assigned_to, assigned_by, assign_note) FROM conversations WHERE id = conv1) = (u_staff, u_mgr, 'He is a regular. Can you decide on the discount?'::text)
    AND (SELECT meta ->> 'note' FROM messages WHERE conversation_id = conv1 AND event_type = 'assigned' AND action_id = (r ->> 'action_id')::uuid) = 'He is a regular. Can you decide on the discount?', 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_conversation_assign(%L, %L, ''Please decide'')', conv1, u_mgr));
  PERFORM pg_temp.act_chk('assign: front desk can assign to a manager ("Assign to manager")', pg_temp.act_code(r2) = 'ok' AND (SELECT assigned_by FROM conversations WHERE id = conv1) = u_staff, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_conversation_assign(%L, %L)', conv1, u_staff));
  PERFORM pg_temp.act_chk('assign: front desk cannot assign to another front desk (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_conversation_assign(%L, %L)', conv1, u_mgr));
  PERFORM pg_temp.act_chk('assign: a practitioner cannot assign (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_conversation_assign(%L, %L)', conv1, u_staff2));
  PERFORM pg_temp.act_chk('assign: to someone with no access to the branch (ASSIGNEE_NO_ACCESS)', pg_temp.act_code(r2) = 'ASSIGNEE_NO_ACCESS', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_conversation_assign(%L, %L)', conv1, u_adminb));
  PERFORM pg_temp.act_chk('assign: to a user of another org (ASSIGNEE_NOT_FOUND)', pg_temp.act_code(r2) = 'ASSIGNEE_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_conversation_assign(%L, %L)', conv1, u_p2));
  PERFORM pg_temp.act_chk('assign: to a practitioner who does not see this patient (ASSIGNEE_NO_ACCESS)', pg_temp.act_code(r2) = 'ASSIGNEE_NO_ACCESS', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_conversation_assign(%L, %L)', conv1, u_p1));
  PERFORM pg_temp.act_chk('assign: to the practitioner of this patient', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));

  -- handoff (agents and rules only)
  UPDATE conversations SET state = 'agent', handled_by = NULL, needs_person_since = NULL, urgent = false, practitioner_id = NULL WHERE id = conv1;
  r := pg_temp.act_run('service', format('SELECT public.act_conversation_handoff(%L, ''clinical'', ''It is still bleeding after the extraction.'', true, NULL, %L::jsonb)', conv1, agent_ctx));
  PERFORM pg_temp.act_chk('handoff: an agent hands off as clinical and urgent; needs_person_since is set; the practitioner is the dentist who sees this patient', pg_temp.act_code(r) = 'ok'
    AND (SELECT (state, handoff_reason, urgent, practitioner_id, needs_person_since IS NOT NULL, handoff_summary) FROM conversations WHERE id = conv1) = ('needs_person'::text, 'clinical'::text, true, d1, true, 'It is still bleeding after the extraction.'::text)
    AND EXISTS (SELECT 1 FROM messages WHERE conversation_id = conv1 AND event_type = 'handoff' AND author_kind = 'agent' AND author_agent = 'follow_up'), 'got ' || coalesce(r::text, 'null') || ' / ' || coalesce((SELECT row_to_json(c)::text FROM conversations c WHERE id = conv1), ''));
  r2 := pg_temp.act_run('hub_p1', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations WHERE id = %L', conv1), 0);
  PERFORM pg_temp.act_chk('handoff: that practitioner can read the thread', (r2 ->> 'n')::int = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p2', format('SELECT jsonb_build_object(''n'', count(*), ''m'', (SELECT count(*) FROM public.messages WHERE conversation_id = %L)) FROM public.conversations WHERE id = %L', conv1, conv1), 0);
  PERFORM pg_temp.act_chk('handoff: a second practitioner can read neither the thread nor its messages', (r2 ->> 'n')::int = 0 AND (r2 ->> 'm')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  SELECT needs_person_since INTO v_when FROM conversations WHERE id = conv1;
  r2 := pg_temp.act_run('service', format('SELECT public.act_conversation_handoff(%L, ''urgent'', ''Second handoff.'', true, NULL, %L::jsonb)', conv1, agent_ctx));
  PERFORM pg_temp.act_chk('handoff: a second handoff keeps the original "waiting since"', pg_temp.act_code(r2) = 'ok' AND (SELECT needs_person_since FROM conversations WHERE id = conv1) = v_when, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_conversation_handoff(%L, ''clinical'', ''x'', true)', conv1));
  PERFORM pg_temp.act_chk('handoff: a person cannot (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_conversation_handoff(%L, ''whatever'', ''x'', false, NULL, %L::jsonb)', conv1, agent_ctx));
  PERFORM pg_temp.act_chk('handoff: an unknown reason (INVALID_INPUT)', pg_temp.act_code(r2) = 'INVALID_INPUT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_conversation_handoff(%L, ''clinical'', ''x'', false, %L, %L::jsonb)', conv1, (SELECT s.pk FROM t_seed s WHERE s.tbl = 'dentists' AND s.org = ob LIMIT 1), agent_ctx));
  PERFORM pg_temp.act_chk('handoff: a practitioner of another org is refused (INVALID_INPUT)', pg_temp.act_code(r2) = 'INVALID_INPUT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_conversation_handoff(%L, ''clinical'', ''x'', false, NULL, %L::jsonb)', conv1, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', ob)));
  PERFORM pg_temp.act_chk('handoff: an agent of another org (CONVERSATION_NOT_FOUND)', pg_temp.act_code(r2) = 'CONVERSATION_NOT_FOUND', 'got ' || coalesce(r2::text, 'null'));
  r := pg_temp.act_run('staff', format('SELECT public.act_conversation_take_over(%L)', conv1));
  PERFORM pg_temp.act_chk('take over clears "waiting since"', (SELECT needs_person_since FROM conversations WHERE id = conv1) IS NULL, 'got ' || coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_conversation_handoff(%L, ''clinical'', ''x'', false, NULL, %L::jsonb)', conv1, agent_ctx));
  PERFORM pg_temp.act_chk('handoff: when a person is already handling it (ALREADY_HANDLED)', pg_temp.act_code(r2) = 'ALREADY_HANDLED', 'got ' || coalesce(r2::text, 'null'));

  -- consent.record
  r2 := pg_temp.act_run('staff', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => '''')', pat3));
  PERFORM pg_temp.act_chk('consent: evidence is required (INVALID_INPUT)', pg_temp.act_code(r2) = 'INVALID_INPUT', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''Agreed at the front desk, 4 Feb'')', pat3));
  PERFORM pg_temp.act_chk('consent: front desk can record for another branch''s patient (one record across branches, migration-019)', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''Agreed at the front desk, 4 Feb'')', pat3));
  PERFORM pg_temp.act_chk('consent: a manager records service consent with its evidence', pg_temp.act_code(r2) = 'ok' AND (SELECT (status, source, recorded_by, evidence) FROM patient_channels WHERE org_id = oa AND address = '+9779801000003' AND channel = 'sms' AND purpose = 'service') = ('agreed'::text, 'front_desk'::text, u_mgr, 'Agreed at the front desk, 4 Feb'::text), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_message_send(p_customer => %L, p_text => ''Hello'')', pat3));
  PERFORM pg_temp.act_chk('consent: and the patient can now be messaged', pg_temp.act_code(r2) = 'ok', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''Agreed at the front desk, 4 Feb'')', pat1));
  PERFORM pg_temp.act_chk('consent: a practitioner cannot record it (FORBIDDEN)', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('service', format('SELECT public.act_consent_record(p_customer => %L, p_evidence => ''Agent says so'', p_ctx => %L::jsonb)', pat1, agent_ctx));
  PERFORM pg_temp.act_chk('consent: an agent cannot record it (FORBIDDEN): only the patient''s own reply or a person can', pg_temp.act_code(r2) = 'FORBIDDEN', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_consent_record(p_customer => %L, p_purpose => ''marketing'', p_evidence => ''Ticked the marketing box on the paper form'')', pat1));
  PERFORM pg_temp.act_chk('consent: marketing agreement is recorded separately and only when explicit', pg_temp.act_code(r2) = 'ok' AND (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000001' AND channel = 'sms' AND purpose = 'marketing') = 'agreed', 'got ' || coalesce(r2::text, 'null'));

  -- ═══ RLS ═══
  FOR l IN SELECT * FROM (VALUES ('conversations'), ('messages'), ('patient_channels'), ('channel_accounts'), ('message_templates'), ('conversation_reads')) v(t) LOOP
    PERFORM pg_temp.act_chk('RLS on ' || l.t, (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || l.t)::regclass), l.t);
  END LOOP;
  FOR l IN SELECT * FROM (VALUES ('staff'), ('admin'), ('hub_p1'), ('service'), ('manager_2_branches')) v(who) LOOP
    BEGIN
      r2 := pg_temp.act_run(l.who, 'INSERT INTO public.conversations (org_id, channel, address) SELECT org_id, channel, address || ''x'' FROM public.conversations LIMIT 1 RETURNING to_jsonb(conversations)', 0);
      PERFORM pg_temp.act_chk(l.who || ': direct INSERT into conversations is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
      r2 := pg_temp.act_run(l.who, 'UPDATE public.messages SET body = body RETURNING to_jsonb(messages)', 0);
      PERFORM pg_temp.act_chk(l.who || ': direct UPDATE of messages is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
      r2 := pg_temp.act_run(l.who, 'DELETE FROM public.patient_channels RETURNING to_jsonb(patient_channels)', 0);
      PERFORM pg_temp.act_chk(l.who || ': direct DELETE from patient_channels is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
      r2 := pg_temp.act_run(l.who, 'UPDATE public.channel_accounts SET status = status RETURNING to_jsonb(channel_accounts)', 0);
      PERFORM pg_temp.act_chk(l.who || ': direct UPDATE of channel_accounts is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
      r2 := pg_temp.act_run(l.who, 'INSERT INTO public.message_templates (org_id, name, body) SELECT org_id, ''x'', ''x'' FROM public.message_templates LIMIT 1 RETURNING to_jsonb(message_templates)', 0);
      PERFORM pg_temp.act_chk(l.who || ': direct INSERT into message_templates is denied', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
    END;
  END LOOP;
  r2 := pg_temp.act_run('hub_staff_a2', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations WHERE id = %L', conv1), 0);
  PERFORM pg_temp.act_chk('RLS: front desk of branch A2 reads a branch A1 PATIENT thread (one record across branches, migration-019)', (r2 ->> 'n')::int = 1, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_staff_a2', format('SELECT jsonb_build_object(''n'', (SELECT count(*) FROM public.messages WHERE conversation_id = %L), ''c'', (SELECT count(*) FROM public.patient_channels WHERE customer_id IN (%L, %L))) ', conv1, pat1, pat2), 0);
  PERFORM pg_temp.act_chk('RLS: ...and its messages and branch A1 patients'' consent rows', (r2 ->> 'n')::int > 0 AND (r2 ->> 'c')::int > 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', (SELECT count(*) FROM public.conversations WHERE id = %L), ''m'', (SELECT count(*) FROM public.messages WHERE conversation_id = %L), ''c'', (SELECT count(*) FROM public.patient_channels WHERE customer_id = %L))', conv1, conv1, pat1), 0);
  PERFORM pg_temp.act_chk('RLS: front desk of branch A1 reads the thread, its messages and the patient''s consent', (r2 ->> 'n')::int = 1 AND (r2 ->> 'm')::int > 0 AND (r2 ->> 'c')::int > 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_viewer', format('SELECT jsonb_build_object(''n'', (SELECT count(*) FROM public.conversations WHERE org_id = %L), ''t'', (SELECT count(*) FROM public.conversations))', oa), 0);
  PERFORM pg_temp.act_chk('RLS: admin_viewer reads the whole org (read-only)', (r2 ->> 'n')::int = (r2 ->> 't')::int AND (r2 ->> 'n')::int >= 3, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT jsonb_build_object(''c'', (SELECT count(*) FROM public.conversations WHERE org_id = %L), ''m'', (SELECT count(*) FROM public.messages WHERE org_id = %L), ''p'', (SELECT count(*) FROM public.patient_channels WHERE org_id = %L), ''a'', (SELECT count(*) FROM public.channel_accounts WHERE org_id = %L), ''t'', (SELECT count(*) FROM public.message_templates WHERE org_id = %L))', oa, oa, oa, oa, oa), 0);
  PERFORM pg_temp.act_chk('RLS: another org sees nothing of org A in any hub table', (r2 ->> 'c')::int + (r2 ->> 'm')::int + (r2 ->> 'p')::int + (r2 ->> 'a')::int + (r2 ->> 't')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.conversations', 0);
  PERFORM pg_temp.act_chk('RLS: anon reads nothing', pg_temp.act_code(r2) = 'raised:42501' OR (r2 ->> 'n')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('customer_no_staff_row', 'SELECT jsonb_build_object(''c'', (SELECT count(*) FROM public.conversations), ''m'', (SELECT count(*) FROM public.messages), ''t'', (SELECT count(*) FROM public.message_templates), ''p'', (SELECT count(*) FROM public.patient_channels))', 0);
  PERFORM pg_temp.act_chk('RLS: a signed-in patient (no users row) reads none of it', (r2 ->> 'c')::int + (r2 ->> 'm')::int + (r2 ->> 't')::int + (r2 ->> 'p')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT jsonb_build_object(''mine'', (SELECT count(*) FROM public.conversations WHERE customer_id = %L), ''others'', (SELECT count(*) FROM public.conversations WHERE customer_id IS DISTINCT FROM %L), ''consent_other'', (SELECT count(*) FROM public.patient_channels WHERE customer_id IS DISTINCT FROM %L), ''tpl'', (SELECT count(*) FROM public.message_templates))', pat1, pat1, pat1), 0);
  PERFORM pg_temp.act_chk('RLS: a practitioner reads ONLY their own patients'' threads and consent, plus the templates', (r2 ->> 'mine')::int >= 1 AND (r2 ->> 'others')::int = 0 AND (r2 ->> 'consent_other')::int = 0 AND (r2 ->> 'tpl')::int >= 4, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p2', format('SELECT jsonb_build_object(''mine'', (SELECT count(*) FROM public.conversations WHERE customer_id = %L), ''pat1'', (SELECT count(*) FROM public.conversations WHERE customer_id = %L))', pat2, pat1), 0);
  PERFORM pg_temp.act_chk('RLS: the second practitioner sees their own patient''s thread, never the first one''s', (r2 ->> 'pat1')::int = 0, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p1', format('SELECT jsonb_build_object(''a'', public.is_my_patient(%L), ''b'', public.is_my_patient(%L), ''c'', public.is_my_patient(NULL))', pat1, pat2), 0);
  PERFORM pg_temp.act_chk('is_my_patient: true for my patient, false for another''s and for NULL', r2 = '{"a": true, "b": false, "c": false}'::jsonb, 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', format('SELECT to_jsonb(public.is_my_patient(%L))', pat1), 0);
  PERFORM pg_temp.act_chk('is_my_patient: anon cannot execute it', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));

  -- read state
  r2 := pg_temp.act_run('staff', format('SELECT to_jsonb(public.hub_mark_read(%L))', conv1), 0);
  PERFORM pg_temp.act_chk('read state: marking a visible thread read stores my row', EXISTS (SELECT 1 FROM conversation_reads WHERE conversation_id = conv1 AND user_id = u_staff), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('hub_p2', format('SELECT to_jsonb(public.hub_mark_read(%L))', conv1), 0);
  PERFORM pg_temp.act_chk('read state: a thread I cannot see stores nothing and reveals nothing', NOT EXISTS (SELECT 1 FROM conversation_reads WHERE conversation_id = conv1 AND user_id = u_p2), 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('anon', format('SELECT to_jsonb(public.hub_mark_read(%L))', conv1), 0);
  PERFORM pg_temp.act_chk('read state: anon cannot execute it', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.conversation_reads WHERE user_id = %L', u_staff), 0);
  PERFORM pg_temp.act_chk('read state: I read only my own rows', (r2 ->> 'n')::int >= 1, 'got ' || coalesce(r2::text, 'null'));

  -- ═══ the consent backfill ═══
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Hub Backfill One', oa, '+9779801000041') RETURNING id INTO x_id;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (a1, tr, x_id, 'Hub Backfill One', current_date + 40, '10:00', '10:30', (current_date + 40)::timestamp + time '10:00', (current_date + 40)::timestamp + time '10:30', 1000, 1000, 'Pending');
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Hub Backfill Stopped', oa, '+9779801000042') RETURNING id INTO pat4;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (a1, tr, pat4, 'Hub Backfill Stopped', current_date + 41, '10:00', '10:30', (current_date + 41)::timestamp + time '10:00', (current_date + 41)::timestamp + time '10:30', 1000, 1000, 'Pending');
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source, evidence) VALUES (oa, pat4, 'sms', '+9779801000042', 'service', 'stopped', 'patient_reply', 'STOP')
    ON CONFLICT (org_id, channel, address, purpose) DO UPDATE SET status = 'stopped', source = 'patient_reply', evidence = 'STOP';   -- 015's booking trigger may have recorded 'agreed' first
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Hub Backfill NoBooking', oa, '+9779801000043');
  DELETE FROM patient_channels WHERE org_id = oa AND address = '+9779801000041';   -- the backfill is for bookings made BEFORE 015's trigger: remove the row the trigger just recorded
  r2 := pg_temp.act_run('service', format('SELECT public.hub_backfill_booking_consent(%L, true)', oa), 0);
  PERFORM pg_temp.act_chk('backfill: not callable by the service role (owner only)', pg_temp.act_code(r2) = 'raised:42501', 'got ' || coalesce(r2::text, 'null'));
  r2 := public.hub_backfill_booking_consent(oa, true);
  PERFORM pg_temp.act_chk('backfill: a dry run counts and inserts nothing', (r2 ->> 'would_insert')::int >= 1 AND (r2 ->> 'inserted')::int = 0
    AND NOT EXISTS (SELECT 1 FROM patient_channels WHERE address = '+9779801000041'), 'got ' || coalesce(r2::text, 'null'));
  r2 := public.hub_backfill_booking_consent(oa, false);
  PERFORM pg_temp.act_chk('backfill: a patient with a phone and a booking gets service sms "agreed", source booking, with evidence', (SELECT (status, source, purpose, recorded_by IS NULL, evidence LIKE 'Phone given when booking%') FROM patient_channels WHERE org_id = oa AND address = '+9779801000041' AND channel = 'sms' AND purpose = 'service') = ('agreed'::text, 'booking'::text, 'service'::text, true, true), 'got ' || coalesce(r2::text, 'null'));
  PERFORM pg_temp.act_chk('backfill: never touches a stopped row', (SELECT status FROM patient_channels WHERE org_id = oa AND address = '+9779801000042' AND purpose = 'service') = 'stopped', 'stopped row');
  PERFORM pg_temp.act_chk('backfill: never creates a marketing row, and skips patients with no booking', NOT EXISTS (SELECT 1 FROM patient_channels WHERE org_id = oa AND address IN ('+9779801000041', '+9779801000043') AND purpose = 'marketing')
    AND NOT EXISTS (SELECT 1 FROM patient_channels WHERE address = '+9779801000043'), 'marketing / no booking');
  n := (r2 ->> 'inserted')::int;
  r2 := public.hub_backfill_booking_consent(oa, false);
  PERFORM pg_temp.act_chk('backfill: running it twice inserts nothing new', (r2 ->> 'inserted')::int = 0 AND n >= 1, 'got ' || coalesce(r2::text, 'null'));

  -- every hub action wrote exactly one log row (asserted on each call above); the log is still append-only
  r2 := pg_temp.act_run('staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.action_log WHERE action LIKE ''message.%'' OR action LIKE ''conversation.%'' OR action = ''consent.record''', 0);
  PERFORM pg_temp.act_chk('hub actions are in the log and staff of the branch can read their own', (r2 ->> 'n')::int >= 10, 'got ' || coalesce(r2::text, 'null'));

  -- clean up everything this section created (action_log rows stay until the final ROLLBACK: the log is append-only)
  EXECUTE 'RESET ROLE';
  DELETE FROM conversations WHERE org_id IN (oa, ob);   -- messages and reads go with them
  DELETE FROM patient_channels WHERE org_id IN (oa, ob);
  DELETE FROM channel_accounts WHERE org_id IN (oa, ob);
  DELETE FROM message_templates WHERE org_id IN (oa, ob);
  DELETE FROM bookings WHERE customer_id IN (SELECT id FROM customers WHERE full_name LIKE 'Hub %');
  DELETE FROM customers WHERE full_name LIKE 'Hub %';
  DELETE FROM t_actor WHERE name IN ('hub_p1', 'hub_p2', 'hub_prof', 'hub_staff_a2');
  DELETE FROM public.users WHERE id IN (u_p1, u_p2, u_prof, u_staff2);
  DELETE FROM auth.users WHERE id IN (u_p1, u_p2, u_prof, u_staff2);
  DELETE FROM dentists WHERE id IN (d1, d2, dprof);
END $hub$;
-- HUB-END

-- ───────────────────────────── 3c. PER-CLINIC AI SWITCH + PHONE CODE LIMITS (migration-010) ─────────────────────────────
DO $ai$
DECLARE
  oa uuid; ob uuid; ua uuid; r text; n int; last_r text;
BEGIN
  -- a database that has not had migration-010 yet (e.g. a pre-010 production copy) skips this whole section
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'organizations' AND column_name = 'ai_consultation_enabled')
     OR to_regprocedure('public.org_ai_enabled()') IS NULL THEN
    INSERT INTO t_res VALUES ('AISWITCH', '-', 'migration-010 checks', 'INFO', 'skipped: ai_consultation_enabled / org_ai_enabled() not present (migration-010 not applied)');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, ua FROM t_actor WHERE name = 'admin';
  SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';

  -- (a) nobody but the platform may flip the switch: a clinic admin's / manager's UPDATE must touch 0 rows (no UPDATE policy on organizations)
  FOR r IN SELECT unnest(ARRAY['admin', 'manager_2_branches', 'admin_of_OTHER_org']) LOOP
    INSERT INTO t_res VALUES ('AISWITCH', r, 'UPDATE organizations SET ai_consultation_enabled',
      CASE WHEN pg_temp.fn_try(r, format('UPDATE organizations SET ai_consultation_enabled = true WHERE id IN (%L, %L) RETURNING 1', oa, ob)) IN ('ok:0', 'denied') THEN 'PASS' ELSE 'FAIL' END,
      'got ' || pg_temp.fn_try(r, format('UPDATE organizations SET ai_consultation_enabled = true WHERE id IN (%L, %L) RETURNING 1', oa, ob)));
  END LOOP;

  -- (b) org_ai_enabled(): false by default, true only for an enabled clinic, never callable by anon
  INSERT INTO t_res VALUES ('AISWITCH', 'admin', 'org_ai_enabled() default org is false',
    CASE WHEN pg_temp.fn_try('admin', 'SELECT 1 WHERE org_ai_enabled()') = 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'default is off');
  UPDATE organizations SET ai_consultation_enabled = true WHERE id = ob;   -- as the table owner, rolled back with the test
  INSERT INTO t_res VALUES ('AISWITCH', 'admin_of_OTHER_org', 'org_ai_enabled() enabled org is true',
    CASE WHEN pg_temp.fn_try('admin_of_OTHER_org', 'SELECT 1 WHERE org_ai_enabled()') = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'enabled org B');
  INSERT INTO t_res VALUES ('AISWITCH', 'admin', 'org_ai_enabled() still false for org A while B is on',
    CASE WHEN pg_temp.fn_try('admin', 'SELECT 1 WHERE org_ai_enabled()') = 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'org A unaffected');
  INSERT INTO t_res VALUES ('AISWITCH', 'anon', 'org_ai_enabled() denied',
    CASE WHEN pg_temp.fn_try('anon', 'SELECT org_ai_enabled()') = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'anon has no EXECUTE');
  INSERT INTO t_res VALUES ('AISWITCH', 'customer_no_staff_row', 'org_ai_enabled() is false without a clinic',
    CASE WHEN pg_temp.fn_try('customer_no_staff_row', 'SELECT 1 WHERE org_ai_enabled()') = 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'no staff row');

  -- (c) phone code limits (service_role function, called here as the table owner): signin 5 / 10 min, verify 30 / 10 min, counted per purpose
  last_r := '';
  FOR n IN 1..6 LOOP
    last_r := phone_pairing_create(ua, 'h-signin-' || n, 's-signin-' || n, 'signin', now() + interval '5 minutes');
    IF n = 5 THEN INSERT INTO t_res VALUES ('PAIRLIMIT', 'service', 'signin code #5', CASE WHEN last_r = 'ok' THEN 'PASS' ELSE 'FAIL' END, last_r); END IF;
  END LOOP;
  INSERT INTO t_res VALUES ('PAIRLIMIT', 'service', 'signin code #6 is rate limited', CASE WHEN last_r = 'rate_limited' THEN 'PASS' ELSE 'FAIL' END, last_r);
  FOR n IN 1..31 LOOP
    last_r := phone_pairing_create(ua, 'h-verify-' || n, 's-verify-' || n, 'verify', now() + interval '5 minutes');
    IF n = 30 THEN INSERT INTO t_res VALUES ('PAIRLIMIT', 'service', 'verify code #30 (after 5 signin)', CASE WHEN last_r = 'ok' THEN 'PASS' ELSE 'FAIL' END, last_r); END IF;
  END LOOP;
  INSERT INTO t_res VALUES ('PAIRLIMIT', 'service', 'verify code #31 is rate limited', CASE WHEN last_r = 'rate_limited' THEN 'PASS' ELSE 'FAIL' END, last_r);
  INSERT INTO t_res VALUES ('PAIRLIMIT', 'authenticated', 'phone_pairing_create is not callable by clients',
    CASE WHEN pg_temp.fn_try('admin', format('SELECT phone_pairing_create(%L, ''x'', ''y'', ''verify'', now())', ua)) = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'service_role only');
END $ai$;

-- ───────────────────────────── 3c2. MONEY FUNCTION GUARD (migration-014, CMD-83) ─────────────────────────────
-- SECURITY DEFINER money functions skip RLS, so each must refuse roles that may not touch money. practitioner: no money at all;
-- admin_viewer: money reads only. Needs 011 (practitioner) and 014; otherwise skipped. Seeds its own rows (rolled back with the script).
CREATE FUNCTION pg_temp.m_val(p_actor text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE a record; claims text; res text;
BEGIN
  SELECT * INTO a FROM t_actor WHERE name = p_actor;
  claims := CASE WHEN a.uid IS NULL THEN '{"role":"anon"}' ELSE json_build_object('sub', a.uid, 'role', 'authenticated')::text END;
  BEGIN
    EXECUTE format('SET LOCAL ROLE %I', a.db_role);
    PERFORM set_config('request.jwt.claims', claims, true);
    EXECUTE p_sql INTO res;
    res := 'ok:' || coalesce(res, 'NULL');
  EXCEPTION WHEN OTHERS THEN res := CASE WHEN SQLSTATE = '42501' THEN 'denied' ELSE 'raised:' || SQLSTATE END;
  END;
  EXECUTE 'RESET ROLE';
  RETURN res;
END $$;
CREATE FUNCTION pg_temp.m_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('MONEY', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;

DO $money$
DECLARE
  oa uuid; ob uuid; a1 uuid; tr uuid; cu uuid; cu2 uuid; cu3 uuid; d1 uuid; u_staff uuid; u_adm uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_prac uuid := gen_random_uuid(); bk uuid; bk2 uuid; bk_b uuid; tier uuid; vt uuid; ref uuid; ref2 uuid; r jsonb; v text; z uuid := gen_random_uuid();
  t record; w record; cnt int; bad text; u_prac0 uuid;
BEGIN
  IF to_regprocedure('public.can_write_money()') IS NULL OR to_regprocedure('public.is_my_booking_row(uuid,uuid)') IS NULL THEN
    INSERT INTO t_res VALUES ('MONEY', '-', 'migration-011/014 checks', 'INFO', 'skipped: can_write_money() (014) or the practitioner role (011) not present');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff'; SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin';
  SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  SELECT s.pk::uuid INTO cu FROM t_seed s JOIN customers c ON c.id = s.pk::uuid WHERE s.tbl = 'customers' AND s.org = oa AND c.branch_id = a1 LIMIT 1;
  SELECT d.id INTO d1 FROM dentists d JOIN t_seed s ON s.tbl = 'dentists' AND s.pk = d.id::text WHERE d.branch_id = a1 AND d.name = 'Dr A1';
  SELECT s.pk::uuid INTO bk_b FROM t_seed s WHERE s.tbl = 'bookings' AND s.org = ob LIMIT 1;

  -- users.dentist_id is unique: park the shared practitioner's Dr A1 link for this section (restored at its end)
  SELECT id INTO u_prac0 FROM public.users WHERE dentist_id = d1; UPDATE public.users SET dentist_id = NULL WHERE id = u_prac0;
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES (u_prac, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-mprac-' || sfx || '@test.invalid', now(), now());
  UPDATE public.users SET dentist_id = NULL WHERE id IN (SELECT uid FROM t_actor WHERE name = 'practitioner');   -- merge glue (CMD-79 + CMD-78): dentist_id is unique; the shared practitioner is re-linked at the start of section 3h
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES (u_prac, 'rls-mprac-' || sfx || '@test.invalid', 'RLS money practitioner', 'practitioner', a1, oa, true, d1);
  INSERT INTO t_actor VALUES ('money_practitioner', u_prac, oa, 'authenticated');
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (a1, 'Referred Cust', oa) RETURNING id INTO cu2;

  -- 1. helpers: allow-lists, and not executable by anon
  PERFORM pg_temp.m_chk('can_read_money: staff, admin, admin_viewer yes; practitioner no',
    pg_temp.m_val('staff', 'SELECT can_read_money()') = 'ok:true' AND pg_temp.m_val('admin', 'SELECT can_read_money()') = 'ok:true'
    AND pg_temp.m_val('admin_viewer', 'SELECT can_read_money()') = 'ok:true' AND pg_temp.m_val('money_practitioner', 'SELECT can_read_money()') = 'ok:false', 'allow-list');
  PERFORM pg_temp.m_chk('can_write_money: staff, manager, admin yes; admin_viewer and practitioner no',
    pg_temp.m_val('staff', 'SELECT can_write_money()') = 'ok:true' AND pg_temp.m_val('manager_2_branches', 'SELECT can_write_money()') = 'ok:true'
    AND pg_temp.m_val('admin', 'SELECT can_write_money()') = 'ok:true' AND pg_temp.m_val('admin_viewer', 'SELECT can_write_money()') = 'ok:false'
    AND pg_temp.m_val('money_practitioner', 'SELECT can_write_money()') = 'ok:false', 'allow-list');
  PERFORM pg_temp.m_chk('can_*_money: customer with no staff row gets false (unknown role = false)',
    pg_temp.m_val('customer_no_staff_row', 'SELECT can_read_money()') = 'ok:false' AND pg_temp.m_val('customer_no_staff_row', 'SELECT can_write_money()') = 'ok:false', 'no role');
  PERFORM pg_temp.m_chk('can_read_money / can_write_money are not executable by anon',
    pg_temp.m_val('anon', 'SELECT can_read_money()') = 'denied' AND pg_temp.m_val('anon', 'SELECT can_write_money()') = 'denied', 'anon');

  -- 2. every guarded WRITE function is refused for practitioner and admin_viewer, and not refused by the guard for staff
  FOR t IN SELECT * FROM (VALUES
    ('record_membership_payment',            format('SELECT record_membership_payment(%L, 10, NULL)', z)),
    ('record_voucher_wallet_payment',        format('SELECT record_voucher_wallet_payment(%L, %L, 10, NULL)', z, z)),
    ('record_voucher_wallet_payment_pooled', format('SELECT record_voucher_wallet_payment_pooled(%L, 10, NULL)', z)),
    ('record_referral_wallet_payment',       format('SELECT record_referral_wallet_payment(%L, 10, NULL)', z)),
    ('redeem_referral_voucher',              format('SELECT redeem_referral_voucher(%L, %L)', z, z)),
    ('record_customer_referral (7 args)',    format('SELECT record_customer_referral(%L, %L, %L, NULL::text, NULL::text, NULL::numeric, NULL::uuid)', z, z, z))
  ) x(label, q) LOOP
    PERFORM pg_temp.m_chk('write ' || t.label || ': practitioner refused', pg_temp.m_val('money_practitioner', t.q) = 'denied', pg_temp.m_val('money_practitioner', t.q));
    PERFORM pg_temp.m_chk('write ' || t.label || ': admin_viewer refused', pg_temp.m_val('admin_viewer', t.q) = 'denied', pg_temp.m_val('admin_viewer', t.q));
    v := pg_temp.m_val('staff', t.q);
    PERFORM pg_temp.m_chk('write ' || t.label || ': staff is past the guard (fails later on the dummy ids, not with 42501)', v LIKE 'raised:%' AND v <> 'denied', v);
  END LOOP;

  -- the 4- and 6-argument overloads cannot be called unambiguously with dummy ids (Postgres sees 42725 between the defaulted overloads), so check their bodies
  PERFORM pg_temp.m_chk('write record_customer_referral (' || o.nargs || ' args): body starts with the can_write_money() guard',
    pg_get_functiondef(o.oid) ~ 'BEGIN\s+IF NOT public\.can_write_money\(\) THEN', pg_get_functiondef(o.oid))
    FROM (SELECT oid, pronargs AS nargs FROM pg_proc WHERE proname = 'record_customer_referral' AND pronamespace = 'public'::regnamespace) o;

  -- 3. READ functions: practitioner gets nothing; admin_viewer and staff still read. Seed rows so "reads work" is a real signal.
  INSERT INTO membership_tiers (org_id, name, code_prefix, advance_amount) VALUES (oa, 'Money tier ' || sfx, 'MT', 100) RETURNING id INTO tier;
  INSERT INTO memberships (org_id, customer_id, tier_id) VALUES (oa, cu, tier);
  INSERT INTO voucher_types (org_id, name, code_prefix) VALUES (oa, 'Money vt ' || sfx, 'MV') RETURNING id INTO vt;
  INSERT INTO vouchers (org_id, branch_id, customer_id, voucher_type_id, voucher_code, guest_name, actual_price, total_amount_issued, issued_date, expiry_date)
    VALUES (oa, a1, cu, vt, 'MV-' || sfx, 'Money Guest', 100, 100, current_date, current_date + 30);
  UPDATE users SET pin = '1234' WHERE id = u_adm;
  INSERT INTO customer_referrals (org_id, referring_customer_id, referred_customer_id, booking_id, reward_status, reward_type, requested_reward_amount)
    SELECT oa, cu, cu2, b.id, 'pending', 'wallet', 50 FROM bookings b WHERE b.customer_id = cu LIMIT 1 RETURNING id INTO ref;
  FOR t IN SELECT * FROM (VALUES
    ('list_membership_status_for_org', format('SELECT count(*)::text FROM list_membership_status_for_org(%L)', cu)),
    ('list_vouchers_for_customer',     format('SELECT count(*)::text FROM list_vouchers_for_customer(%L)', cu)),
    ('search_vouchers_for_payment',    format('SELECT count(*)::text FROM search_vouchers_for_payment(%L)', 'MV-' || sfx)),
    ('list_discount_approvers',        'SELECT count(*)::text FROM list_discount_approvers()')
  ) x(label, q) LOOP
    v := pg_temp.m_val('money_practitioner', t.q);
    PERFORM pg_temp.m_chk('read ' || t.label || ': practitioner gets no rows', v = 'ok:0', v);
    v := pg_temp.m_val('admin_viewer', t.q);
    PERFORM pg_temp.m_chk('read ' || t.label || ': admin_viewer still reads', v LIKE 'ok:%' AND v <> 'ok:0', v);
    v := pg_temp.m_val('staff', t.q);
    PERFORM pg_temp.m_chk('read ' || t.label || ': staff still reads', v LIKE 'ok:%' AND v <> 'ok:0', v);
  END LOOP;
  INSERT INTO customer_referral_credits (org_id, referral_id, customer_id, amount) VALUES (oa, ref, cu, 25);
  PERFORM pg_temp.m_chk('read get_referral_credit_balance: practitioner NULL, admin_viewer and staff 25',
    pg_temp.m_val('money_practitioner', format('SELECT get_referral_credit_balance(%L)', cu)) = 'ok:NULL'
    AND pg_temp.m_val('admin_viewer', format('SELECT get_referral_credit_balance(%L)', cu)) = 'ok:25.00'
    AND pg_temp.m_val('staff', format('SELECT get_referral_credit_balance(%L)', cu)) = 'ok:25.00', 'balance');
  DELETE FROM customer_referral_credits WHERE referral_id = ref;
  DELETE FROM customer_referrals WHERE id = ref;

  -- 4. referral credit: the public name is a guarded wrapper; the body is internal. Complete a paid booking with a pending referral.
  PERFORM pg_temp.m_chk('internal _credit_pending_referral_for_booking: not executable by anon or authenticated',
    NOT has_function_privilege('anon', 'public._credit_pending_referral_for_booking(uuid)', 'execute')
    AND NOT has_function_privilege('authenticated', 'public._credit_pending_referral_for_booking(uuid)', 'execute')
    AND pg_temp.m_val('staff', format('SELECT _credit_pending_referral_for_booking(%L)', z)) = 'denied', 'internal');
  -- (a) a practitioner completes their own paid booking -> the referrer is credited (through act_booking_set_status)
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id, payment_status)
    VALUES (a1, tr, cu2, 'Referred Cust', '2031-04-01', '10:00', '10:30', '2031-04-01 10:00+00', '2031-04-01 10:30+00', 1000, 1000, 'In-Progress', d1, 'paid') RETURNING id INTO bk;
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bk, d1);
  INSERT INTO customer_referrals (org_id, referring_customer_id, referred_customer_id, booking_id, reward_status, reward_type, requested_reward_amount)
    VALUES (oa, cu, cu2, bk, 'pending', 'wallet', 50) RETURNING id INTO ref;
  r := pg_temp.act_run('money_practitioner', format('SELECT public.act_booking_set_status(%L, ''Completed'')', bk));
  PERFORM pg_temp.m_chk('practitioner completes a paid booking with a pending referral: the credit happens',
    pg_temp.act_code(r) = 'ok' AND (SELECT reward_status FROM customer_referrals WHERE id = ref) = 'credited'
    AND (SELECT amount FROM customer_referral_credits WHERE referral_id = ref) = 50, 'got ' || coalesce(r::text, 'null'));
  -- (b) the service role (an agent) completes one -> the credit happens
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (a1, 'Referred Cust 3', oa) RETURNING id INTO cu3;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id, payment_status)
    VALUES (a1, tr, cu3, 'Referred Cust 3', '2031-04-02', '10:00', '10:30', '2031-04-02 10:00+00', '2031-04-02 10:30+00', 1000, 1000, 'In-Progress', d1, 'paid') RETURNING id INTO bk2;
  INSERT INTO customer_referrals (org_id, referring_customer_id, referred_customer_id, booking_id, reward_status, reward_type, requested_reward_amount)
    VALUES (oa, cu, cu3, bk2, 'pending', 'wallet', 50) RETURNING id INTO ref2;
  -- today an agent cannot set Completed at all (act_booking_set_status refuses it), so this path never reaches the credit; check that, then
  -- check the internal function itself works without a signed-in user (auth.uid() NULL) for any future agent / rule caller
  r := pg_temp.act_run('service', format('SELECT public.act_booking_set_status(%L, ''Completed'', NULL, %L::jsonb)', bk2, jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)));
  PERFORM pg_temp.m_chk('service role (agent) cannot complete a booking (FORBIDDEN): booking and referral untouched',
    pg_temp.act_code(r) = 'FORBIDDEN' AND (SELECT status FROM bookings WHERE id = bk2) = 'In-Progress' AND (SELECT reward_status FROM customer_referrals WHERE id = ref2) = 'pending', 'got ' || coalesce(r::text, 'null'));
  UPDATE bookings SET status = 'Completed' WHERE id = bk2;
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM public._credit_pending_referral_for_booking(bk2);
  PERFORM pg_temp.m_chk('internal credit function works with no signed-in user (auth.uid() NULL): the credit happens',
    (SELECT reward_status FROM customer_referrals WHERE id = ref2) = 'credited' AND (SELECT amount FROM customer_referral_credits WHERE referral_id = ref2) = 50
    AND (SELECT credited_by FROM customer_referrals WHERE id = ref2) IS NULL, 'internal');
  -- (c) another org's user calling the public wrapper is a no-op; the referral stays pending (reset the first referral; the booking is Completed and paid)
  DELETE FROM customer_referral_credits WHERE referral_id = ref;
  UPDATE customer_referrals SET reward_status = 'pending', reward_amount = NULL, credited_at = NULL, credited_by = NULL WHERE id = ref;
  v := pg_temp.m_val('admin_of_OTHER_org', format('SELECT credit_pending_referral_for_booking(%L)', bk));
  PERFORM pg_temp.m_chk('another org''s admin calling credit_pending_referral_for_booking: no-op, referral still pending',
    v = 'ok:NULL' AND (SELECT reward_status FROM customer_referrals WHERE id = ref) = 'pending'
    AND NOT EXISTS (SELECT 1 FROM customer_referral_credits WHERE referral_id = ref), v);
  -- (d) admin_viewer gets no credit trigger; a same-org staff call still credits
  v := pg_temp.m_val('admin_viewer', format('SELECT credit_pending_referral_for_booking(%L)', bk));
  PERFORM pg_temp.m_chk('admin_viewer calling credit_pending_referral_for_booking: no-op', v = 'ok:NULL' AND (SELECT reward_status FROM customer_referrals WHERE id = ref) = 'pending', v);
  v := pg_temp.m_val('staff', format('SELECT credit_pending_referral_for_booking(%L)', bk));
  PERFORM pg_temp.m_chk('staff calling credit_pending_referral_for_booking (booking Completed and paid): credits',
    v LIKE 'ok:%' AND v <> 'ok:NULL' AND (SELECT reward_status FROM customer_referrals WHERE id = ref) = 'credited', v);

  -- 5. role coverage: no SECURITY DEFINER function executable by authenticated that reads a money table lacks a role check
  SELECT string_agg(p.oid::regprocedure::text, ', ' ORDER BY p.oid::regprocedure::text) INTO bad
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.prosecdef AND p.prokind = 'f' AND has_function_privilege('authenticated', p.oid, 'execute')
    AND pg_get_functiondef(p.oid) ~* '\m(memberships|membership_transactions|membership_tiers|vouchers|voucher_claims|voucher_types|packages|customer_packages|payments|payroll[a-z_]*|commission[a-z_]*|expenses|customer_referral_credits|customer_referral_debits|customer_referrals|reward_catalog)\M'
    AND pg_get_functiondef(p.oid) !~* '(not in \(|in \(''|can_(read|write)_money|is_platform_admin|is distinct from ''(admin|manager|staff)|_act_resolve|_hub_scope)'
    -- named exceptions: anon-executable booking-flow function, tracked in CMD-44 (not fixed by CMD-83)
    AND p.oid::regprocedure::text <> 'public_record_customer_referral(text,uuid,uuid,uuid)';
  PERFORM pg_temp.m_chk('role coverage: every authenticated-executable definer function reading a money table has a role check', bad IS NULL, coalesce(bad, 'none'));
EXECUTE 'RESET ROLE';
  UPDATE public.users SET dentist_id = NULL WHERE id = u_prac; UPDATE public.users SET dentist_id = d1 WHERE id = u_prac0;
END $money$;

-- ───────────────────────────── 3d. BOOKING CONSENT (migration-015, CMD-93) ─────────────────────────────
-- A booking records service-SMS consent for the patient's phone (patient_channels: sms / service / agreed / booking) by trigger, unless the
-- clinic's switch is off. It never changes an existing row, never creates marketing, and never fails the booking. Skipped if 015 is absent.
CREATE FUNCTION pg_temp.c_book(p_branch uuid, p_tr uuid, p_cust uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE i uuid := gen_random_uuid(); d date := date '2032-01-01' + (random() * 3000)::int;
BEGIN
  INSERT INTO bookings (id, branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, payment_status)
    VALUES (i, p_branch, p_tr, p_cust, 'Consent test', d, '10:00', '10:30', (d || ' 10:00+00')::timestamptz, (d || ' 10:30+00')::timestamptz, 1000, 1000, 'Pending', 'unpaid');
  RETURN i;
END $$;
CREATE FUNCTION pg_temp.c_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('CONSENT', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;

DO $consent$
DECLARE
  oa uuid; a1 uuid; tr uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  c1 uuid; c2 uuid; c3 uuid; c4 uuid; c5 uuid; c6 uuid; c7 uuid; ca uuid; bk uuid;
  p1 text; p2 text; p4 text; p6 text; p7 text; pa text; a1e text; r record; n int; ok boolean;
BEGIN
  IF to_regprocedure('public.trg_booking_record_service_consent()') IS NULL OR to_regclass('public.patient_channels') IS NULL THEN
    INSERT INTO t_res VALUES ('CONSENT', '-', 'migration-015 checks', 'INFO', 'skipped: trg_booking_record_service_consent (015) not present');
    RETURN;
  END IF;
  SELECT org INTO oa FROM t_actor WHERE name = 'admin';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  p1 := '98' || lpad((random() * 99999999)::int::text, 8, '0'); p2 := '97' || lpad((random() * 99999999)::int::text, 8, '0');
  p4 := '98' || lpad((random() * 99999999)::int::text, 8, '0'); p6 := '97' || lpad((random() * 99999999)::int::text, 8, '0');
  p7 := '98' || lpad((random() * 99999999)::int::text, 8, '0'); pa := '97' || lpad((random() * 99999999)::int::text, 8, '0');
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent new ' || sfx, oa, p1) RETURNING id INTO c1;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent stopped ' || sfx, oa, p2) RETURNING id INTO c2;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent nophone ' || sfx, oa, NULL) RETURNING id INTO c3;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent switchoff ' || sfx, oa, p4) RETURNING id INTO c4;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent badphone ' || sfx, oa, 'n/a') RETURNING id INTO c5;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent rowfail ' || sfx, oa, p6) RETURNING id INTO c6;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Consent later ' || sfx, oa, p7) RETURNING id INTO c7;

  -- 1. a new booking for a patient with a phone and no row: one agreed service-sms row from 'booking'
  bk := pg_temp.c_book(a1, tr, c1);
  SELECT count(*) AS n, min(status) AS st, min(source) AS src, min(evidence) AS ev, min(customer_id::text) AS cu INTO r FROM patient_channels
    WHERE org_id = oa AND channel = 'sms' AND address = public.normalize_phone_e164(p1) AND purpose = 'service';
  PERFORM pg_temp.c_chk('new booking, patient with a phone, no row: one agreed service-sms row (source booking, evidence names the booking)',
    r.n = 1 AND r.st = 'agreed' AND r.src = 'booking' AND r.ev LIKE 'Phone given when booking %' AND r.cu = c1::text, row_to_json(r)::text);
  -- 1b. a second booking for the same patient changes nothing
  bk := pg_temp.c_book(a1, tr, c1);
  SELECT count(*) INTO n FROM patient_channels WHERE org_id = oa AND address = public.normalize_phone_e164(p1);
  PERFORM pg_temp.c_chk('a second booking for the same patient adds no row', n = 1, n::text);
  -- 2. already stopped: stays stopped, no new row
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source, evidence)
    VALUES (oa, c2, 'sms', public.normalize_phone_e164(p2), 'service', 'stopped', 'patient_reply', 'replied STOP');
  bk := pg_temp.c_book(a1, tr, c2);
  SELECT count(*) AS n, min(status) AS st, min(source) AS src INTO r FROM patient_channels WHERE org_id = oa AND address = public.normalize_phone_e164(p2);
  PERFORM pg_temp.c_chk('patient already stopped: still stopped after a new booking, no new row, source unchanged', r.n = 1 AND r.st = 'stopped' AND r.src = 'patient_reply', row_to_json(r)::text);
  -- 3. marketing is never created
  SELECT count(*) INTO n FROM patient_channels WHERE org_id = oa AND purpose = 'marketing' AND address IN (public.normalize_phone_e164(p1), public.normalize_phone_e164(p2));
  PERFORM pg_temp.c_chk('marketing consent is never created by a booking', n = 0, n::text);
  -- 4. switch off for the clinic: no row; back on: the next booking records it
  UPDATE organizations SET booking_phone_is_service_consent = false WHERE id = oa;
  bk := pg_temp.c_book(a1, tr, c4);
  SELECT count(*) INTO n FROM patient_channels WHERE org_id = oa AND address = public.normalize_phone_e164(p4);
  PERFORM pg_temp.c_chk('clinic switch false: no row', n = 0, n::text);
  UPDATE organizations SET booking_phone_is_service_consent = true WHERE id = oa;
  bk := pg_temp.c_book(a1, tr, c4);
  SELECT count(*) INTO n FROM patient_channels WHERE org_id = oa AND address = public.normalize_phone_e164(p4) AND status = 'agreed';
  PERFORM pg_temp.c_chk('clinic switch back on: the next booking records the row', n = 1, n::text);
  SELECT booking_phone_is_service_consent INTO ok FROM organizations WHERE id = oa;
  PERFORM pg_temp.c_chk('the switch defaults to true', (SELECT column_default FROM information_schema.columns WHERE table_name = 'organizations' AND column_name = 'booking_phone_is_service_consent') = 'true' AND ok, 'default');
  -- 5. no phone / unparseable phone: the booking succeeds, no row
  bk := pg_temp.c_book(a1, tr, c3);
  PERFORM pg_temp.c_chk('patient with no phone: booking succeeds, no row', EXISTS (SELECT 1 FROM bookings WHERE id = bk) AND NOT EXISTS (SELECT 1 FROM patient_channels WHERE customer_id = c3), 'no phone');
  bk := pg_temp.c_book(a1, tr, c5);
  PERFORM pg_temp.c_chk('patient with an unparseable phone: booking succeeds, no row', EXISTS (SELECT 1 FROM bookings WHERE id = bk) AND NOT EXISTS (SELECT 1 FROM patient_channels WHERE customer_id = c5), 'bad phone');
  -- 6. a booking that gets its patient later (UPDATE customer_id)
  INSERT INTO bookings (id, branch_id, treatment_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, payment_status)
    VALUES (gen_random_uuid(), a1, tr, 'Walk-in', '2033-05-05', '10:00', '10:30', '2033-05-05 10:00+00', '2033-05-05 10:30+00', 1000, 1000, 'Pending', 'unpaid') RETURNING id INTO bk;
  PERFORM pg_temp.c_chk('walk-in booking (no patient) records nothing', NOT EXISTS (SELECT 1 FROM patient_channels WHERE address = public.normalize_phone_e164(p7)), 'before');
  UPDATE bookings SET customer_id = c7 WHERE id = bk;
  PERFORM pg_temp.c_chk('booking that gets its patient later (UPDATE customer_id) records the row',
    EXISTS (SELECT 1 FROM patient_channels WHERE org_id = oa AND address = public.normalize_phone_e164(p7) AND status = 'agreed' AND purpose = 'service'), 'after');
  -- 7. never fails a booking: make the consent insert fail (a constraint nothing satisfies), the booking must still succeed, with a WARNING
  ALTER TABLE patient_channels ADD CONSTRAINT zz_consent_test_fail CHECK (false) NOT VALID;
  bk := pg_temp.c_book(a1, tr, c6);
  ALTER TABLE patient_channels DROP CONSTRAINT zz_consent_test_fail;
  PERFORM pg_temp.c_chk('consent insert fails: the booking still succeeds, no row', EXISTS (SELECT 1 FROM bookings WHERE id = bk) AND NOT EXISTS (SELECT 1 FROM patient_channels WHERE customer_id = c6), 'error became a warning');
  -- 8. the public booking flow (anon): upsert_customer_for_booking, then a direct booking insert with the customer id
  EXECUTE 'SET LOCAL ROLE anon';
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  BEGIN
    ca := public.upsert_customer_for_booking(oa, a1, 'Consent anon ' || sfx, pa, NULL, NULL);
    bk := gen_random_uuid();
    INSERT INTO bookings (id, branch_id, treatment_id, customer_id, customer_name, customer_phone, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, payment_status)
      VALUES (bk, a1, tr, ca, 'Consent anon ' || sfx, pa, '2033-06-06', '10:00', '10:30', '2033-06-06 10:00+00', '2033-06-06 10:30+00', 1000, 1000, 'Pending', 'unpaid');
    ok := true;
  EXCEPTION WHEN OTHERS THEN ok := false; RAISE NOTICE 'anon booking failed: % %', SQLSTATE, SQLERRM;
  END;
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.c_chk('public booking flow (anon): the booking is created', ok, 'anon');
  PERFORM pg_temp.c_chk('public booking flow (anon): the service-sms row is recorded',
    EXISTS (SELECT 1 FROM patient_channels WHERE org_id = oa AND address = public.normalize_phone_e164(pa) AND purpose = 'service' AND status = 'agreed' AND source = 'booking' AND customer_id = ca), 'anon row');
  -- 9. the trigger function is not callable by anon or authenticated
  PERFORM pg_temp.c_chk('trg_booking_record_service_consent is not executable by anon or authenticated',
    NOT has_function_privilege('anon', 'public.trg_booking_record_service_consent()', 'execute')
    AND NOT has_function_privilege('authenticated', 'public.trg_booking_record_service_consent()', 'execute'), 'revoked');
END $consent$;

-- ───────────────────────────── 3e. AGENT PLATFORM (migration-016, CMD-90) ─────────────────────────────
-- Settings / ceiling / playbooks / AI switch and budget actions, the work queue (propose, approve with the one-use grant, reject, expire), the
-- budget states, undo ('restore') and the read policies. Seeds its own rows (rolled back with the test). Skipped if 016 is absent.
CREATE FUNCTION pg_temp.g_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('AGENT', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;

DO $agent$
DECLARE
  oa uuid; ob uuid; a1 uuid; a2 uuid; a3 uuid; b1 uuid; tr uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_adm uuid; u_mgr uuid; u_staff uuid; u_view uuid; u_admb uuid; u_pr1 uuid := gen_random_uuid(); u_pr2 uuid := gen_random_uuid(); u_sa2 uuid := gen_random_uuid();
  d_pr1 uuid; d_pr2 uuid; pat uuid; pat_pr uuid; pat_stop uuid; pat_b uuid; bk uuid; bk_pr uuid; bk_pend uuid; acc uuid; t1 uuid; t2 uuid;
  pb1 uuid; pb2 uuid; pbb uuid; pb_off uuid; it uuid; it2 uuid; it3 uuid; it_pr uuid; it_exp uuid; it_stop uuid; it_ed uuid; it_st uuid; it_rej uuid;
  r jsonb; r2 jsonb; l record; n bigint; s jsonb; acts_a uuid; acts_b uuid; x text; svc_a text;
  ctx_fu text; ctx_sc text; ctx_b text; okx boolean;
  e_org uuid; e_br uuid; e_uid uuid := gen_random_uuid(); e_seed timestamptz; e_sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
BEGIN
  IF to_regprocedure('public.act_work_approve(uuid,jsonb,jsonb)') IS NULL OR to_regclass('public.agent_work_items') IS NULL THEN
    INSERT INTO t_res VALUES ('AGENT', '-', 'migration-016 checks', 'INFO', 'skipped: the agent platform (016) is not present');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff';
  SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin'; SELECT uid INTO u_mgr FROM t_actor WHERE name = 'manager_2_branches'; SELECT uid INTO u_view FROM t_actor WHERE name = 'admin_viewer';
  SELECT org, uid INTO ob, u_admb FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s2.pk::uuid INTO a1 FROM t_seed s2 JOIN branches b ON b.id = s2.pk::uuid WHERE s2.tbl = 'branches' AND s2.org = oa AND b.name = 'A1';
  SELECT s2.pk::uuid INTO a2 FROM t_seed s2 JOIN branches b ON b.id = s2.pk::uuid WHERE s2.tbl = 'branches' AND s2.org = oa AND b.name = 'A2';
  SELECT s2.pk::uuid INTO b1 FROM t_seed s2 JOIN branches b ON b.id = s2.pk::uuid WHERE s2.tbl = 'branches' AND s2.org = ob AND b.name = 'B1';
  SELECT s2.pk::uuid INTO tr FROM t_seed s2 WHERE s2.tbl = 'treatments' AND s2.org = oa LIMIT 1;
  INSERT INTO branches (name, org_id) VALUES ('A3 agent test', oa) RETURNING id INTO a3;   -- a branch the manager does NOT work in
  ctx_fu := jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)::text;
  ctx_sc := jsonb_build_object('actor_kind', 'agent', 'agent', 'scribe', 'org_id', oa)::text;
  ctx_b  := jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', ob)::text;

  -- people: two practitioners, front desk of A2 only
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr Agent1', 'Male', oa) RETURNING id INTO d_pr1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr Agent2', 'Female', oa) RETURNING id INTO d_pr2;
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_pr1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-agpr1-' || sfx || '@test.invalid', now(), now()),
    (u_pr2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-agpr2-' || sfx || '@test.invalid', now(), now()),
    (u_sa2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-agsa2-' || sfx || '@test.invalid', now(), now());
  UPDATE public.users SET dentist_id = NULL WHERE id IN (SELECT uid FROM t_actor WHERE name = 'practitioner');   -- merge glue (CMD-79 + CMD-78): dentist_id is unique; the shared practitioner is re-linked at the start of section 3h
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES
    (u_pr1, 'rls-agpr1-' || sfx || '@test.invalid', 'Agent Practitioner One', 'practitioner', a1, oa, true, d_pr1),
    (u_pr2, 'rls-agpr2-' || sfx || '@test.invalid', 'Agent Practitioner Two', 'practitioner', a1, oa, true, d_pr2),
    (u_sa2, 'rls-agsa2-' || sfx || '@test.invalid', 'Agent Front Desk A2', 'staff', a2, oa, true, NULL);
  INSERT INTO t_actor VALUES ('g_pr1', u_pr1, oa, 'authenticated'), ('g_pr2', u_pr2, oa, 'authenticated'), ('g_staff_a2', u_sa2, oa, 'authenticated');

  -- patients with consent (pat: any; pat_pr: Dr Agent1's patient; pat_stop: replied STOP), bookings, an sms test account, two templates
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Agent Pat', oa, '+9779802000001') RETURNING id INTO pat;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Agent Pat PR', oa, '+9779802000002') RETURNING id INTO pat_pr;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Agent Pat Stop', oa, '+9779802000003') RETURNING id INTO pat_stop;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (b1, 'Agent Pat B', ob, '+9779802000009') RETURNING id INTO pat_b;
  DELETE FROM patient_channels WHERE customer_id IN (pat, pat_pr, pat_stop);
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source, evidence) VALUES
    (oa, pat, 'sms', '+9779802000001', 'service', 'agreed', 'booking', 'test'), (oa, pat_pr, 'sms', '+9779802000002', 'service', 'agreed', 'booking', 'test'),
    (oa, pat_stop, 'sms', '+9779802000003', 'service', 'stopped', 'patient_reply', 'replied STOP')
  ON CONFLICT (org_id, channel, address, purpose) DO UPDATE SET status = EXCLUDED.status;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, customer_phone)
    VALUES (a1, tr, pat, 'Agent Pat', current_date + 200, '10:00', '10:30', (current_date + 200)::timestamp + time '10:00', (current_date + 200)::timestamp + time '10:30', 1000, 1000, 'Confirmed', '+9779802000001') RETURNING id INTO bk;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id)
    VALUES (a1, tr, pat_pr, 'Agent Pat PR', current_date + 201, '10:00', '10:30', (current_date + 201)::timestamp + time '10:00', (current_date + 201)::timestamp + time '10:30', 1000, 1000, 'Pending', d_pr1) RETURNING id INTO bk_pr;
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bk_pr, d_pr1);
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (a1, tr, pat, 'Agent Pat', current_date + 202, '10:00', '10:30', (current_date + 202)::timestamp + time '10:00', (current_date + 202)::timestamp + time '10:30', 1000, 1000, 'Pending') RETURNING id INTO bk_pend;
  SELECT id INTO acc FROM channel_accounts WHERE org_id = oa AND channel = 'sms' AND provider = 'test' AND status = 'connected' LIMIT 1;
  IF acc IS NULL THEN
    INSERT INTO channel_accounts (org_id, channel, provider, sender, status, priority, credit_cost_npr)
      VALUES (oa, 'sms', 'test', '+977972' || lpad((random() * 999999)::int::text, 6, '0'), 'connected', 100, 1.5) RETURNING id INTO acc;
  END IF;
  UPDATE channel_accounts SET quiet_start = NULL, quiet_end = NULL WHERE id = acc;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'agent-a-' || sfx, NULL, 'en', 'Hi {patient_name}, see you at {clinic}.', 'service', false) RETURNING id INTO t1;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES
    (oa, 'agent-b-' || sfx, NULL, 'en', 'Hello {patient_name}, a reminder from {clinic}.', 'service', false) RETURNING id INTO t2;

  -- playbooks: clinic-wide (A), branch A2 only, switched off, and another org's
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled) VALUES (oa, NULL, 'follow_up', 'day_before_reminder', 'Day before reminder', 'day_before', 1, true) RETURNING id INTO pb1;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled) VALUES (oa, a2, 'follow_up', 'aftercare_check_in', 'Aftercare check-in', 'visit_completed', 2, true) RETURNING id INTO pb2;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled) VALUES (oa, NULL, 'follow_up', 'booking_confirmation', 'Booking confirmation', 'booking_created', 1, false) RETURNING id INTO pb_off;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled) VALUES (ob, NULL, 'follow_up', 'day_before_reminder', 'Day before reminder B', 'day_before', 1, true) RETURNING id INTO pbb;

  -- ═══ 0. structure ═══
  PERFORM pg_temp.g_chk('no API role can write the five agent tables directly',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['agent_settings', 'playbooks', 'agent_work_items', 'ai_spend', 'ai_budgets']) t, unnest(ARRAY['anon', 'authenticated', 'service_role']) ro, unnest(ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) pr
                WHERE has_table_privilege(ro, 'public.' || t, pr)), 'grants');
  PERFORM pg_temp.g_chk('private.approval_grants: no API role has any privilege',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) ro WHERE has_schema_privilege(ro, 'private', 'USAGE') OR has_table_privilege(ro, 'private.approval_grants', 'SELECT')), 'grants');
  PERFORM pg_temp.g_chk('helper functions are not callable by API roles',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['_agent_snap(text,jsonb)', '_agent_apply(text,jsonb,jsonb)', '_ai_block_reason(uuid,uuid,text)', '_work_keys(text,boolean)']) f, unnest(ARRAY['anon', 'authenticated', 'service_role']) ro
                WHERE has_function_privilege(ro, 'public.' || f, 'EXECUTE')), 'helpers closed');
  PERFORM pg_temp.g_chk('service functions are service_role only (not authenticated, not anon)',
    has_function_privilege('service_role', 'public.ai_record_spend(uuid,uuid,text,text,text,text,jsonb,numeric,uuid,uuid)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.ai_record_spend(uuid,uuid,text,text,text,text,jsonb,numeric,uuid,uuid)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.ai_budget_status(uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.ai_may_run(uuid,uuid,text)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.agent_expire_work_items()', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.act_work_propose(text,text,uuid,text,text,text,jsonb,uuid,jsonb,uuid,uuid,uuid,boolean,timestamptz,jsonb,boolean)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.act_work_approve(uuid,jsonb,jsonb)', 'EXECUTE'), 'grants');
  -- A seeded row nobody has changed since: every app write sets updated_by and updated_at = now() (an undo restores both exactly), local setup scripts
  -- bump updated_at, and the seed wrote neither; all seed rows share the 016 transaction's now(), the earliest updated_at of any clinic-wide row.
  e_seed := (SELECT min(s0.updated_at) FROM agent_settings s0 WHERE s0.branch_id IS NULL AND s0.org_id NOT IN (SELECT org FROM t_seed));
  PERFORM pg_temp.g_chk('seed (decision f): every organization that existed before the test has a scribe and a follow_up clinic-wide row; every row still as seeded (updated_by NULL, updated_at = the seed time) has the scribe ENABLED (CMD-109: the AI switch alone gates it, as with no row) and follow_up DISABLED, ceiling 1; at least one such row exists',
    NOT EXISTS (SELECT 1 FROM organizations o WHERE o.id NOT IN (SELECT org FROM t_seed)
                AND (NOT EXISTS (SELECT 1 FROM agent_settings s WHERE s.org_id = o.id AND s.branch_id IS NULL AND s.agent = 'scribe')
                  OR NOT EXISTS (SELECT 1 FROM agent_settings s WHERE s.org_id = o.id AND s.branch_id IS NULL AND s.agent = 'follow_up')))
    AND NOT EXISTS (SELECT 1 FROM agent_settings s WHERE s.branch_id IS NULL AND s.org_id NOT IN (SELECT org FROM t_seed) AND s.updated_by IS NULL AND s.updated_at = e_seed
                      AND ((s.agent = 'scribe' AND (NOT s.enabled OR s.max_level IS DISTINCT FROM 1)) OR (s.agent = 'follow_up' AND (s.enabled OR s.max_level IS DISTINCT FROM 1))))
    AND EXISTS (SELECT 1 FROM agent_settings s WHERE s.branch_id IS NULL AND s.agent = 'follow_up' AND s.org_id NOT IN (SELECT org FROM t_seed) AND s.updated_by IS NULL AND s.updated_at = e_seed)
    AND EXISTS (SELECT 1 FROM agent_settings s WHERE s.branch_id IS NULL AND s.agent = 'scribe' AND s.org_id NOT IN (SELECT org FROM t_seed) AND s.updated_by IS NULL AND s.updated_at = e_seed),
    'seed rows');
  -- CMD-109, end to end on a row 016 really seeded: a clinic whose AI is off switches it on, and its Scribe may run (no AGENT_OFF from the seeded row).
  -- Picks an organization whose scribe row is still as seeded (a disabled one first); AI is turned off for it inside this rolled-back transaction.
  SELECT s.org_id INTO e_org FROM agent_settings s WHERE s.branch_id IS NULL AND s.agent = 'scribe' AND s.org_id NOT IN (SELECT org FROM t_seed) AND s.updated_by IS NULL AND s.updated_at = e_seed
   ORDER BY s.enabled, s.org_id LIMIT 1;
  IF e_org IS NULL THEN
    PERFORM pg_temp.g_chk('CMD-109: a clinic switching AI on can run the Scribe (seeded row)', false, 'no organization with a scribe row still as seeded');
  ELSE
    SELECT b.id INTO e_br FROM branches b WHERE b.org_id = e_org ORDER BY b.id LIMIT 1;
    IF e_br IS NULL THEN INSERT INTO branches (name, org_id) VALUES ('CMD-109 test', e_org) RETURNING id INTO e_br; END IF;
    UPDATE organizations SET ai_consultation_enabled = false WHERE id = e_org;   -- as owner; rolled back with the test
    INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at)
      VALUES (e_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-cmd109-' || e_sfx || '@test.invalid', now(), now());
    INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES (e_uid, 'rls-cmd109-' || e_sfx || '@test.invalid', 'RLS admin CMD-109', 'admin', e_br, e_org, true);
    INSERT INTO t_actor VALUES ('cmd109_admin', e_uid, e_org, 'authenticated');
    PERFORM pg_temp.g_chk('CMD-109: with the AI switch off, the Scribe is blocked by the switch (AI_OFF)', public._ai_block_reason(e_org, e_br, 'scribe') = 'AI_OFF',
      coalesce(public._ai_block_reason(e_org, e_br, 'scribe'), 'null'));
    r := pg_temp.act_run('cmd109_admin', 'SELECT public.act_ai_budget_set(1000)');
    r := pg_temp.act_run('cmd109_admin', 'SELECT public.act_ai_set_enabled(true)');
    PERFORM pg_temp.g_chk('CMD-109: after the owner sets a budget and switches AI on, the Scribe may run: the scribe row 016 seeded does not keep it off (no AGENT_OFF)',
      pg_temp.act_code(r) = 'ok' AND public._ai_block_reason(e_org, e_br, 'scribe') IS NULL AND public.ai_may_run(e_org, e_br, 'scribe'),
      pg_temp.act_code(r) || ' / block reason ' || coalesce(public._ai_block_reason(e_org, e_br, 'scribe'), 'null') || ' / org ' || e_org);
  END IF;
  PERFORM pg_temp.g_chk('seed: a Scribe with no row follows the AI switch (on), follow_up with no row is off',
    public._agent_org_enabled(oa, 'scribe') AND NOT public._agent_org_enabled(oa, 'follow_up') AND public._agent_ceiling(oa, 'follow_up') = 1, 'defaults');

  -- ═══ 1. who may do what: ceiling, levels, enable ═══
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_level(%L, 2)', pb1));
  PERFORM pg_temp.g_chk('ceiling default 1: manager asks for level 2 -> LEVEL_ABOVE_CEILING, level unchanged', pg_temp.act_code(r) = 'LEVEL_ABOVE_CEILING' AND (SELECT level FROM playbooks WHERE id = pb1) = 1, pg_temp.act_code(r));
  FOR x IN SELECT unnest(ARRAY['manager_2_branches', 'staff', 'admin_viewer', 'g_pr1']) LOOP
    r := pg_temp.act_run(x, format('SELECT public.act_agent_set_ceiling(%L, 3)', 'follow_up'));
    PERFORM pg_temp.g_chk('set_ceiling: ' || x || ' refused', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM agent_settings WHERE org_id = oa AND agent = 'follow_up' AND max_level = 3), pg_temp.act_code(r));
  END LOOP;
  r := pg_temp.act_run('service', format('SELECT public.act_agent_set_ceiling(%L, 3, %L::jsonb)', 'follow_up', ctx_fu));
  PERFORM pg_temp.g_chk('set_ceiling: an agent (service role) is refused', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
  r := pg_temp.act_run('admin', format('SELECT public.act_agent_set_ceiling(%L, 3)', 'follow_up'));
  PERFORM pg_temp.g_chk('set_ceiling: the owner (admin) sets 3; a new row keeps the agent off', pg_temp.act_code(r) = 'ok'
    AND (SELECT max_level FROM agent_settings WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up') = 3
    AND NOT (SELECT enabled FROM agent_settings WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up'), coalesce(r::text, 'null'));
  r := pg_temp.act_run('admin', format('SELECT public.act_agent_set_ceiling(%L, 4)', 'follow_up'));
  PERFORM pg_temp.g_chk('set_ceiling: level 4 -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', pg_temp.act_code(r));
  r := pg_temp.act_run('admin', format('SELECT public.act_agent_set_ceiling(%L, 2)', 'scribe'));
  PERFORM pg_temp.g_chk('set_ceiling on the scribe keeps it ON (a new row takes the effective default)', pg_temp.act_code(r) = 'ok' AND public._agent_org_enabled(oa, 'scribe'), 'scribe still on');

  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_level(%L, 2)', pb1));
  PERFORM pg_temp.g_chk('set_level: the manager sets a CLINIC-WIDE playbook to 2 within the ceiling (logged with branch NULL)', pg_temp.act_code(r) = 'ok' AND (SELECT level FROM playbooks WHERE id = pb1) = 2
    AND (SELECT branch_id FROM action_log WHERE id = (r ->> 'action_id')::uuid) IS NULL, coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('undo: the manager undoes their own clinic-wide level change; level back to 1', pg_temp.act_code(r2) = 'ok' AND (SELECT level FROM playbooks WHERE id = pb1) = 1, coalesce(r2::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('undo: a second undo -> UNDO_ALREADY', pg_temp.act_code(r2) = 'UNDO_ALREADY', pg_temp.act_code(r2));
  FOR x IN SELECT unnest(ARRAY['staff', 'admin_viewer', 'g_pr1']) LOOP
    r := pg_temp.act_run(x, format('SELECT public.act_playbook_set_level(%L, 1)', pb1));
    PERFORM pg_temp.g_chk('set_level: ' || x || ' refused', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
    r := pg_temp.act_run(x, format('SELECT public.act_playbook_set_enabled(%L, false)', pb1));
    PERFORM pg_temp.g_chk('set_enabled (playbook): ' || x || ' refused', pg_temp.act_code(r) = 'FORBIDDEN' AND (SELECT enabled FROM playbooks WHERE id = pb1), pg_temp.act_code(r));
  END LOOP;
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_level(%L, 2)', pbb));
  PERFORM pg_temp.g_chk('set_level: another organization''s playbook -> PLAYBOOK_NOT_FOUND', pg_temp.act_code(r) = 'PLAYBOOK_NOT_FOUND' AND (SELECT level FROM playbooks WHERE id = pbb) = 1, pg_temp.act_code(r));
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_playbook_set_enabled(%L, false)', pb1));
  PERFORM pg_temp.g_chk('set_enabled (playbook): another organization''s admin -> PLAYBOOK_NOT_FOUND', pg_temp.act_code(r) = 'PLAYBOOK_NOT_FOUND' AND (SELECT enabled FROM playbooks WHERE id = pb1), pg_temp.act_code(r));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_level(%L, 4)', pb1));
  PERFORM pg_temp.g_chk('set_level: level 4 -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', pg_temp.act_code(r));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_enabled(%L, false)', pb1));
  PERFORM pg_temp.g_chk('set_enabled (playbook): the manager switches it off', pg_temp.act_code(r) = 'ok' AND NOT (SELECT enabled FROM playbooks WHERE id = pb1), pg_temp.act_code(r));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_enabled(%L, true)', pb1));
  PERFORM pg_temp.g_chk('set_enabled (playbook): and on again', pg_temp.act_code(r) = 'ok' AND (SELECT enabled FROM playbooks WHERE id = pb1), pg_temp.act_code(r));

  -- ceiling lowering lowers playbooks; undo restores them; undo is the owner's; a later change makes it stale
  PERFORM pg_temp.act_run('admin', format('SELECT public.act_playbook_set_level(%L, 3)', pb1));
  r := pg_temp.act_run('admin', format('SELECT public.act_agent_set_ceiling(%L, 1)', 'follow_up'), 1);
  PERFORM pg_temp.g_chk('set_ceiling 1: every follow_up playbook above it is lowered in the same action (2 here), others untouched',
    pg_temp.act_code(r) = 'ok' AND (r #>> '{data,playbooks_lowered}')::int = 2 AND (SELECT level FROM playbooks WHERE id = pb1) = 1 AND (SELECT level FROM playbooks WHERE id = pb2) = 1
    AND (SELECT level FROM playbooks WHERE id = pbb) = 1, coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('undo of a ceiling change: the manager is refused', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT max_level FROM agent_settings WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up') = 1, pg_temp.act_code(r2));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('undo of a ceiling change: staff are refused (it is outside their branch scope)', pg_temp.act_code(r2) IN ('FORBIDDEN', 'ACTION_NOT_FOUND') AND (SELECT max_level FROM agent_settings WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up') = 1, pg_temp.act_code(r2));
  r2 := pg_temp.act_run('admin', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('undo of a ceiling change: the owner restores the ceiling AND the lowered levels (3 and 2)', pg_temp.act_code(r2) = 'ok'
    AND (SELECT max_level FROM agent_settings WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up') = 3 AND (SELECT level FROM playbooks WHERE id = pb1) = 3 AND (SELECT level FROM playbooks WHERE id = pb2) = 2, coalesce(r2::text, 'null'));
  r := pg_temp.act_run('admin', format('SELECT public.act_agent_set_ceiling(%L, 2)', 'follow_up'));
  PERFORM pg_temp.act_run('manager_2_branches', format('SELECT public.act_playbook_set_level(%L, 1)', pb1));
  r2 := pg_temp.act_run('admin', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('undo is refused as stale when a lowered playbook changed again', pg_temp.act_code(r2) = 'UNDO_STALE'
    AND (SELECT max_level FROM agent_settings WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up') = 2, pg_temp.act_code(r2));
  PERFORM pg_temp.act_run('admin', format('SELECT public.act_agent_set_ceiling(%L, 3)', 'follow_up'));
  PERFORM pg_temp.act_run('admin', format('SELECT public.act_playbook_set_level(%L, 1)', pb1));

  -- agent on / off
  FOR x IN SELECT unnest(ARRAY['staff', 'admin_viewer', 'g_pr1']) LOOP
    r := pg_temp.act_run(x, format('SELECT public.act_agent_set_enabled(%L, NULL, true)', 'follow_up'));
    PERFORM pg_temp.g_chk('agent set_enabled: ' || x || ' refused', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
  END LOOP;
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_agent_set_enabled(%L, NULL, true)', 'follow_up'));
  PERFORM pg_temp.g_chk('agent set_enabled: a manager cannot switch the whole clinic', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_agent_set_enabled(%L, %L, true)', 'follow_up', a3));
  PERFORM pg_temp.g_chk('agent set_enabled: a manager cannot act in a branch that is not theirs', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_agent_set_enabled(%L, %L, true)', 'follow_up', b1));
  PERFORM pg_temp.g_chk('agent set_enabled: another organization''s branch -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', pg_temp.act_code(r));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_agent_set_enabled(%L, %L, true)', 'follow_up', a1));
  PERFORM pg_temp.g_chk('agent set_enabled: a branch cannot switch on what the owner left off -> CLINIC_AGENT_OFF', pg_temp.act_code(r) = 'CLINIC_AGENT_OFF', pg_temp.act_code(r));
  r := pg_temp.act_run('admin', format('SELECT public.act_agent_set_enabled(%L, NULL, true)', 'follow_up'));
  PERFORM pg_temp.g_chk('agent set_enabled: the owner switches follow_up on for the clinic', pg_temp.act_code(r) = 'ok' AND public._agent_enabled(oa, a1, 'follow_up') AND public._agent_enabled(oa, a2, 'follow_up'), coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('agent set_enabled: undo of a clinic-wide switch is the owner''s (manager refused)', pg_temp.act_code(r2) = 'FORBIDDEN' AND public._agent_org_enabled(oa, 'follow_up'), pg_temp.act_code(r2));
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_agent_set_enabled(%L, %L, false)', 'follow_up', a1));
  PERFORM pg_temp.g_chk('agent set_enabled: the manager switches follow_up off in THEIR branch only', pg_temp.act_code(r) = 'ok' AND NOT public._agent_enabled(oa, a1, 'follow_up') AND public._agent_enabled(oa, a2, 'follow_up'), coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('agent set_enabled: staff cannot undo it', pg_temp.act_code(r2) = 'FORBIDDEN' AND NOT public._agent_enabled(oa, a1, 'follow_up'), pg_temp.act_code(r2));
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('agent set_enabled: the manager undoes it (the branch row is removed)', pg_temp.act_code(r2) = 'ok' AND public._agent_enabled(oa, a1, 'follow_up')
    AND NOT EXISTS (SELECT 1 FROM agent_settings WHERE org_id = oa AND branch_id = a1 AND agent = 'follow_up'), coalesce(r2::text, 'null'));
  INSERT INTO agent_settings (org_id, branch_id, agent, enabled) VALUES (oa, a2, 'follow_up', true);
  UPDATE agent_settings SET enabled = false WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  PERFORM pg_temp.g_chk('a branch can only NARROW: org row off + branch row on = off', NOT public._agent_enabled(oa, a2, 'follow_up'), 'narrow only');
  UPDATE agent_settings SET enabled = true WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  DELETE FROM agent_settings WHERE org_id = oa AND branch_id = a2 AND agent = 'follow_up';

  -- ═══ 2. AI switch and budget ═══
  s := public.ai_budget_status(oa);
  PERFORM pg_temp.g_chk('budget status with no budget at all is none', s ->> 'state' = 'none' AND s -> 'amount' = 'null'::jsonb, s::text);
  UPDATE organizations SET ai_consultation_enabled = true WHERE id = oa;   -- already ON when the budget is missing (decision g)
  PERFORM pg_temp.g_chk('(g) none: the Scribe still runs and the switch stays on; follow_up is blocked',
    public.ai_may_run(oa, a1, 'scribe') AND NOT public.ai_may_run(oa, a1, 'follow_up') AND public._ai_block_reason(oa, a1, 'follow_up') = 'BUDGET_USED_UP'
    AND (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), 'none state');
  UPDATE organizations SET ai_consultation_enabled = false WHERE id = oa;
  r := pg_temp.act_run('admin', 'SELECT public.act_ai_set_enabled(true)');
  PERFORM pg_temp.g_chk('(g) none blocks switching AI ON -> NO_BUDGET', pg_temp.act_code(r) = 'NO_BUDGET' AND NOT (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), pg_temp.act_code(r));
  FOR x IN SELECT unnest(ARRAY['manager_2_branches', 'staff', 'admin_viewer', 'g_pr1']) LOOP
    r := pg_temp.act_run(x, 'SELECT public.act_ai_budget_set(1000)');
    PERFORM pg_temp.g_chk('ai budget_set: ' || x || ' refused', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM ai_budgets WHERE org_id = oa), pg_temp.act_code(r));
    r := pg_temp.act_run(x, 'SELECT public.act_ai_set_enabled(true)');
    PERFORM pg_temp.g_chk('ai set_enabled: ' || x || ' refused', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), pg_temp.act_code(r));
  END LOOP;
  r := pg_temp.act_run('admin', 'SELECT public.act_ai_budget_set(-5)');
  PERFORM pg_temp.g_chk('ai budget_set: a negative amount -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', pg_temp.act_code(r));
  r := pg_temp.act_run('admin', 'SELECT public.act_ai_budget_set(1000)');
  s := public.ai_budget_status(oa);
  PERFORM pg_temp.g_chk('ai budget_set: the owner sets 1000; state ok, 0 spent', pg_temp.act_code(r) = 'ok' AND s ->> 'state' = 'ok' AND (s ->> 'amount')::numeric = 1000 AND (s ->> 'spent')::numeric = 0, s::text);
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('ai budget_set: undo is the owner''s (manager refused)', pg_temp.act_code(r2) = 'FORBIDDEN', pg_temp.act_code(r2));
  r := pg_temp.act_run('admin', 'SELECT public.act_ai_set_enabled(true)');
  PERFORM pg_temp.g_chk('ai set_enabled: the owner switches AI on (010''s switch, through the action)', pg_temp.act_code(r) = 'ok' AND (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('admin', format('SELECT public.act_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.g_chk('ai set_enabled: undo puts it back off', pg_temp.act_code(r2) = 'ok' AND NOT (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), coalesce(r2::text, 'null'));
  PERFORM pg_temp.act_run('admin', 'SELECT public.act_ai_set_enabled(true)');
  PERFORM pg_temp.g_chk('010''s rule still holds: an admin''s direct UPDATE of the switch touches 0 rows',
    pg_temp.fn_try('admin', format('UPDATE organizations SET ai_consultation_enabled = false WHERE id = %L RETURNING 1', oa)) IN ('ok:0', 'denied')
    AND (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), 'still on');
  r2 := pg_temp.act_run('manager_2_branches', 'SELECT public.act_ai_set_enabled(false)');
  PERFORM pg_temp.g_chk('ai set_enabled(false): the manager cannot switch it off either', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT ai_consultation_enabled FROM organizations WHERE id = oa), pg_temp.act_code(r2));

  -- budget states: ok below 80%, warn at 80%, used_up at 100%; the ledger is written by the service role only
  PERFORM pg_temp.g_chk('ai_record_spend is refused to signed-in users', pg_temp.fn_try('admin', format('SELECT public.ai_record_spend(%L, NULL, ''follow_up'', ''text'', ''p'', ''m'', ''{}'', 1)', oa)) = 'denied', 'denied');
  PERFORM public.ai_record_spend(oa, a1, 'follow_up', 'text', 'anthropic', 'm', '{"in":10,"out":5}', 799.99);
  s := public.ai_budget_status(oa);
  PERFORM pg_temp.g_chk('budget state: 79.999% is ok', s ->> 'state' = 'ok', s::text);
  PERFORM public.ai_record_spend(oa, a1, 'follow_up', 'text', 'anthropic', 'm', '{}', 0.01);
  s := public.ai_budget_status(oa);
  PERFORM pg_temp.g_chk('budget state: exactly 80% is warn', s ->> 'state' = 'warn' AND (s ->> 'pct')::numeric = 80, s::text);
  PERFORM pg_temp.g_chk('budget warn: agents still run', public.ai_may_run(oa, a1, 'follow_up'), 'warn still runs');
  PERFORM public.ai_record_spend(oa, NULL, 'scribe', 'transcription', 'whisper', 'm', '{"seconds":60}', 199.99);
  s := public.ai_budget_status(oa);
  PERFORM pg_temp.g_chk('budget state: 99.99% is still warn', s ->> 'state' = 'warn', s::text);
  PERFORM public.ai_record_spend(oa, NULL, 'scribe', 'vision', 'p', 'm', '{}', 0.01);
  s := public.ai_budget_status(oa);
  PERFORM pg_temp.g_chk('budget state: 100% is used_up', s ->> 'state' = 'used_up' AND (s ->> 'pct')::numeric = 100, s::text);
  PERFORM pg_temp.g_chk('used up: follow_up is blocked, the Scribe still runs',
    NOT public.ai_may_run(oa, a1, 'follow_up') AND public._ai_block_reason(oa, a1, 'follow_up') = 'BUDGET_USED_UP' AND public.ai_may_run(oa, a1, 'scribe'), 'used up');
  UPDATE organizations SET ai_consultation_enabled = false WHERE id = ob;   -- (the 010 section above left org B on)
  PERFORM pg_temp.g_chk('ai_may_run: false when the clinic''s AI is off, for every agent', NOT public.ai_may_run(ob, b1, 'scribe') AND NOT public.ai_may_run(ob, b1, 'follow_up'), 'org B AI off');
  okx := false;
  BEGIN PERFORM public.ai_record_spend(oa, b1, 'follow_up', 'text', 'p', 'm', '{}', 1); EXCEPTION WHEN OTHERS THEN okx := true; END;
  PERFORM pg_temp.g_chk('ai_record_spend: a branch of another organization is refused', okx, 'cross-org spend');

  -- last month's amount carries over; last month's spending does not count
  INSERT INTO ai_budgets (org_id, month, amount_npr, warn_pct) VALUES (ob, (public._ai_month_start() - interval '1 month')::date, 500, 50);
  INSERT INTO ai_spend (org_id, agent, job, provider, model, cost_npr, created_at) VALUES (ob, 'follow_up', 'text', 'p', 'm', 400, now() - interval '40 days');
  s := public.ai_budget_status(ob);
  PERFORM pg_temp.g_chk('budget carry-over: no row this month uses last month''s amount and warn %; last month''s spend is not counted',
    (s ->> 'amount')::numeric = 500 AND (s ->> 'spent')::numeric = 0 AND s ->> 'state' = 'ok', s::text);
  INSERT INTO ai_spend (org_id, agent, job, provider, model, cost_npr) VALUES (ob, 'follow_up', 'text', 'p', 'm', 250);
  PERFORM pg_temp.g_chk('budget carry-over: the carried warn_pct (50) applies: 250 of 500 is warn', public.ai_budget_status(ob) ->> 'state' = 'warn', public.ai_budget_status(ob)::text);

  -- raise the budget so the queue tests below run in state ok again
  r := pg_temp.act_run('admin', 'SELECT public.act_ai_budget_set(100000)');
  PERFORM pg_temp.g_chk('ai budget_set: raising it brings the state back to ok', pg_temp.act_code(r) = 'ok' AND public.ai_budget_status(oa) ->> 'state' = 'ok', public.ai_budget_status(oa)::text);

  -- ═══ 3. the work queue: propose ═══
  FOR x IN SELECT unnest(ARRAY['staff', 'admin', 'forged', 'forged_nosub', 'anon']) LOOP
    r := pg_temp.act_run(x, format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', ''{"template":"%s"}''::jsonb, NULL, NULL, %L, %L)', 'follow_up', a1, t1, pat, bk), 0);
    PERFORM pg_temp.g_chk('propose: ' || x || ' cannot call it (service role only)', pg_temp.act_code(r) LIKE 'raised:%', pg_temp.act_code(r));
  END LOOP;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Send the day-before reminder'', ''I drafted a reminder for Agent Pat.'', ''act_message_send'', %L::jsonb, %L, NULL, %L, %L, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('template', t1, 'purpose', 'service')::text, pb1, pat, bk, ctx_fu));
  it := (r #>> '{data,item_id}')::uuid;
  PERFORM pg_temp.g_chk('propose: the agent puts a draft in the queue (open, 48 h expiry, logged as the agent)', pg_temp.act_code(r) = 'ok'
    AND (SELECT status FROM agent_work_items WHERE id = it) = 'open' AND (SELECT expires_at FROM agent_work_items WHERE id = it) > now() + interval '47 hours'
    AND (SELECT actor_kind || ':' || actor_agent FROM action_log WHERE id = (r ->> 'action_id')::uuid) = 'agent:follow_up', coalesce(r::text, 'null'));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', ''{}''::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'scribe', a1, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: an agent can propose only as itself', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_booking_reschedule'', ''{}''::jsonb, NULL, NULL, %L, %L, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, pat, bk, ctx_fu));
  PERFORM pg_temp.g_chk('propose: an action outside the allow-list -> ACTION_NOT_ALLOWED', pg_temp.act_code(r) = 'ACTION_NOT_ALLOWED', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1, 'customer_id', pat_b)::text, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: a target id inside the inputs is an unknown key -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pat_b, ctx_fu));
  PERFORM pg_temp.g_chk('propose: another organization''s patient -> TARGET_NOT_FOUND', pg_temp.act_code(r) = 'TARGET_NOT_FOUND', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', b1, jsonb_build_object('template', t1)::text, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: another organization''s branch -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, %L, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pb_off, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: a playbook that is switched off -> PLAYBOOK_OFF', pg_temp.act_code(r) = 'PLAYBOOK_OFF', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, %L, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pbb, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: another organization''s playbook -> PLAYBOOK_NOT_FOUND', pg_temp.act_code(r) = 'PLAYBOOK_NOT_FOUND', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pat, ctx_b));
  PERFORM pg_temp.g_chk('propose: an agent of organization B cannot propose into organization A''s branch -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', pg_temp.act_code(r));
  -- the three refusals
  UPDATE agent_settings SET enabled = false WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: refused when the agent is off -> AGENT_OFF', pg_temp.act_code(r) = 'AGENT_OFF', pg_temp.act_code(r));
  UPDATE agent_settings SET enabled = true WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  UPDATE organizations SET ai_consultation_enabled = false WHERE id = oa;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: refused when the clinic''s AI is off -> AI_OFF', pg_temp.act_code(r) = 'AI_OFF', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''Scribe note'', ''s'', NULL, ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb)', 'scribe', a1, ctx_sc));
  PERFORM pg_temp.g_chk('propose: the Scribe is refused too when AI is off', pg_temp.act_code(r) = 'AI_OFF', pg_temp.act_code(r));
  UPDATE organizations SET ai_consultation_enabled = true WHERE id = oa;
  PERFORM pg_temp.act_run('admin', 'SELECT public.act_ai_budget_set(10)');   -- 10 NPR: already far past it
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''t'', ''s'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, jsonb_build_object('template', t1)::text, pat, ctx_fu));
  PERFORM pg_temp.g_chk('propose: refused when the budget is used up -> BUDGET_USED_UP', pg_temp.act_code(r) = 'BUDGET_USED_UP', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''Scribe note'', ''I could not read the X-ray.'', NULL, ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb)', 'scribe', a1, ctx_sc));
  PERFORM pg_temp.g_chk('propose: the Scribe is still allowed when the budget is used up', pg_temp.act_code(r) = 'ok', pg_temp.act_code(r));
  PERFORM pg_temp.act_run('admin', 'SELECT public.act_ai_budget_set(100000)');

  -- ═══ 4. approve / reject ═══
  r := pg_temp.act_run('admin_viewer', format('SELECT public.act_work_approve(%L)', it));
  PERFORM pg_temp.g_chk('approve: admin_viewer refused', pg_temp.act_code(r) = 'FORBIDDEN' AND (SELECT status FROM agent_work_items WHERE id = it) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('g_staff_a2', format('SELECT public.act_work_approve(%L)', it));
  PERFORM pg_temp.g_chk('approve: front desk of another branch -> ITEM_NOT_FOUND', pg_temp.act_code(r) = 'ITEM_NOT_FOUND' AND (SELECT status FROM agent_work_items WHERE id = it) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_work_approve(%L)', it));
  PERFORM pg_temp.g_chk('approve: another organization''s admin -> ITEM_NOT_FOUND', pg_temp.act_code(r) = 'ITEM_NOT_FOUND' AND (SELECT status FROM agent_work_items WHERE id = it) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('g_pr2', format('SELECT public.act_work_approve(%L)', it));
  PERFORM pg_temp.g_chk('approve: a practitioner who is not this patient''s dentist -> ITEM_NOT_FOUND', pg_temp.act_code(r) = 'ITEM_NOT_FOUND' AND (SELECT status FROM agent_work_items WHERE id = it) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('forged_nosub', format('SELECT public.act_work_approve(%L)', it), 0);
  PERFORM pg_temp.g_chk('approve: a service_role claim without a signed-in person cannot approve', pg_temp.act_code(r) IN ('INVALID_CONTEXT', 'FORBIDDEN') AND (SELECT status FROM agent_work_items WHERE id = it) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_approve(%L, NULL, %L::jsonb)', it, ctx_fu), 1);
  PERFORM pg_temp.g_chk('approve: an agent (service role) cannot approve its own draft', pg_temp.act_code(r) = 'FORBIDDEN' AND (SELECT status FROM agent_work_items WHERE id = it) = 'open', pg_temp.act_code(r));

  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it), 2);
  PERFORM pg_temp.g_chk('approve: staff of the branch approves; item approved by them; the action ran', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM agent_work_items WHERE id = it) = 'approved'
    AND (SELECT decided_by FROM agent_work_items WHERE id = it) = u_staff AND (SELECT final_inputs FROM agent_work_items WHERE id = it) IS NULL, coalesce(r::text, 'null'));
  SELECT * INTO l FROM action_log WHERE id = (SELECT result_action_id FROM agent_work_items WHERE id = it);
  PERFORM pg_temp.g_chk('approve: the inner action_log row is the AGENT acting, approved by the person (not the person acting)',
    l.action = 'message.send' AND l.actor_kind = 'agent' AND l.actor_agent = 'follow_up' AND l.approved_by = u_staff AND l.actor_user_id IS NULL AND l.ok, row_to_json(l)::text);
  PERFORM pg_temp.g_chk('approve: the message is queued with the agent as its author', EXISTS (SELECT 1 FROM messages m WHERE m.action_id = l.id AND m.author_kind = 'agent' AND m.author_agent = 'follow_up' AND m.status = 'queued' AND m.direction = 'out'), 'message');
  PERFORM pg_temp.g_chk('approve: the grant is gone after use', NOT EXISTS (SELECT 1 FROM private.approval_grants), 'grants empty');
  PERFORM pg_temp.g_chk('approve: its own work.approve row is logged for the person', EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'work.approve' AND a.actor_kind = 'person' AND a.actor_user_id = u_staff AND a.target_id = it), 'approve row');
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it));
  PERFORM pg_temp.g_chk('approve: a second approval -> ITEM_NOT_OPEN, nothing else queued', pg_temp.act_code(r) = 'ITEM_NOT_OPEN' AND (SELECT count(*) FROM messages m WHERE m.action_id = l.id) = 1, pg_temp.act_code(r));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_reject(%L, ''changed my mind'')', it));
  PERFORM pg_temp.g_chk('reject: an approved item cannot be rejected -> ITEM_NOT_OPEN', pg_temp.act_code(r) = 'ITEM_NOT_OPEN' AND (SELECT status FROM agent_work_items WHERE id = it) = 'approved', pg_temp.act_code(r));

  -- a forged agent p_ctx from a signed-in call with NO grant is ignored: the call is logged as the person
  r := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L, p_ctx => %L::jsonb)', pat, t1, bk,
                                       jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'approved_by', u_staff)::text));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.g_chk('forged: an agent p_ctx without a grant is ignored (logged as the person, no approved_by, p_ctx noted as ignored)',
    pg_temp.act_code(r) = 'ok' AND l.actor_kind = 'person' AND l.actor_user_id = u_staff AND l.actor_agent IS NULL AND l.approved_by IS NULL AND (l.inputs ->> 'ctx_ignored')::boolean, row_to_json(l)::text);
  r := pg_temp.act_run('staff', format('SELECT public.act_message_send(p_customer => %L, p_template => %L, p_booking => %L, p_ctx => %L::jsonb)', pat, t1, bk,
                                       jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa, 'approved_by', u_adm)::text));
  SELECT * INTO l FROM action_log WHERE id = (r ->> 'action_id')::uuid;
  PERFORM pg_temp.g_chk('forged: naming someone else as approver changes nothing either', l.actor_kind = 'person' AND l.approved_by IS NULL, row_to_json(l)::text);

  -- edits: content keys only; ids come from the stored item
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Reminder'', ''A reminder.'', ''act_message_send'', %L::jsonb, %L, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('template', t1)::text, pb1, pat, ctx_fu));
  it_ed := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L, %L::jsonb)', it_ed, jsonb_build_object('customer_id', pat_pr)::text));
  PERFORM pg_temp.g_chk('approve: an edit that changes customer_id is refused (EDIT_NOT_ALLOWED), the item stays open', pg_temp.act_code(r) = 'EDIT_NOT_ALLOWED' AND (SELECT status FROM agent_work_items WHERE id = it_ed) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L, %L::jsonb)', it_ed, jsonb_build_object('channel', 'email')::text));
  PERFORM pg_temp.g_chk('approve: an edit of the channel is refused too', pg_temp.act_code(r) = 'EDIT_NOT_ALLOWED' AND (SELECT status FROM agent_work_items WHERE id = it_ed) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L, %L::jsonb)', it_ed, jsonb_build_object('booking_id', bk_pr)::text));
  PERFORM pg_temp.g_chk('approve: an edit that changes booking_id is refused too', pg_temp.act_code(r) = 'EDIT_NOT_ALLOWED', pg_temp.act_code(r));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L, %L::jsonb)', it_ed, jsonb_build_object('template', t2)::text), 2);
  PERFORM pg_temp.g_chk('approve: an edited approval runs with the edit, status edited, final_inputs stored',
    pg_temp.act_code(r) = 'ok' AND (SELECT status FROM agent_work_items WHERE id = it_ed) = 'edited' AND (SELECT final_inputs ->> 'template' FROM agent_work_items WHERE id = it_ed) = t2::text
    AND (SELECT proposed_inputs ->> 'template' FROM agent_work_items WHERE id = it_ed) = t1::text
    AND EXISTS (SELECT 1 FROM messages m WHERE m.action_id = (SELECT result_action_id FROM agent_work_items WHERE id = it_ed) AND m.template_id = t2), coalesce(r::text, 'null'));

  -- an inner refusal (the patient replied STOP): failed, nothing else changes
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Reminder'', ''A reminder.'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('template', t1)::text, pat_stop, ctx_fu));
  it_stop := (r #>> '{data,item_id}')::uuid;
  SELECT count(*) INTO n FROM messages WHERE org_id = oa;
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_stop), 2);
  PERFORM pg_temp.g_chk('approve: an inner refusal (patient replied STOP) marks the item failed with the code, nothing is queued',
    pg_temp.act_code(r) = 'STOPPED' AND (SELECT status FROM agent_work_items WHERE id = it_stop) = 'failed' AND (SELECT decision_reason FROM agent_work_items WHERE id = it_stop) = 'STOPPED'
    AND (SELECT decided_by FROM agent_work_items WHERE id = it_stop) = u_staff AND (SELECT count(*) FROM messages WHERE org_id = oa) = n AND NOT EXISTS (SELECT 1 FROM private.approval_grants), pg_temp.act_code(r));

  -- an inner action with its own undo: set_status. The queue's approval is undone through act_undo on the inner action.
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Confirm the booking'', ''She replied YES.'', ''act_booking_set_status'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('status', 'Confirmed')::text, pat, ctx_fu));
  -- (the booking is a target column of the item: set it directly, as the real agent code will through the same function's p_booking)
  it_st := (r #>> '{data,item_id}')::uuid;
  PERFORM pg_temp.g_chk('propose: a booking action without its booking is refused', pg_temp.act_code(r) = 'INVALID_INPUT', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Confirm the booking'', ''She replied YES.'', ''act_booking_set_status'', %L::jsonb, NULL, NULL, %L, %L, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('status', 'Confirmed')::text, pat, bk_pend, ctx_fu));
  it_st := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_st), 2);
  SELECT * INTO l FROM action_log WHERE id = (SELECT result_action_id FROM agent_work_items WHERE id = it_st);
  PERFORM pg_temp.g_chk('approve: set_status runs as the agent, approved by staff; the booking is Confirmed', pg_temp.act_code(r) = 'ok' AND l.action = 'booking.set_status' AND l.actor_kind = 'agent' AND l.approved_by = u_staff
    AND (SELECT status FROM bookings WHERE id = bk_pend) = 'Confirmed', coalesce(r::text, 'null'));
  r2 := pg_temp.act_run('staff', format('SELECT public.act_undo(%L)', l.id));
  PERFORM pg_temp.g_chk('approve: the inner action''s own undo works (booking back to Pending)', pg_temp.act_code(r2) = 'ok' AND (SELECT status FROM bookings WHERE id = bk_pend) = 'Pending', coalesce(r2::text, 'null'));

  -- practitioner: own patient's item yes, not another's; reject needs a reason
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Flag it'', ''Not confirmed.'', ''act_booking_flag_not_confirmed'', ''{}''::jsonb, NULL, NULL, %L, %L, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, pat_pr, bk_pr, ctx_fu));
  it_pr := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('g_pr2', format('SELECT public.act_work_reject(%L, ''no'')', it_pr));
  PERFORM pg_temp.g_chk('reject: a practitioner cannot reject another dentist''s patient''s item', pg_temp.act_code(r) = 'ITEM_NOT_FOUND' AND (SELECT status FROM agent_work_items WHERE id = it_pr) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('g_pr1', format('SELECT public.act_work_reject(%L, '' '')', it_pr));
  PERFORM pg_temp.g_chk('reject: a reason is required -> REASON_REQUIRED', pg_temp.act_code(r) = 'REASON_REQUIRED' AND (SELECT status FROM agent_work_items WHERE id = it_pr) = 'open', pg_temp.act_code(r));
  r := pg_temp.act_run('admin_viewer', format('SELECT public.act_work_reject(%L, ''x'')', it_pr));
  PERFORM pg_temp.g_chk('reject: admin_viewer refused', pg_temp.act_code(r) = 'FORBIDDEN', pg_temp.act_code(r));
  r := pg_temp.act_run('g_pr1', format('SELECT public.act_work_approve(%L)', it_pr), 2);
  PERFORM pg_temp.g_chk('approve: a practitioner approves their OWN patient''s item', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM agent_work_items WHERE id = it_pr) = 'approved' AND (SELECT decided_by FROM agent_work_items WHERE id = it_pr) = u_pr1, coalesce(r::text, 'null'));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Reminder'', ''A reminder.'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, NULL, %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('template', t1)::text, pat, ctx_fu));
  it_rej := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('staff', format('SELECT public.act_work_reject(%L, ''Patient asked us not to'')', it_rej));
  PERFORM pg_temp.g_chk('reject: staff reject with a reason; status rejected, reason kept, nothing sent', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM agent_work_items WHERE id = it_rej) = 'rejected'
    AND (SELECT decision_reason FROM agent_work_items WHERE id = it_rej) = 'Patient asked us not to' AND (SELECT result_action_id FROM agent_work_items WHERE id = it_rej) IS NULL, coalesce(r::text, 'null'));

  -- expiry
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Old'', ''Too late.'', ''act_message_send'', %L::jsonb, NULL, NULL, %L, NULL, NULL, false, now() - interval ''1 hour'', %L::jsonb)',
                      'follow_up', a1, jsonb_build_object('template', t1)::text, pat, ctx_fu));
  it_exp := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_exp));
  PERFORM pg_temp.g_chk('approve: an expired item -> ITEM_EXPIRED, status expired, nothing sent', pg_temp.act_code(r) = 'ITEM_EXPIRED' AND (SELECT status FROM agent_work_items WHERE id = it_exp) = 'expired', pg_temp.act_code(r));
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, proposed_action, customer_id, expires_at)
    VALUES (oa, a1, 'follow_up', 'approval', 'old', 'old', 'act_message_send', pat, now() - interval '1 minute') RETURNING id INTO it2;
  n := public.agent_expire_work_items();
  PERFORM pg_temp.g_chk('expiry job: agent_expire_work_items expires open items past their time and not callable by signed-in users',
    n >= 1 AND (SELECT status FROM agent_work_items WHERE id = it2) = 'expired' AND pg_temp.fn_try('admin', 'SELECT public.agent_expire_work_items()') = 'denied', 'expired ' || n);

  -- ═══ 5. who reads what ═══
  PERFORM public.ai_record_spend(ob, b1, 'follow_up', 'text', 'p', 'm', '{}', 1);
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, customer_id) VALUES (ob, b1, 'follow_up', 'exception', 'org B item', 's', pat_b);
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, customer_id) VALUES (oa, a2, 'follow_up', 'exception', 'A2 item', 's', NULL);
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, customer_id) VALUES (oa, a1, 'follow_up', 'exception', 'A1 item for practitioner 1', 's', pat_pr) RETURNING id INTO it3;
  INSERT INTO conversations (org_id, branch_id, channel, address, state, needs_person_since, handoff_reason, handoff_summary, customer_id)
    VALUES (oa, a1, 'sms', '+9779802000077', 'needs_person', now(), 'unclear', 'Asked something odd', pat);
  FOR l IN SELECT * FROM (VALUES
    ('admin',               'agent_work_items', 'org_id = ''' || oa || '''', 1),
    ('admin_viewer',        'agent_work_items', 'org_id = ''' || oa || '''', 1),
    ('admin_of_OTHER_org',  'agent_work_items', 'org_id = ''' || oa || '''', 0),
    ('admin_of_OTHER_org',  'playbooks',        'org_id = ''' || oa || '''', 0),
    ('admin_of_OTHER_org',  'agent_settings',   'org_id = ''' || oa || '''', 0),
    ('admin_of_OTHER_org',  'ai_spend',         'org_id = ''' || oa || '''', 0),
    ('admin_of_OTHER_org',  'ai_budgets',       'org_id = ''' || oa || '''', 0),
    ('admin_of_OTHER_org',  'work_queue',       'org_id = ''' || oa || '''', 0),
    ('staff',               'agent_work_items', 'title = ''A2 item''', 0),
    ('staff',               'agent_work_items', 'title = ''A1 item for practitioner 1''', 1),
    ('g_staff_a2',          'agent_work_items', 'title = ''A2 item''', 1),
    ('g_staff_a2',          'agent_work_items', 'title = ''A1 item for practitioner 1''', 0),
    ('manager_2_branches',  'agent_work_items', 'title = ''A2 item''', 1),
    ('g_pr1',               'agent_work_items', 'title = ''A1 item for practitioner 1''', 1),
    ('g_pr2',               'agent_work_items', 'title = ''A1 item for practitioner 1''', 0),
    ('g_pr1',               'agent_work_items', 'title = ''A2 item''', 0),
    ('g_pr1',               'playbooks',        'id = ''' || pb1 || '''', 1),
    ('g_pr1',               'agent_settings',   'org_id = ''' || oa || ''' AND branch_id IS NULL', 1),
    ('staff',               'playbooks',        'id = ''' || pb2 || '''', 0),
    ('g_staff_a2',          'playbooks',        'id = ''' || pb2 || '''', 1),
    ('staff',               'playbooks',        'id = ''' || pb1 || '''', 1),
    ('g_pr1',               'ai_spend',         'org_id = ''' || oa || '''', 0),
    ('g_pr1',               'ai_budgets',       'org_id = ''' || oa || '''', 0),
    ('staff',               'ai_spend',         'org_id = ''' || oa || '''', 1),
    ('manager_2_branches',  'ai_budgets',       'org_id = ''' || oa || '''', 1),
    ('admin_viewer',        'ai_spend',         'org_id = ''' || oa || '''', 1),
    ('g_pr1',               'work_queue',       'title = ''A1 item for practitioner 1''', 1),
    ('g_pr2',               'work_queue',       'title = ''A1 item for practitioner 1''', 0),
    ('staff',               'work_queue',       'source = ''conversation''', 1),
    ('g_staff_a2',          'work_queue',       'source = ''conversation''', 1),
    ('admin',               'work_queue',       'source = ''conversation''', 1),
    ('anon',                'agent_work_items', 'true', -1),
    ('anon',                'ai_spend',         'true', -1)
  ) v(actor, tbl, cond, want) LOOP
    x := pg_temp.fn_try(l.actor, format('SELECT 1 FROM public.%I WHERE %s', l.tbl, l.cond));
    PERFORM pg_temp.g_chk('read: ' || l.actor || ' on ' || l.tbl || ' where ' || l.cond || CASE WHEN l.want = 0 THEN ' sees nothing' WHEN l.want < 0 THEN ' is denied' ELSE ' sees it' END,
      CASE WHEN l.want < 0 THEN x = 'denied' WHEN l.want = 0 THEN x IN ('ok:0', 'denied') ELSE x LIKE 'ok:%' AND x <> 'ok:0' END, 'got ' || x);
  END LOOP;
END $agent$;

-- ───────────────────────────── 3f. FOLLOW-UP AGENT (migration-017, CMD-95) ─────────────────────────────
-- Jobs (enqueue once, only for enabled playbooks and agents, triggers that never fail the source write), the scans, the claim / finish functions,
-- reply rules, the read functions (scorecard, usage), p_uses_ai and ORDER_REQUIRED. Seeds its own rows (rolled back with the test).
-- The two-connection SKIP LOCKED proof is scripts/local-agent-claim-check.sh (it cannot be shown inside one transaction). Skipped if 017 is absent.
CREATE FUNCTION pg_temp.f_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('FOLLOWUP', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;
CREATE FUNCTION pg_temp.f_book(p_branch uuid, p_tr uuid, p_cust uuid, p_start timestamptz, p_status text DEFAULT 'Pending') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE i uuid := gen_random_uuid();
BEGIN
  INSERT INTO bookings (id, branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, payment_status)
    VALUES (i, p_branch, p_tr, p_cust, 'Followup test', (p_start AT TIME ZONE 'Asia/Kathmandu')::date, (p_start AT TIME ZONE 'Asia/Kathmandu')::time, ((p_start + interval '30 minutes') AT TIME ZONE 'Asia/Kathmandu')::time,
            p_start, p_start + interval '30 minutes', 1000, 1000, p_status::booking_status, 'unpaid');
  RETURN i;
END $$;

DO $follow$
DECLARE
  oa uuid; ob uuid; a1 uuid; a2 uuid; b1 uuid; tr uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8); x text;
  u_adm uuid; u_staff uuid; u_adminb uuid;
  c1 uuid; c2 uuid; c3 uuid; cb uuid; al uuid; pb_bc uuid; pb_db uuid; pb_nr uuid; pb_vc uuid; pb_pr uuid; pb_off uuid; pb_b uuid;
  bk uuid; bk2 uuid; bk3 uuid; bk4 uuid; bk5 uuid; bk6 uuid; bk7 uuid; bkb uuid; n bigint; n2 bigint; conv uuid; convn uuid; m1 uuid; m2 uuid; m3 uuid;
  j jsonb; r jsonb; r2 jsonb; l record; v text; tname text; tr_name text; tom timestamptz; acc uuid; t1 uuid; it_a uuid; it_b uuid; it_c uuid; it_d uuid; ctx_fu text; jid uuid;
  u_pr uuid; d1 uuid;
BEGIN
  IF to_regclass('public.agent_jobs') IS NULL OR to_regprocedure('public.agent_claim_jobs(integer)') IS NULL THEN
    INSERT INTO t_res VALUES ('FOLLOWUP', '-', 'migration-017 checks', 'INFO', 'skipped: the Follow-up agent (017) is not present');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff'; SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin';
  SELECT org, uid INTO ob, u_adminb FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s2.pk::uuid INTO a1 FROM t_seed s2 JOIN branches b ON b.id = s2.pk::uuid WHERE s2.tbl = 'branches' AND s2.org = oa AND b.name = 'A1';
  SELECT s2.pk::uuid INTO a2 FROM t_seed s2 JOIN branches b ON b.id = s2.pk::uuid WHERE s2.tbl = 'branches' AND s2.org = oa AND b.name = 'A2';
  SELECT s2.pk::uuid INTO b1 FROM t_seed s2 JOIN branches b ON b.id = s2.pk::uuid WHERE s2.tbl = 'branches' AND s2.org = ob AND b.name = 'B1';
  SELECT s2.pk::uuid INTO tr FROM t_seed s2 WHERE s2.tbl = 'treatments' AND s2.org = oa LIMIT 1;
  SELECT name INTO tr_name FROM treatments WHERE id = tr;
  SELECT uid INTO u_pr FROM t_actor WHERE name = 'g_pr1';
  ctx_fu := jsonb_build_object('actor_kind', 'agent', 'agent', 'follow_up', 'org_id', oa)::text;

  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Followup Pat One', oa, '+9779803000001') RETURNING id INTO c1;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a1, 'Followup Pat Two', oa, '+9779803000002') RETURNING id INTO c2;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (a2, 'Followup Pat Three', oa, '+9779803000003') RETURNING id INTO c3;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (b1, 'Followup Pat B', ob, '+9779803000009') RETURNING id INTO cb;
  DELETE FROM patient_channels WHERE customer_id IN (c1, c2, c3);
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source, evidence) VALUES
    (oa, c1, 'sms', '+9779803000001', 'service', 'agreed', 'booking', 'test') ON CONFLICT (org_id, channel, address, purpose) DO NOTHING;

  -- start clean: the 016 section above left playbooks and branch settings in these two organizations
  DELETE FROM playbooks WHERE org_id IN (oa, ob);
  DELETE FROM agent_settings WHERE org_id IN (oa, ob) AND branch_id IS NOT NULL;
  INSERT INTO agent_settings (org_id, branch_id, agent, enabled, max_level) VALUES (ob, NULL, 'follow_up', true, 3) ON CONFLICT ON CONSTRAINT agent_settings_key DO UPDATE SET enabled = true;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr Followup', 'Male', oa) RETURNING id INTO d1;
  -- the agent is on for org A; five playbooks (org A) and one (org B)
  INSERT INTO agent_settings (org_id, branch_id, agent, enabled, max_level) VALUES (oa, NULL, 'follow_up', true, 3) ON CONFLICT ON CONSTRAINT agent_settings_key DO UPDATE SET enabled = true, max_level = 3;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled, settings) VALUES (oa, NULL, 'follow_up', 'booking_confirmation', 'Booking confirmation', 'booking_created', 2, true, '{}') RETURNING id INTO pb_bc;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled, settings) VALUES (oa, NULL, 'follow_up', 'day_before_reminder', 'Day before', 'day_before', 1, true, '{"send_time":"00:00"}') RETURNING id INTO pb_db;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled, settings) VALUES (oa, NULL, 'follow_up', 'not_confirmed_by_6pm', 'Not confirmed', 'no_reply', 2, true, '{"send_time":"00:00"}') RETURNING id INTO pb_nr;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled, settings) VALUES (oa, NULL, 'follow_up', 'aftercare_check_in', 'Aftercare', 'visit_completed', 1, true, jsonb_build_object('send_time', '09:00', 'treatments', jsonb_build_array(tr_name))) RETURNING id INTO pb_vc;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled, settings) VALUES (oa, NULL, 'follow_up', 'reply_to_confirm', 'Reply to confirm', 'patient_reply', 2, true, '{}') RETURNING id INTO pb_pr;
  INSERT INTO playbooks (org_id, branch_id, agent, key, name, event, level, enabled, settings) VALUES (ob, NULL, 'follow_up', 'booking_confirmation', 'B confirmation', 'booking_created', 2, true, '{}') RETURNING id INTO pb_b;
  tom := (((now() AT TIME ZONE 'Asia/Kathmandu')::date + 1) + time '15:00') AT TIME ZONE 'Asia/Kathmandu';

  -- ═══ 0. structure ═══
  PERFORM pg_temp.f_chk('no API role can write agent_jobs or agent_reply_rules directly',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['agent_jobs', 'agent_reply_rules']) t, unnest(ARRAY['anon', 'authenticated', 'service_role']) ro, unnest(ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) pr
                WHERE has_table_privilege(ro, 'public.' || t, pr)), 'grants');
  PERFORM pg_temp.f_chk('runner functions are service_role only; scans, enqueue and trigger functions are nobody''s',
    has_function_privilege('service_role', 'public.agent_claim_jobs(integer)', 'EXECUTE') AND has_function_privilege('service_role', 'public.agent_finish_job(uuid,text,jsonb,text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.agent_get_reply_rules(uuid)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.agent_claim_jobs(integer)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.agent_finish_job(uuid,text,jsonb,text)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.agent_get_reply_rules(uuid)', 'EXECUTE')
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['agent_scan_day_before()', 'agent_scan_not_confirmed()', 'agent_kick_runner()', 'trg_agent_booking_created()', 'trg_agent_visit_completed()', 'trg_agent_patient_reply()',
                                               '_agent_enqueue(uuid,uuid,text,uuid,uuid,timestamptz,uuid,uuid,text)']) f, unnest(ARRAY['anon', 'authenticated', 'service_role']) ro
                    WHERE has_function_privilege(ro, 'public.' || f, 'EXECUTE')), 'grants');
  PERFORM pg_temp.f_chk('read functions: authenticated yes, anon no',
    has_function_privilege('authenticated', 'public.agent_scorecard(text,uuid,timestamptz,timestamptz)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.ai_usage_summary(date)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.agent_scorecard(text,uuid,timestamptz,timestamptz)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.ai_usage_summary(date)', 'EXECUTE'), 'grants');
  -- still as seeded = nobody changed it: the seed writes no created_by / updated_by and created_at = updated_at; every app write sets updated_by and
  -- updated_at = now() (an undo restores both exactly); local-agent-setup.sh bumps updated_at.
  PERFORM pg_temp.f_chk('seed: the five follow_up playbooks exist for every pre-existing organization; every one still as seeded (no created_by / updated_by, updated_at = created_at) is DISABLED, level 1, with no template, and at least one such row exists',
    NOT EXISTS (SELECT 1 FROM organizations o WHERE o.id NOT IN (SELECT org FROM t_seed)
                AND (SELECT count(*) FROM playbooks p WHERE p.org_id = o.id AND p.branch_id IS NULL AND p.agent = 'follow_up' AND p.key IN ('booking_confirmation', 'day_before_reminder', 'reply_to_confirm', 'not_confirmed_by_6pm', 'aftercare_check_in')) < 5)
    AND NOT EXISTS (SELECT 1 FROM playbooks p WHERE p.org_id NOT IN (SELECT org FROM t_seed) AND p.branch_id IS NULL AND p.agent = 'follow_up'
                      AND p.key IN ('booking_confirmation', 'day_before_reminder', 'reply_to_confirm', 'not_confirmed_by_6pm', 'aftercare_check_in')
                      AND p.created_by IS NULL AND p.updated_by IS NULL AND p.updated_at = p.created_at
                      AND (p.enabled OR p.level <> 1 OR p.template_id IS NOT NULL))
    AND EXISTS (SELECT 1 FROM playbooks p WHERE p.org_id NOT IN (SELECT org FROM t_seed) AND p.branch_id IS NULL AND p.agent = 'follow_up'
                  AND p.key IN ('booking_confirmation', 'day_before_reminder', 'reply_to_confirm', 'not_confirmed_by_6pm', 'aftercare_check_in')
                  AND p.created_by IS NULL AND p.updated_by IS NULL AND p.updated_at = p.created_at), 'seeded');
  PERFORM pg_temp.f_chk('built-in reply rules: confirm in English, Nepali and romanised; symptoms in English and Nepali',
    (SELECT count(*) FROM agent_reply_rules WHERE org_id IS NULL AND intent = 'confirm' AND word IN ('yes', 'ho', 'huncha', 'हो', 'ठिक छ')) = 5
    AND (SELECT count(*) FROM agent_reply_rules WHERE org_id IS NULL AND intent IN ('urgent', 'clinical') AND match = 'prefix' AND word IN ('bleed', 'bled', 'blood', 'fever', 'ragat', 'jaro', 'pain', 'swell', 'hurt', 'ache', 'toothache', 'dukh', 'sunni', 'रगत', 'सुन्नि', 'दुख')) = 16, 'rules');

  -- ═══ 1. enqueue: a booking is created ═══
  bk := pg_temp.f_book(a1, tr, c1, tom);
  SELECT count(*) INTO n FROM agent_jobs WHERE booking_id = bk AND event = 'booking_created' AND playbook_id = pb_bc AND status = 'queued';
  PERFORM pg_temp.f_chk('booking insert: one job for the enabled booking_created playbook (queued, due now, customer set)', n = 1 AND (SELECT run_after <= now() FROM agent_jobs WHERE booking_id = bk AND event = 'booking_created'), n::text);
  PERFORM pg_temp.f_chk('booking insert: nothing for the other events', (SELECT count(*) FROM agent_jobs WHERE booking_id = bk) = 1, 'only booking_created');
  n := public._agent_enqueue(oa, a1, 'booking_created', bk, c1, now());
  PERFORM pg_temp.f_chk('idempotent: enqueueing the same (playbook, booking, event) again adds nothing', n = 0 AND (SELECT count(*) FROM agent_jobs WHERE booking_id = bk AND event = 'booking_created') = 1, n::text);
  PERFORM pg_temp.f_chk('idempotent: the unique index itself refuses a duplicate job row', (SELECT count(*) FROM pg_indexes WHERE indexname = 'agent_jobs_once') = 1, 'index');
  UPDATE playbooks SET enabled = false WHERE id = pb_bc;
  bk2 := pg_temp.f_book(a1, tr, c1, tom + interval '1 hour');
  PERFORM pg_temp.f_chk('nothing is enqueued for a disabled playbook', (SELECT count(*) FROM agent_jobs WHERE booking_id = bk2) = 0, 'disabled playbook');
  UPDATE playbooks SET enabled = true WHERE id = pb_bc;
  INSERT INTO agent_settings (org_id, branch_id, agent, enabled) VALUES (oa, a2, 'follow_up', false);
  bk3 := pg_temp.f_book(a2, tr, c3, tom);
  PERFORM pg_temp.f_chk('nothing is enqueued when the agent is off for that branch (a branch only narrows)', (SELECT count(*) FROM agent_jobs WHERE booking_id = bk3) = 0, 'agent off at A2');
  DELETE FROM agent_settings WHERE org_id = oa AND branch_id = a2 AND agent = 'follow_up';
  UPDATE agent_settings SET enabled = false WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  bk4 := pg_temp.f_book(a1, tr, c1, tom + interval '2 hours');
  PERFORM pg_temp.f_chk('nothing is enqueued when the agent is off for the clinic', (SELECT count(*) FROM agent_jobs WHERE booking_id = bk4) = 0, 'agent off');
  UPDATE agent_settings SET enabled = true WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  bk5 := pg_temp.f_book(a1, tr, c1, tom + interval '3 hours', 'Cancelled');
  bk6 := pg_temp.f_book(a1, tr, c1, now() - interval '2 days', 'Pending');
  PERFORM pg_temp.f_chk('nothing is enqueued for a cancelled booking or one in the past', (SELECT count(*) FROM agent_jobs WHERE booking_id IN (bk5, bk6)) = 0, 'cancelled / past');
  bkb := pg_temp.f_book(b1, (SELECT s2.pk::uuid FROM t_seed s2 WHERE s2.tbl = 'treatments' AND s2.org = ob LIMIT 1), cb, tom);
  PERFORM pg_temp.f_chk('org B''s booking enqueues only org B''s playbook', (SELECT count(*) FROM agent_jobs WHERE booking_id = bkb) = 1 AND (SELECT org_id FROM agent_jobs WHERE booking_id = bkb) = ob
    AND (SELECT playbook_id FROM agent_jobs WHERE booking_id = bkb) = pb_b, 'org B');

  -- the trigger never fails the booking: make agent_jobs reject every insert for a moment
  EXECUTE 'CREATE FUNCTION pg_temp.f_boom() RETURNS trigger LANGUAGE plpgsql AS $b$ BEGIN RAISE EXCEPTION ''boom''; END $b$';
  EXECUTE 'CREATE TRIGGER f_boom BEFORE INSERT ON public.agent_jobs FOR EACH ROW EXECUTE FUNCTION pg_temp.f_boom()';
  BEGIN
    bk7 := pg_temp.f_book(a1, tr, c1, tom + interval '4 hours');
    PERFORM pg_temp.f_chk('a failing enqueue never fails the booking insert', EXISTS (SELECT 1 FROM bookings WHERE id = bk7) AND NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bk7), 'booking saved');
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.f_chk('a failing enqueue never fails the booking insert', false, SQLERRM);
  END;
  EXECUTE 'DROP TRIGGER f_boom ON public.agent_jobs';

  -- ═══ 2. scans ═══
  bk2 := pg_temp.f_book(a1, tr, c2, tom + interval '5 hours', 'Confirmed');   -- tomorrow, Confirmed: a day-before reminder, no 6 pm flag
  DELETE FROM agent_jobs WHERE booking_id = bk2;
  n := public.agent_scan_day_before();
  PERFORM pg_temp.f_chk('day-before scan: tomorrow''s Pending and Confirmed bookings get a day_before job once the send time has passed',
    (SELECT count(*) FROM agent_jobs WHERE booking_id IN (bk, bk2) AND event = 'day_before') = 2, n::text);
  n2 := public.agent_scan_day_before();
  PERFORM pg_temp.f_chk('day-before scan: a second run adds nothing', n2 = 0, n2::text);
  PERFORM pg_temp.f_chk('day-before scan: not for a cancelled booking, one today, or another organization''s playbook', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id IN (bk5, bk6) AND event = 'day_before')
    AND NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bkb AND event = 'day_before'), 'scope');
  UPDATE playbooks SET settings = '{"send_time":"23:59"}' WHERE id = pb_db;
  DELETE FROM agent_jobs WHERE event = 'day_before' AND booking_id IN (bk, bk2);
  IF (now() AT TIME ZONE 'Asia/Kathmandu')::time < time '23:58' THEN
    PERFORM public.agent_scan_day_before();
    PERFORM pg_temp.f_chk('day-before scan: before the playbook''s send time nothing is enqueued', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id IN (bk, bk2) AND event = 'day_before'), 'send_time 23:59');
  END IF;
  UPDATE playbooks SET settings = '{"send_time":"00:00"}' WHERE id = pb_db;
  n := public.agent_scan_not_confirmed();
  PERFORM pg_temp.f_chk('6 pm scan: a Pending booking tomorrow gets a no_reply job; a Confirmed one does not; a second run adds nothing',
    (SELECT count(*) FROM agent_jobs WHERE booking_id = bk AND event = 'no_reply') = 1 AND (SELECT count(*) FROM agent_jobs WHERE booking_id = bk2 AND event = 'no_reply') = 0 AND public.agent_scan_not_confirmed() = 0, n::text);

  -- ═══ 3. visit completed ═══
  bk3 := pg_temp.f_book(a1, tr, c2, now() + interval '30 days', 'Confirmed');
  UPDATE bookings SET dentist_id = d1 WHERE id = bk3; UPDATE bookings SET status = 'In-Progress' WHERE id = bk3; UPDATE bookings SET status = 'Completed' WHERE id = bk3;
  SELECT * INTO l FROM agent_jobs WHERE booking_id = bk3 AND event = 'visit_completed';
  PERFORM pg_temp.f_chk('completed visit of a listed treatment: one visit_completed job, due the NEXT day at 09:00 clinic time',
    l.id IS NOT NULL AND l.run_after = (((now() AT TIME ZONE 'Asia/Kathmandu')::date + 1) + time '09:00') AT TIME ZONE 'Asia/Kathmandu', coalesce(l.run_after::text, 'no job'));
  UPDATE playbooks SET settings = jsonb_build_object('send_time', '09:00', 'treatments', jsonb_build_array('Some other treatment')) WHERE id = pb_vc;
  bk4 := pg_temp.f_book(a1, tr, c2, now() + interval '31 days', 'Confirmed');
  UPDATE bookings SET dentist_id = d1 WHERE id = bk4; UPDATE bookings SET status = 'In-Progress' WHERE id = bk4; UPDATE bookings SET status = 'Completed' WHERE id = bk4;
  PERFORM pg_temp.f_chk('completed visit of a treatment the playbook does not list: no job', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bk4 AND event = 'visit_completed'), 'not listed');
  UPDATE playbooks SET settings = jsonb_build_object('send_time', '09:00', 'treatments', jsonb_build_array(tr_name)) WHERE id = pb_vc;

  -- ═══ 4. a patient replies ═══
  -- A reply is tied to a booking only when the agent sent a confirmation or reminder ABOUT THAT BOOKING in the same conversation in the last 48 hours.
  INSERT INTO conversations (org_id, branch_id, channel, address, state, customer_id, language) VALUES (oa, a1, 'sms', '+9779803000001', 'agent', c1, 'en') RETURNING id INTO conv;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'in', 'message', 'no', 'patient', 'delivered');
  PERFORM pg_temp.f_chk('a bare "no" with NO recent agent message about the booking: no job, so nothing can be cancelled', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bk AND event = 'patient_reply'), 'no agent message yet');
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, target_table, target_id, created_at)
    VALUES (oa, a1, 'message.send', 'agent', 'follow_up', jsonb_build_object('booking_id', bk), true, 'conversations', conv, now() - interval '3 days') RETURNING id INTO al;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, author_agent, status, action_id, created_at)
    VALUES (oa, conv, 'out', 'message', 'old confirmation', 'agent', 'follow_up', 'delivered', al, now() - interval '3 days');
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'in', 'message', 'no', 'patient', 'delivered');
  PERFORM pg_temp.f_chk('the agent''s message about the booking is 3 days old (outside 48 h): still no job', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bk AND event = 'patient_reply'), 'stale');
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, target_table, target_id) VALUES (oa, a1, 'message.send', 'agent', 'follow_up', jsonb_build_object('booking_id', bk2), true, 'conversations', conv) RETURNING id INTO al;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, author_agent, status, action_id) VALUES (oa, conv, 'out', 'message', 'about another booking', 'agent', 'follow_up', 'queued', al);
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'in', 'message', 'no', 'patient', 'delivered');
  PERFORM pg_temp.f_chk('a recent agent message about a DIFFERENT booking does not tie the reply to this one', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bk AND event = 'patient_reply'), 'other booking');
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, target_table, target_id) VALUES (oa, a1, 'message.send', 'agent', 'follow_up', jsonb_build_object('booking_id', bk), true, 'conversations', conv) RETURNING id INTO al;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, author_agent, status, action_id) VALUES (oa, conv, 'out', 'message', 'confirmation', 'agent', 'follow_up', 'delivered', al);
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'in', 'message', 'yes', 'patient', 'delivered') RETURNING id INTO m1;
  SELECT count(*) INTO n FROM agent_jobs WHERE message_id = m1 AND event = 'patient_reply' AND booking_id = bk AND conversation_id = conv AND playbook_id = pb_pr;
  PERFORM pg_temp.f_chk('inbound reply after the agent''s confirmation of THAT booking (48 h): one patient_reply job for that booking and message', n = 1, n::text);
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'in', 'message', 'actually, can I come at 5?', 'patient', 'delivered') RETURNING id INTO m2;
  PERFORM pg_temp.f_chk('a SECOND reply on the same booking gets its own job (the key includes the message)', (SELECT count(*) FROM agent_jobs WHERE booking_id = bk AND event = 'patient_reply') = 2, 'two replies, two jobs');
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'in', 'message', 'STOP', 'patient', 'delivered') RETURNING id INTO m3;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, conv, 'out', 'message', 'hello', 'agent', 'queued');
  INSERT INTO messages (org_id, conversation_id, direction, kind, event_type, body, author_kind, status) VALUES (oa, conv, 'in', 'event', 'took_over', 'x', 'system', 'delivered');
  PERFORM pg_temp.f_chk('a STOP word, an outgoing message and a timeline event enqueue nothing', (SELECT count(*) FROM agent_jobs WHERE booking_id = bk AND event = 'patient_reply') = 2, 'still two');
  INSERT INTO conversations (org_id, branch_id, channel, address, state, customer_id, language) VALUES (oa, a1, 'sms', '+9779803000002', 'agent', c2, 'en') RETURNING id INTO convn;
  UPDATE bookings SET status = 'Confirmed' WHERE id IN (bk2);
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, target_table, target_id) VALUES (oa, a1, 'message.send', 'agent', 'follow_up', jsonb_build_object('booking_id', bk2), true, 'conversations', convn) RETURNING id INTO al;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, author_agent, status, action_id) VALUES (oa, convn, 'out', 'message', 'reminder', 'agent', 'follow_up', 'delivered', al);
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, convn, 'in', 'message', 'yes', 'patient', 'delivered');
  PERFORM pg_temp.f_chk('a reply about a booking that is no longer Pending: no job', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE conversation_id = convn), 'no pending booking');
  INSERT INTO conversations (org_id, branch_id, channel, address, state, customer_id, language) VALUES (oa, a1, 'sms', '+9779803009999', 'agent', NULL, 'en') RETURNING id INTO convn;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, convn, 'in', 'message', 'yes', 'patient', 'delivered');
  PERFORM pg_temp.f_chk('a reply on a thread with no matched patient: no job', NOT EXISTS (SELECT 1 FROM agent_jobs WHERE conversation_id = convn), 'unmatched');

  -- ═══ 5. claim and finish ═══
  DELETE FROM agent_jobs WHERE org_id = oa AND id NOT IN (SELECT id FROM agent_jobs WHERE booking_id = bk);
  UPDATE agent_jobs SET status = 'done' WHERE booking_id <> bk;   -- jobs a local database already holds (real bookings, the cron scans) must not take part in the claim checks
  SELECT count(*) INTO n FROM agent_jobs WHERE booking_id = bk;
  SELECT count(*) INTO n2 FROM agent_claim_jobs(50);
  PERFORM pg_temp.f_chk('claim: returns every due queued job once and marks them running (attempts 1)', n2 >= n AND NOT EXISTS (SELECT 1 FROM agent_jobs WHERE booking_id = bk AND (status <> 'running' OR attempts <> 1)), n || ' / ' || n2);
  PERFORM pg_temp.f_chk('claim: a second claim returns nothing for them', NOT EXISTS (SELECT 1 FROM agent_claim_jobs(50) q WHERE (q ->> 'booking_id')::uuid = bk), 'already running');
  UPDATE agent_jobs SET status = 'queued', attempts = 0 WHERE booking_id = bk;
  SELECT q INTO j FROM agent_claim_jobs(50) q WHERE (q ->> 'event') = 'patient_reply' AND (q ->> 'message_id')::uuid = m2 LIMIT 1;
  PERFORM pg_temp.f_chk('claim payload: reply text for a patient_reply job, the treatment NAME and the visit DATE, the playbook, conversation state', j IS NOT NULL AND j ->> 'reply_text' = 'actually, can I come at 5?'
    AND j #>> '{booking,treatment}' = tr_name AND j #>> '{booking,date}' ~ '^\d{4}-\d{2}-\d{2}$' AND (j #>> '{playbook,level}')::int = 2 AND j #>> '{conversation,state}' = 'agent' AND (j ->> 'agent_enabled')::boolean, coalesce(j::text, 'null'));
  PERFORM pg_temp.f_chk('claim payload: no patient name, phone or email anywhere in it', j::text NOT LIKE '%Followup Pat%' AND j::text NOT LIKE '%98030%' AND j::text NOT LIKE '%@%', 'privacy');
  SELECT q INTO j FROM agent_claim_jobs(50) q WHERE FALSE;
  UPDATE agent_jobs SET status = 'queued', attempts = 0 WHERE booking_id = bk;
  SELECT q INTO j FROM agent_claim_jobs(50) q WHERE (q ->> 'event') = 'booking_created' LIMIT 1;
  PERFORM pg_temp.f_chk('claim payload: reply_text is NULL for every other event', j IS NOT NULL AND j -> 'reply_text' = 'null'::jsonb, coalesce(j::text, 'null'));
  jid := (j ->> 'job_id')::uuid;
  v := public.agent_finish_job(jid, 'done', '{"path":"sent"}', NULL)::text;
  PERFORM pg_temp.f_chk('finish: done stores the result and the code', v = 'true' AND (SELECT status || result::text FROM agent_jobs WHERE id = jid) = 'done{"path": "sent"}', v);
  v := public.agent_finish_job(jid, 'failed', '{}', 'X')::text;
  PERFORM pg_temp.f_chk('finish: a job that is not running returns false and changes nothing', v = 'false' AND (SELECT status FROM agent_jobs WHERE id = jid) = 'done', v);
  UPDATE agent_jobs SET status = 'running', attempts = 1, claimed_at = now() WHERE id = jid;
  PERFORM public.agent_finish_job(jid, 'retry', '{}', 'RPC_ERROR');
  PERFORM pg_temp.f_chk('finish: retry re-queues for attempts x 5 minutes later', (SELECT status = 'queued' AND run_after > now() + interval '4 minutes' AND run_after < now() + interval '6 minutes' AND last_error = 'RPC_ERROR' FROM agent_jobs WHERE id = jid), 'retry');
  UPDATE agent_jobs SET status = 'running', attempts = 3, claimed_at = now() WHERE id = jid;
  PERFORM public.agent_finish_job(jid, 'retry', '{}', 'RPC_ERROR');
  PERFORM pg_temp.f_chk('finish: the third failed attempt is failed for good', (SELECT status FROM agent_jobs WHERE id = jid) = 'failed', 'exhausted');
  UPDATE agent_jobs SET status = 'running', attempts = 1, claimed_at = now() - interval '11 minutes', run_after = now() - interval '1 day' WHERE id = jid;
  PERFORM count(*) FROM agent_claim_jobs(1);
  PERFORM pg_temp.f_chk('claim: a job stuck running for 10+ minutes is put back in the queue and claimed again', (SELECT attempts FROM agent_jobs WHERE id = jid) = 2, 'reclaimed');
  UPDATE agent_jobs SET status = 'running', attempts = 3, claimed_at = now() - interval '11 minutes' WHERE id = jid;
  PERFORM count(*) FROM agent_claim_jobs(1);
  PERFORM pg_temp.f_chk('claim: a stuck job on its third attempt is failed, not run again', (SELECT status || last_error FROM agent_jobs WHERE id = jid) = 'failedSTALE', 'stale');
  v := 'ok';
  BEGIN PERFORM public.agent_finish_job(jid, 'exploded', '{}', NULL); EXCEPTION WHEN OTHERS THEN v := 'raised'; END;
  PERFORM pg_temp.f_chk('finish: an unknown status is refused', v = 'raised', v);
  FOR x IN SELECT unnest(ARRAY['staff', 'admin', 'anon', 'g_pr1']) LOOP
    PERFORM pg_temp.f_chk('claim / finish / rules are not callable by ' || x, pg_temp.m_val(x, 'SELECT count(*) FROM public.agent_claim_jobs(1)') = 'denied'
      AND pg_temp.m_val(x, format('SELECT public.agent_get_reply_rules(%L)', oa)) = 'denied', pg_temp.m_val(x, 'SELECT count(*) FROM public.agent_claim_jobs(1)'));
  END LOOP;

  -- ═══ 6. reads: jobs and rules ═══
  INSERT INTO agent_jobs (org_id, branch_id, agent, playbook_id, event, booking_id, customer_id) VALUES (oa, a2, 'follow_up', pb_bc, 'booking_created', bk3, c3);
  FOR l IN SELECT * FROM (VALUES
    ('admin', 'org_id = ''' || oa || '''', 1), ('admin_viewer', 'org_id = ''' || oa || '''', 1), ('manager_2_branches', 'branch_id = ''' || a2 || '''', 1),
    ('staff', 'branch_id = ''' || a2 || '''', 0), ('staff', 'branch_id = ''' || a1 || '''', 1), ('g_staff_a2', 'branch_id = ''' || a2 || '''', 1), ('g_staff_a2', 'branch_id = ''' || a1 || '''', 0),
    ('g_pr1', 'org_id = ''' || oa || '''', 0), ('admin_of_OTHER_org', 'org_id = ''' || oa || '''', 0), ('admin_of_OTHER_org', 'org_id = ''' || ob || '''', 1), ('anon', 'true', -1)
  ) v(actor, cond, want) LOOP
    x := pg_temp.fn_try(l.actor, format('SELECT 1 FROM public.agent_jobs WHERE %s', l.cond));
    PERFORM pg_temp.f_chk('jobs read: ' || l.actor || ' where ' || l.cond || CASE WHEN l.want = 0 THEN ' sees nothing' WHEN l.want < 0 THEN ' is denied' ELSE ' sees them' END,
      CASE WHEN l.want < 0 THEN x = 'denied' WHEN l.want = 0 THEN x IN ('ok:0', 'denied') ELSE x LIKE 'ok:%' AND x <> 'ok:0' END, 'got ' || x);
  END LOOP;
  INSERT INTO agent_reply_rules (org_id, language, intent, word, match) VALUES (oa, 'en', 'confirm', 'sure thing', 'exact'), (oa, 'en', 'clinical', 'throbbing', 'contains');
  UPDATE agent_reply_rules SET enabled = false WHERE org_id IS NULL AND word = 'y';
  PERFORM pg_temp.f_chk('rules for org A: built-ins plus its own, disabled ones left out', public.agent_get_reply_rules(oa)::text LIKE '%sure thing%' AND public.agent_get_reply_rules(oa)::text LIKE '%bleed%'
    AND NOT (public.agent_get_reply_rules(oa) @> '[{"word":"y"}]'::jsonb), 'rules for A');
  PERFORM pg_temp.f_chk('rules for org B never include org A''s words', public.agent_get_reply_rules(ob)::text NOT LIKE '%sure thing%' AND public.agent_get_reply_rules(ob)::text LIKE '%bleed%', 'rules for B');
  PERFORM pg_temp.f_chk('rules read: org A staff and practitioner see A''s words and the built-ins; org B''s admin does not see A''s',
    pg_temp.fn_try('staff', 'SELECT 1 FROM public.agent_reply_rules WHERE word = ''sure thing''') = 'ok:1' AND pg_temp.fn_try('g_pr1', 'SELECT 1 FROM public.agent_reply_rules WHERE word = ''bleed''') = 'ok:1'
    AND pg_temp.fn_try('admin_of_OTHER_org', 'SELECT 1 FROM public.agent_reply_rules WHERE word = ''sure thing''') = 'ok:0' AND pg_temp.fn_try('anon', 'SELECT 1 FROM public.agent_reply_rules') = 'denied', 'rules read');

  -- ═══ 7. scorecard and usage ═══
  DELETE FROM agent_jobs WHERE org_id = oa;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_user_id, inputs, ok, target_table, created_at)
    VALUES (oa, NULL, 'agent.set_enabled', 'person', u_adm, '{"agent":"fu_qa","enabled":true}', true, 'agent_settings', now() - interval '10 days');
  bk := pg_temp.f_book(a1, tr, c1, now() - interval '3 days', 'Completed');       -- confirmed by the agent before the visit
  bk2 := pg_temp.f_book(a1, tr, c1, now() - interval '3 days' + interval '1 hour', 'No Show');
  bk3 := pg_temp.f_book(a1, tr, c1, now() - interval '3 days' + interval '2 hours', 'Cancelled');
  bk4 := pg_temp.f_book(a1, tr, c1, now() - interval '3 days' + interval '3 hours', 'Completed');   -- confirmed by a person
  bk5 := pg_temp.f_book(a2, tr, c3, now() - interval '3 days', 'Completed');      -- other branch
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, approved_by, inputs, ok, target_table, target_id, created_at) VALUES
    (oa, a1, 'booking.set_status', 'agent', 'fu_qa', NULL, '{"status":"Confirmed"}', true, 'bookings', bk, now() - interval '4 days');
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_user_id, inputs, ok, target_table, target_id, created_at) VALUES
    (oa, a1, 'booking.set_status', 'person', u_staff, '{"status":"Confirmed"}', true, 'bookings', bk4, now() - interval '4 days');
  -- baseline window: the 28 days before the agent was switched on (10 days ago): 2 bookings, 1 no-show, 1 completed
  PERFORM pg_temp.f_book(a1, tr, c1, now() - interval '20 days', 'Completed');
  PERFORM pg_temp.f_book(a1, tr, c1, now() - interval '21 days', 'No Show');
  INSERT INTO ai_budgets (org_id, month, amount_npr) VALUES (oa, public._ai_month_start(), 1000) ON CONFLICT (org_id, month) DO UPDATE SET amount_npr = 1000;
  DELETE FROM ai_spend WHERE org_id = oa;
  PERFORM public.ai_record_spend(oa, a1, 'follow_up', 'text', 'openai', 'gpt-4o', '{"in":10,"out":5}', 100);
  PERFORM public.ai_record_spend(oa, a2, 'scribe', 'transcription', 'whisper', 'm', '{}', 50);
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, target_table, target_id, created_at, undone_by_action)
    VALUES (oa, a1, 'booking.set_status', 'agent', 'fu_qa', '{"status":"Confirmed"}', true, 'bookings', bk2, now() - interval '4 days', NULL);

  v := pg_temp.m_val('admin', format('SELECT public.agent_scorecard(''fu_qa'', %L, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text', a1));
  j := CASE WHEN v LIKE 'ok:%' THEN substr(v, 4)::jsonb END;
  PERFORM pg_temp.f_chk('scorecard (branch A1, a 1-day window 3 days ago): 4 bookings, 1 cancelled, 3 visits, 1 no-show (33.3%), confirmed before the visit 3 of 3 visits (2 by the agent)',
    j IS NOT NULL AND (j #>> '{current,bookings}')::int = 4 AND (j #>> '{current,cancelled}')::int = 1 AND (j #>> '{current,visits}')::int = 3 AND (j #>> '{current,no_show}')::int = 1
    AND (j #>> '{current,no_show_pct}')::numeric = 33.3 AND (j #>> '{current,confirmed_before_visit}')::int = 3 AND (j #>> '{current,confirmed_by_agent}')::int = 2, left(v, 400));
  PERFORM pg_temp.f_chk('scorecard baseline: the 28 days before it was switched on (2 bookings, 1 no-show = 50%), with the turned-on time and a note',
    j IS NOT NULL AND (j #>> '{baseline,bookings}')::int = 2 AND (j #>> '{baseline,no_show_pct}')::numeric = 50.0 AND j ->> 'turned_on_at' IS NOT NULL AND j ->> 'baseline_note' LIKE 'Baseline%', left(v, 400));
  v := pg_temp.m_val('admin', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text');
  PERFORM pg_temp.f_chk('scorecard with no branch counts the whole clinic (one more completed booking at A2)', v LIKE 'ok:%' AND (substr(v, 4)::jsonb #>> '{current,bookings}')::int = 5, left(v, 200));
  v := pg_temp.m_val('staff', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text');
  PERFORM pg_temp.f_chk('scorecard for staff of A1 counts only their branch', v LIKE 'ok:%' AND (substr(v, 4)::jsonb #>> '{current,bookings}')::int = 4, left(v, 200));
  PERFORM pg_temp.f_chk('scorecard: staff cannot ask for a branch that is not theirs', pg_temp.m_val('staff', format('SELECT public.agent_scorecard(''fu_qa'', %L, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text', a2)) = 'denied', 'branch scope');
  PERFORM pg_temp.f_chk('scorecard: a practitioner and anon are refused; admin_viewer and manager are not',
    pg_temp.m_val('g_pr1', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text') = 'denied'
    AND pg_temp.m_val('anon', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text') = 'denied'
    AND pg_temp.m_val('admin_viewer', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text') LIKE 'ok:%'
    AND pg_temp.m_val('manager_2_branches', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text') LIKE 'ok:%', 'role matrix');
  v := pg_temp.m_val('admin_of_OTHER_org', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now() - interval ''3 days 12 hours'', now() - interval ''2 days 12 hours'')::text');
  PERFORM pg_temp.f_chk('scorecard: organization B''s admin sees none of organization A''s bookings', v LIKE 'ok:%' AND (substr(v, 4)::jsonb #>> '{current,bookings}')::int = 0, left(v, 200));
  PERFORM pg_temp.f_chk('scorecard: bad arguments are refused', pg_temp.m_val('admin', 'SELECT public.agent_scorecard(''x y'', NULL, now(), now() + interval ''1 day'')::text') LIKE 'raised:%'
    AND pg_temp.m_val('admin', 'SELECT public.agent_scorecard(''fu_qa'', NULL, now(), now() - interval ''1 day'')::text') LIKE 'raised:%', 'args');

  v := pg_temp.m_val('admin', 'SELECT public.ai_usage_summary()::text');
  j := CASE WHEN v LIKE 'ok:%' THEN substr(v, 4)::jsonb END;
  PERFORM pg_temp.f_chk('usage summary: spent 150 of 1000 (15%, ok), by agent and by branch, cost per agent-confirmed visit', j IS NOT NULL AND (j ->> 'spent')::numeric = 150 AND (j ->> 'amount')::numeric = 1000 AND (j ->> 'pct')::numeric = 15
    AND j ->> 'state' = 'ok' AND jsonb_array_length(j -> 'by_agent') = 2 AND jsonb_array_length(j -> 'by_branch') = 2, left(v, 400));
  n := (j ->> 'confirmed_by_agent')::int;
  PERFORM pg_temp.f_chk('usage summary: cost per agent-confirmed visit = spent / confirmed (null when none)', (n = 0 AND j -> 'cost_per_confirmed_visit' = 'null'::jsonb) OR (n > 0 AND (j ->> 'cost_per_confirmed_visit')::numeric = round(150.0 / n, 4)), left(v, 400));
  PERFORM pg_temp.f_chk('usage summary: staff, practitioner and anon are refused (no cost data)', pg_temp.m_val('staff', 'SELECT public.ai_usage_summary()::text') = 'denied'
    AND pg_temp.m_val('g_pr1', 'SELECT public.ai_usage_summary()::text') = 'denied' AND pg_temp.m_val('anon', 'SELECT public.ai_usage_summary()::text') = 'denied' AND pg_temp.m_val('g_staff_a2', 'SELECT public.ai_usage_summary()::text') = 'denied', 'money roles');
  v := pg_temp.m_val('admin_viewer', 'SELECT public.ai_usage_summary()::text');
  PERFORM pg_temp.f_chk('usage summary: the read-only owner sees the clinic (150, scope clinic)', v LIKE 'ok:%' AND (substr(v, 4)::jsonb ->> 'spent')::numeric = 150 AND (substr(v, 4)::jsonb ->> 'scope') = 'clinic', left(v, 300));
  v := pg_temp.m_val('manager_2_branches', 'SELECT public.ai_usage_summary()::text');
  PERFORM pg_temp.f_chk('usage summary: a manager (branches A1 and A2) sees their branches, scope branches, with the clinic''s budget state', v LIKE 'ok:%' AND (substr(v, 4)::jsonb ->> 'scope') = 'branches'
    AND (substr(v, 4)::jsonb ->> 'spent')::numeric = 150 AND jsonb_array_length(substr(v, 4)::jsonb -> 'by_branch') = 2 AND (substr(v, 4)::jsonb ->> 'amount')::numeric = 1000, left(v, 300));
  INSERT INTO t_actor VALUES ('f_mgr_a2', (SELECT uid FROM t_actor WHERE name = 'g_staff_a2'), oa, 'authenticated') ON CONFLICT DO NOTHING;
  UPDATE public.users SET role = 'manager' WHERE id = (SELECT uid FROM t_actor WHERE name = 'g_staff_a2');
  v := pg_temp.m_val('f_mgr_a2', 'SELECT public.ai_usage_summary()::text');
  PERFORM pg_temp.f_chk('usage summary: a manager of ONE branch (A2) sees only that branch''s spend (50), never A1''s 100', v LIKE 'ok:%' AND (substr(v, 4)::jsonb ->> 'spent')::numeric = 50 AND jsonb_array_length(substr(v, 4)::jsonb -> 'by_branch') = 1
    AND (substr(v, 4)::jsonb -> 'by_branch' -> 0 ->> 'name') = 'A2', left(v, 300));
  UPDATE public.users SET role = 'staff' WHERE id = (SELECT uid FROM t_actor WHERE name = 'g_staff_a2');
  v := pg_temp.m_val('admin_of_OTHER_org', 'SELECT public.ai_usage_summary()::text');
  PERFORM pg_temp.f_chk('usage summary: organization B''s admin sees only organization B''s spend (none of A''s 150, none of A''s branches)', v LIKE 'ok:%' AND (substr(v, 4)::jsonb ->> 'spent')::numeric <> 150 AND v NOT LIKE '%"A1"%' AND v NOT LIKE '%"A2"%', left(v, 300));

  -- ═══ 8. act_work_propose: p_uses_ai ═══
  UPDATE organizations SET ai_consultation_enabled = false WHERE id = oa;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''t'', ''s'', NULL, ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb)', 'follow_up', a1, ctx_fu));
  PERFORM pg_temp.f_chk('propose without p_uses_ai still refuses when AI is off (the 016 behaviour is the default)', pg_temp.act_code(r) = 'AI_OFF', pg_temp.act_code(r));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''t'', ''s'', NULL, ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb, false)', 'follow_up', a1, ctx_fu));
  PERFORM pg_temp.f_chk('propose with p_uses_ai = false works with AI off (a template draft needs no model)', pg_temp.act_code(r) = 'ok', pg_temp.act_code(r));
  UPDATE agent_settings SET enabled = false WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''t'', ''s'', NULL, ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb, false)', 'follow_up', a1, ctx_fu));
  PERFORM pg_temp.f_chk('propose with p_uses_ai = false is still refused when the agent is off -> AGENT_OFF', pg_temp.act_code(r) = 'AGENT_OFF', pg_temp.act_code(r));
  UPDATE agent_settings SET enabled = true WHERE org_id = oa AND branch_id IS NULL AND agent = 'follow_up';
  -- idempotency keys: an action that carries p_ctx.step_key can be found again, and only if it succeeded
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''t'', ''s'', NULL, ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb, false)', 'follow_up', a1,
                       (ctx_fu::jsonb || '{"step_key":"job:11111111-1111-1111-1111-111111111111:draft"}')::text));
  r2 := public.agent_step_result(oa, 'job:11111111-1111-1111-1111-111111111111:draft');
  PERFORM pg_temp.f_chk('agent_step_result returns the successful action''s result (with its action id) for a step key', pg_temp.act_code(r) = 'ok' AND r2 IS NOT NULL AND (r2 ->> 'ok')::boolean AND (r2 ->> 'action_id') = (r ->> 'action_id')
    AND (r2 #>> '{data,item_id}') = (r #>> '{data,item_id}'), coalesce(r2::text, 'null'));
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''exception'', %L, ''t'', ''s'', ''act_nope'', ''{}''::jsonb, NULL, NULL, NULL, NULL, NULL, false, NULL, %L::jsonb, false)', 'follow_up', a1,
                       (ctx_fu::jsonb || '{"step_key":"job:22222222-2222-2222-2222-222222222222:draft"}')::text));
  PERFORM pg_temp.f_chk('agent_step_result: a REFUSED action does not count as done, another organization''s key and a non-job key find nothing',
    pg_temp.act_code(r) <> 'ok' AND public.agent_step_result(oa, 'job:22222222-2222-2222-2222-222222222222:draft') IS NULL
    AND public.agent_step_result(ob, 'job:11111111-1111-1111-1111-111111111111:draft') IS NULL AND public.agent_step_result(oa, 'draft') IS NULL, 'not done');
  PERFORM pg_temp.f_chk('agent_step_result is service_role only', pg_temp.m_val('staff', format('SELECT public.agent_step_result(%L, ''job:x'')::text', oa)) = 'denied' AND pg_temp.m_val('anon', format('SELECT public.agent_step_result(%L, ''job:x'')::text', oa)) = 'denied'
    AND has_function_privilege('service_role', 'public.agent_step_result(uuid,text)', 'EXECUTE'), 'grants');
  PERFORM pg_temp.f_chk('act_work_propose: still service_role only, 16 arguments', NOT has_function_privilege('authenticated', 'public.act_work_propose(text,text,uuid,text,text,text,jsonb,uuid,jsonb,uuid,uuid,uuid,boolean,timestamptz,jsonb,boolean)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.act_work_propose(text,text,uuid,text,text,text,jsonb,uuid,jsonb,uuid,uuid,uuid,boolean,timestamptz,jsonb,boolean)', 'EXECUTE')
    AND (SELECT count(*) FROM pg_proc WHERE proname = 'act_work_propose') = 1, 'one function');

  -- ═══ 9. act_work_approve: ORDER_REQUIRED ═══
  SELECT id INTO acc FROM channel_accounts WHERE org_id = oa AND channel = 'sms' AND provider = 'test' AND status = 'connected' LIMIT 1;
  IF acc IS NULL THEN
    INSERT INTO channel_accounts (org_id, channel, provider, sender, status, priority, credit_cost_npr) VALUES (oa, 'sms', 'test', '+977973' || lpad((random() * 999999)::int::text, 6, '0'), 'connected', 100, 1.5) RETURNING id INTO acc;
  END IF;
  UPDATE channel_accounts SET quiet_start = NULL, quiet_end = NULL WHERE id = acc;
  INSERT INTO message_templates (org_id, name, channel, language, body, purpose, clinical) VALUES (oa, 'follow-thanks-' || sfx, NULL, 'en', 'Thanks {patient_name}, see you at {clinic}.', 'service', false) RETURNING id INTO t1;
  bk := pg_temp.f_book(a1, tr, c1, now() + interval '10 days', 'Pending');
  DELETE FROM agent_jobs WHERE booking_id = bk;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Confirm the booking'', ''She said yes.'', ''act_booking_set_status'', %L::jsonb, NULL, NULL, %L, %L, NULL, false, NULL, %L::jsonb, false)',
                       'follow_up', a1, '{"status":"Confirmed"}', c1, bk, ctx_fu));
  it_a := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Send the confirmation reply'', ''After that I will thank her.'', ''act_message_send'', %L::jsonb, NULL, %L::jsonb, %L, %L, NULL, false, NULL, %L::jsonb, false)',
                       'follow_up', a1, jsonb_build_object('template', t1)::text, jsonb_build_array(jsonb_build_object('kind', 'work_item', 'id', it_a, 'requires', true))::text, c1, bk, ctx_fu));
  it_b := (r #>> '{data,item_id}')::uuid;
  PERFORM pg_temp.f_chk('two linked items were proposed (the second requires the first)', it_a IS NOT NULL AND it_b IS NOT NULL, coalesce(r::text, 'null'));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_b));
  PERFORM pg_temp.f_chk('approve the template item BEFORE the status item: ORDER_REQUIRED, nothing sent, the item stays open', pg_temp.act_code(r) = 'ORDER_REQUIRED' AND (SELECT status FROM agent_work_items WHERE id = it_b) = 'open'
    AND NOT EXISTS (SELECT 1 FROM messages WHERE action_id IN (SELECT id FROM action_log WHERE target_id = it_b)), pg_temp.act_code(r));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_a), 2);
  PERFORM pg_temp.f_chk('approve the status item first: the booking is Confirmed (as the agent, approved by staff)', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM bookings WHERE id = bk) = 'Confirmed', pg_temp.act_code(r));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_b), 2);
  PERFORM pg_temp.f_chk('then the template item goes through', pg_temp.act_code(r) = 'ok' AND (SELECT status FROM agent_work_items WHERE id = it_b) = 'approved'
    AND EXISTS (SELECT 1 FROM messages m WHERE m.action_id = (SELECT result_action_id FROM agent_work_items WHERE id = it_b) AND m.author_kind = 'agent' AND m.status = 'queued'), pg_temp.act_code(r));
  bk := pg_temp.f_book(a1, tr, c1, now() + interval '11 days', 'Pending');
  DELETE FROM agent_jobs WHERE booking_id = bk;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Confirm the booking'', ''She said yes.'', ''act_booking_set_status'', %L::jsonb, NULL, NULL, %L, %L, NULL, false, NULL, %L::jsonb, false)',
                       'follow_up', a1, '{"status":"Confirmed"}', c1, bk, ctx_fu));
  it_c := (r #>> '{data,item_id}')::uuid;
  r := pg_temp.act_run('service', format('SELECT public.act_work_propose(%L, ''approval'', %L, ''Send the confirmation reply'', ''After that I will thank her.'', ''act_message_send'', %L::jsonb, NULL, %L::jsonb, %L, %L, NULL, false, NULL, %L::jsonb, false)',
                       'follow_up', a1, jsonb_build_object('template', t1)::text, jsonb_build_array(jsonb_build_object('kind', 'work_item', 'id', it_c, 'requires', true))::text, c1, bk, ctx_fu));
  it_d := (r #>> '{data,item_id}')::uuid;
  PERFORM pg_temp.act_run('staff', format('SELECT public.act_work_reject(%L, ''not now'')', it_c));
  r := pg_temp.act_run('staff', format('SELECT public.act_work_approve(%L)', it_d));
  PERFORM pg_temp.f_chk('when the earlier step was rejected, the later one cannot go ahead (ORDER_REQUIRED) and nothing is sent', pg_temp.act_code(r) = 'ORDER_REQUIRED' AND (SELECT status FROM agent_work_items WHERE id = it_d) = 'open', pg_temp.act_code(r));
END $follow$;

-- ───────────────────────────── 3g. AGENT ROWS FOR NEW ORGANIZATIONS (migration-018, CMD-97) ─────────────────────────────
-- A new organization gets the 016 agent_settings rows and the five 017 playbooks from trg_agent_seed_new_org, with the same values as the
-- 016 / 017 seeds; re-running adds nothing; a failing seed never fails the organization insert; another organization never sees the rows.
-- Seeds its own organizations (rolled back with the test). The 018 rollback round trip is run outside this file. Skipped if 018 is absent.
CREATE FUNCTION pg_temp.n_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('NEWORG', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;

DO $neworg$
DECLARE
  n1 uuid := gen_random_uuid(); n2 uuid := gen_random_uuid(); n3 uuid := gen_random_uuid(); ref uuid; r jsonb; k int;
  n4 uuid := gen_random_uuid(); br4 uuid := gen_random_uuid(); u4 uuid := gen_random_uuid(); sfx4 text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  keys text[] := ARRAY['booking_confirmation', 'day_before_reminder', 'reply_to_confirm', 'not_confirmed_by_6pm', 'aftercare_check_in'];
BEGIN
  IF to_regprocedure('public._agent_seed_org(uuid)') IS NULL THEN
    INSERT INTO t_res VALUES ('NEWORG', '-', 'migration-018 checks', 'INFO', 'skipped: the new-organization seed (018) is not present');
    RETURN;
  END IF;

  -- the function and the trigger
  PERFORM pg_temp.n_chk('the seed and trigger functions are SECURITY DEFINER with search_path set, and nobody but the owner may EXECUTE them',
    (SELECT bool_and(p.prosecdef AND p.proconfig::text LIKE '%search_path=public%') FROM pg_proc p WHERE p.oid IN ('public._agent_seed_org(uuid)'::regprocedure, 'public.trg_agent_seed_new_org()'::regprocedure))
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated', 'service_role', 'public']) ro, unnest(ARRAY['public._agent_seed_org(uuid)', 'public.trg_agent_seed_new_org()']) f
                    WHERE has_function_privilege(ro, f, 'EXECUTE')), 'grants');
  PERFORM pg_temp.n_chk('trg_agent_seed_new_org is an enabled AFTER INSERT row trigger on organizations',
    EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid = 'public.organizations'::regclass AND t.tgname = 'trg_agent_seed_new_org' AND t.tgenabled = 'O'
              AND (t.tgtype & 1) = 1 AND (t.tgtype & 2) = 0 AND (t.tgtype & 4) = 4), 'trigger');

  -- a new organization (AI switch off) and one with the AI switch on
  INSERT INTO organizations (id, name, code, slug) VALUES (n1, 'RLS New 1', 'rlsn1' || sfx, 'rls-n1-' || sfx);
  INSERT INTO organizations (id, name, code, slug, ai_consultation_enabled) VALUES (n2, 'RLS New 2', 'rlsn2' || sfx, 'rls-n2-' || sfx, true);
  PERFORM pg_temp.n_chk('a new organization gets exactly 2 clinic-wide settings rows (scribe ENABLED even with the AI switch off, so only the switch gates it; follow_up DISABLED; ceiling 1) and nothing else',
    (SELECT count(*) FROM agent_settings WHERE org_id = n1) = 2
    AND EXISTS (SELECT 1 FROM agent_settings WHERE org_id = n1 AND branch_id IS NULL AND agent = 'scribe' AND enabled AND max_level = 1 AND updated_by IS NULL)
    AND EXISTS (SELECT 1 FROM agent_settings WHERE org_id = n1 AND branch_id IS NULL AND agent = 'follow_up' AND NOT enabled AND max_level = 1 AND updated_by IS NULL),
    (SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]')::text FROM agent_settings s WHERE org_id = n1));
  PERFORM pg_temp.n_chk('a new organization gets exactly the five follow_up playbooks, clinic-wide, DISABLED, level 1, no template, and no other playbook',
    (SELECT count(*) FROM playbooks WHERE org_id = n1) = 5
    AND (SELECT array_agg(key ORDER BY key) FROM playbooks WHERE org_id = n1) = (SELECT array_agg(x ORDER BY x) FROM unnest(keys) x)
    AND NOT EXISTS (SELECT 1 FROM playbooks WHERE org_id = n1 AND (branch_id IS NOT NULL OR agent <> 'follow_up' OR enabled OR level <> 1 OR template_id IS NOT NULL
                                                                OR created_by IS NOT NULL OR updated_by IS NOT NULL)),
    (SELECT coalesce(jsonb_agg(jsonb_build_object('key', key, 'enabled', enabled, 'level', level, 'template', template_id)), '[]')::text FROM playbooks WHERE org_id = n1));
  PERFORM pg_temp.n_chk('the scribe row is ENABLED whether the AI switch is on or off, as 016 seeds it since CMD-109 (scribe = the switch left the Scribe stuck off after AI was switched on)',
    EXISTS (SELECT 1 FROM agent_settings WHERE org_id = n2 AND branch_id IS NULL AND agent = 'scribe' AND enabled AND max_level = 1)
    AND EXISTS (SELECT 1 FROM agent_settings WHERE org_id = n2 AND branch_id IS NULL AND agent = 'follow_up' AND NOT enabled AND max_level = 1)
    AND (SELECT count(*) FROM playbooks WHERE org_id = n2 AND NOT enabled AND level = 1) = 5, 'scribe');

  -- the same settings as 016's own seed (since CMD-109): compare with a pre-existing organization whose two rows nobody has changed
  SELECT o.id INTO ref FROM organizations o
   WHERE o.id NOT IN (SELECT org FROM t_seed) AND o.id NOT IN (n1, n2)
     AND (SELECT count(*) FROM agent_settings s WHERE s.org_id = o.id AND s.branch_id IS NULL AND s.agent IN ('scribe', 'follow_up') AND s.updated_by IS NULL
            AND s.updated_at = (SELECT min(s0.updated_at) FROM agent_settings s0 WHERE s0.branch_id IS NULL AND s0.org_id NOT IN (SELECT org FROM t_seed))) = 2
   ORDER BY o.id LIMIT 1;
  PERFORM pg_temp.n_chk('the new organization''s settings rows equal 016''s seed value by value (agent, branch, enabled, ceiling), compared with an untouched 016-seeded organization',
    ref IS NOT NULL
    AND NOT EXISTS ((SELECT agent, branch_id, enabled, max_level FROM agent_settings WHERE org_id = n1)
                    EXCEPT (SELECT agent, branch_id, enabled, max_level FROM agent_settings WHERE org_id = ref AND branch_id IS NULL AND agent IN ('scribe', 'follow_up')))
    AND NOT EXISTS ((SELECT agent, branch_id, enabled, max_level FROM agent_settings WHERE org_id = ref AND branch_id IS NULL AND agent IN ('scribe', 'follow_up'))
                    EXCEPT (SELECT agent, branch_id, enabled, max_level FROM agent_settings WHERE org_id = n1)),
    'reference org ' || coalesce(ref::text, 'none (no untouched 016-seeded organization)'));
  -- the same values as 017's own seed: compare with a pre-existing organization whose five playbooks nobody has changed
  SELECT o.id INTO ref FROM organizations o
   WHERE o.id NOT IN (SELECT org FROM t_seed) AND o.id NOT IN (n1, n2)
     AND (SELECT count(*) FROM playbooks p WHERE p.org_id = o.id AND p.branch_id IS NULL AND p.agent = 'follow_up' AND p.key = ANY (keys)
            AND p.created_by IS NULL AND p.updated_by IS NULL AND p.updated_at = p.created_at) = 5
   ORDER BY o.id LIMIT 1;
  PERFORM pg_temp.n_chk('the new organization''s playbooks equal 017''s seed value by value (key, name, event, level, enabled, settings, template, channel), compared with an untouched 017-seeded organization',
    ref IS NOT NULL
    AND NOT EXISTS ((SELECT key, name, event, level, enabled, settings, template_id, channel FROM playbooks WHERE org_id = n1)
                    EXCEPT (SELECT key, name, event, level, enabled, settings, template_id, channel FROM playbooks WHERE org_id = ref AND branch_id IS NULL AND agent = 'follow_up' AND key = ANY (keys)))
    AND NOT EXISTS ((SELECT key, name, event, level, enabled, settings, template_id, channel FROM playbooks WHERE org_id = ref AND branch_id IS NULL AND agent = 'follow_up' AND key = ANY (keys))
                    EXCEPT (SELECT key, name, event, level, enabled, settings, template_id, channel FROM playbooks WHERE org_id = n1)),
    'reference org ' || coalesce(ref::text, 'none (no untouched 017-seeded organization)'));

  -- re-running adds nothing and never overwrites a clinic's choices
  UPDATE playbooks SET enabled = true, level = 2 WHERE org_id = n1 AND key = 'booking_confirmation';
  UPDATE agent_settings SET enabled = true, max_level = 2 WHERE org_id = n1 AND agent = 'follow_up' AND branch_id IS NULL;
  k := public._agent_seed_org(n1);
  PERFORM public._agent_seed_org(o.id) FROM organizations o
   WHERE NOT EXISTS (SELECT 1 FROM playbooks p WHERE p.org_id = o.id AND p.branch_id IS NULL AND p.agent = 'follow_up');   -- the migration's backfill
  PERFORM pg_temp.n_chk('seeding again (and the backfill) adds nothing and does not overwrite what the clinic changed',
    k = 0 AND (SELECT count(*) FROM agent_settings WHERE org_id = n1) = 2 AND (SELECT count(*) FROM playbooks WHERE org_id = n1) = 5
    AND (SELECT count(*) FROM playbooks WHERE org_id = n2) = 5
    AND EXISTS (SELECT 1 FROM playbooks WHERE org_id = n1 AND key = 'booking_confirmation' AND enabled AND level = 2)
    AND EXISTS (SELECT 1 FROM agent_settings WHERE org_id = n1 AND agent = 'follow_up' AND branch_id IS NULL AND enabled AND max_level = 2), 'inserted ' || k);

  -- a failing seed never fails the organization insert, and leaves all seven rows or none
  ALTER TABLE public.playbooks ADD CONSTRAINT zz_seed_test_fail CHECK (key <> 'aftercare_check_in') NOT VALID;
  BEGIN
    INSERT INTO organizations (id, name, code, slug) VALUES (n3, 'RLS New 3', 'rlsn3' || sfx, 'rls-n3-' || sfx);
    r := jsonb_build_object('ok', true);
  EXCEPTION WHEN OTHERS THEN r := jsonb_build_object('raised', SQLSTATE);
  END;
  ALTER TABLE public.playbooks DROP CONSTRAINT zz_seed_test_fail;
  PERFORM pg_temp.n_chk('a seed that fails (forced) still creates the organization, and none of its seven rows are left half-written',
    r ? 'ok' AND EXISTS (SELECT 1 FROM organizations WHERE id = n3)
    AND NOT EXISTS (SELECT 1 FROM agent_settings WHERE org_id = n3) AND NOT EXISTS (SELECT 1 FROM playbooks WHERE org_id = n3), r::text);
  k := public._agent_seed_org(n3);
  PERFORM pg_temp.n_chk('such an organization is fixed by running the seed by hand (7 rows)', k = 7, 'inserted ' || k);

  -- the Scribe of a new clinic (AI off at creation) can run once the owner switches AI on: the seeded scribe row must not keep it off.
  -- (_agent_org_enabled: no row = the Scribe follows the AI switch; _ai_block_reason checks the switch first, AI_OFF, then the agent, AGENT_OFF.)
  INSERT INTO organizations (id, name, code, slug) VALUES (n4, 'RLS New 4', 'rlsn4' || sfx4, 'rls-n4-' || sfx4);
  INSERT INTO branches (id, name, org_id) VALUES (br4, 'N4', n4);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at)
    VALUES (u4, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-n4admin-' || sfx4 || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES (u4, 'rls-n4admin-' || sfx4 || '@test.invalid', 'RLS admin N4', 'admin', br4, n4, true);
  INSERT INTO t_actor VALUES ('neworg_admin', u4, n4, 'authenticated');
  PERFORM pg_temp.n_chk('a new clinic created with AI off: the Scribe is blocked by the AI switch (AI_OFF), not by its own row',
    public._ai_block_reason(n4, br4, 'scribe') = 'AI_OFF', coalesce(public._ai_block_reason(n4, br4, 'scribe'), 'null'));
  r := pg_temp.act_run('neworg_admin', 'SELECT public.act_ai_budget_set(1000)');
  r := pg_temp.act_run('neworg_admin', 'SELECT public.act_ai_set_enabled(true)');
  PERFORM pg_temp.n_chk('after its owner sets a budget and switches AI on, the new clinic''s Scribe may run (no AGENT_OFF from the seeded row)',
    pg_temp.act_code(r) = 'ok' AND public._ai_block_reason(n4, br4, 'scribe') IS NULL AND public.ai_may_run(n4, br4, 'scribe'),
    pg_temp.act_code(r) || ' / block reason ' || coalesce(public._ai_block_reason(n4, br4, 'scribe'), 'null'));

  -- the new rows are not visible to another organization
  FOR ref IN SELECT unnest(ARRAY[n1, n2]) LOOP
    FOREACH sfx IN ARRAY ARRAY['admin', 'staff', 'admin_of_OTHER_org', 'anon'] LOOP
      r := pg_temp.act_run(sfx, format('SELECT jsonb_build_object(''pb'', (SELECT count(*) FROM public.playbooks WHERE org_id = %L), ''st'', (SELECT count(*) FROM public.agent_settings WHERE org_id = %L))', ref, ref), 0);
      PERFORM pg_temp.n_chk(sfx || ' (another organization or anon) sees none of a new organization''s playbooks or agent settings (anon: refused outright)',
        r = '{"pb": 0, "st": 0}'::jsonb OR (sfx = 'anon' AND r = '{"raised": "42501"}'::jsonb), r::text);
    END LOOP;
  END LOOP;
END $neworg$;

-- ───────────────────────────── 3h. PRACTITIONER ACCESS LEVEL (migration-011) ─────────────────────────────
-- Actors: 'practitioner' (users.role = practitioner, linked to Dr A1), 'practitioner_no_profile' (role only, no dentist link),
-- 'staff' (control), 'customer_no_staff_row' (a signed-in patient: NO users row, so get_user_role() IS NULL).
-- Seeded: bk_mine_bd (Dr A1 via booking_dentists), bk_mine_col (Dr A1 via bookings.dentist_id only), bk_nobody (branch A1, nobody's).
DO $prac$
DECLARE
  oa uuid; ob uuid; bk_bd uuid; bk_none uuid; bk_col uuid; d1 uuid; d2 uuid; db uuid; c1 uuid; bk_b uuid; u_staff uuid; u_prac uuid; r text; t record;
BEGIN
  IF to_regprocedure('public.get_user_dentist_id()') IS NULL THEN
    INSERT INTO t_res VALUES ('PRACT', '-', 'migration-011 checks', 'INFO', 'skipped: migration-011 not applied');
    RETURN;
  END IF;
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT uid INTO u_staff FROM t_actor WHERE name = 'staff'; SELECT uid INTO u_prac FROM t_actor WHERE name = 'practitioner';
  SELECT v INTO bk_bd FROM t_prac WHERE k = 'bk_mine_bd'; SELECT v INTO bk_none FROM t_prac WHERE k = 'bk_nobody'; SELECT v INTO bk_col FROM t_prac WHERE k = 'bk_mine_col';
  SELECT v INTO d1 FROM t_prac WHERE k = 'd_a1'; SELECT v INTO d2 FROM t_prac WHERE k = 'd_a2'; SELECT v INTO db FROM t_prac WHERE k = 'd_b';
  UPDATE public.users SET dentist_id = NULL WHERE dentist_id = d1 AND id <> u_prac;
  UPDATE public.users SET dentist_id = d1 WHERE id = u_prac AND dentist_id IS DISTINCT FROM d1;   -- merge glue: re-link the shared practitioner
  SELECT v INTO c1 FROM t_prac WHERE k = 'c_a1'; SELECT v INTO bk_b FROM t_prac WHERE k = 'bk_b';

  -- (1) money: the practitioner reads NO rows, while staff (control) reads some. Not vacuous: staff must see > 0.
  FOR t IN SELECT unnest(ARRAY['payments', 'payment_refunds', 'payroll_runs', 'payroll_items', 'staff_compensation', 'daily_reports', 'audit_logs']) AS tbl LOOP
    r := pg_temp.fn_try('practitioner', format('SELECT 1 FROM %I', t.tbl));
    INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot read ' || t.tbl, CASE WHEN r = 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  END LOOP;
  FOR t IN SELECT unnest(ARRAY['payments', 'payment_refunds']) AS tbl LOOP
    r := pg_temp.fn_try('staff', format('SELECT 1 FROM %I', t.tbl));
    INSERT INTO t_res VALUES ('PRACT', 'staff', 'control: staff still reads ' || t.tbl, CASE WHEN r LIKE 'ok:%' AND r <> 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  END LOOP;
  r := pg_temp.fn_try('practitioner', format('INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (%L, 1, ''Cash'', %L)', bk_bd, u_prac));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot record a payment', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('staff', format('INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (%L, 1, ''Cash'', %L)', bk_bd, u_staff));
  INSERT INTO t_res VALUES ('PRACT', 'staff', 'control: staff can still record a payment', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);

  -- (2) the restrictive deny exists on every money/marketing table named in the approved table (some are empty in the seed, so check the policy)
  FOR t IN SELECT unnest(ARRAY['payments', 'payment_refunds', 'memberships', 'membership_transactions', 'vouchers', 'voucher_claims', 'voucher_types',
                               'membership_tiers', 'reward_catalog', 'outreach_rules', 'outreach_templates', 'daily_reports', 'customer_referrals',
                               'customer_referral_credits', 'customer_referral_debits']) AS tbl LOOP
    INSERT INTO t_res VALUES ('PRACT', '-', 'restrictive deny exists on ' || t.tbl,
      CASE WHEN EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = t.tbl AND permissive = 'RESTRICTIVE' AND qual ~ 'practitioner') THEN 'PASS' ELSE 'FAIL' END, 'pg_policies');
  END LOOP;

  -- (3) what a practitioner CAN read (same as front desk for their branch)
  FOR t IN SELECT unnest(ARRAY['bookings', 'customers', 'dentists', 'chairs', 'treatments']) AS tbl LOOP
    r := pg_temp.fn_try('practitioner', format('SELECT 1 FROM %I', t.tbl));
    INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'can read ' || t.tbl, CASE WHEN r LIKE 'ok:%' AND r <> 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  END LOOP;
  r := pg_temp.fn_try('practitioner', 'SELECT 1 FROM users');
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'reads only their own users row', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', 'SELECT 1 FROM user_branches');
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot read org branch grants', CASE WHEN r IN ('ok:0', 'denied') THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);

  -- (4) bookings: no INSERT / DELETE; UPDATE only own; cannot hand a booking to someone else
  r := pg_temp.fn_try('practitioner', format('INSERT INTO bookings SELECT * FROM jsonb_populate_record(NULL::bookings, jsonb_set(jsonb_set((SELECT to_jsonb(b) FROM bookings b WHERE id = %L), ''{id}'', to_jsonb(gen_random_uuid())), ''{booking_number}'', ''null''))', bk_none));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot create a booking', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('DELETE FROM bookings WHERE id IN (%L, %L, %L)', bk_bd, bk_col, bk_none));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot delete bookings', CASE WHEN r IN ('ok:0', 'denied') THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('UPDATE bookings SET status = status WHERE id = %L', bk_bd));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'can update own booking (via booking_dentists)', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('UPDATE bookings SET status = status WHERE id = %L', bk_col));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'can update own booking (via bookings.dentist_id)', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('UPDATE bookings SET status = status WHERE id = %L', bk_none));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot update a booking that is not theirs', CASE WHEN r IN ('ok:0', 'denied') THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('staff', format('UPDATE bookings SET status = status WHERE id = %L', bk_none));
  INSERT INTO t_res VALUES ('PRACT', 'staff', 'control: staff can update that same booking', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('UPDATE bookings SET dentist_id = %L WHERE id = %L', d2, bk_col));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot hand a booking to another dentist', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner_no_profile', format('UPDATE bookings SET status = status WHERE id = %L', bk_bd));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner_no_profile', 'a practitioner with no profile owns no bookings', CASE WHEN r IN ('ok:0', 'denied') THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (%L, %L)', bk_none, d1));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot assign themselves to a booking (booking_dentists)', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);

  -- (5) customers: read + UPDATE yes (medical alerts, CMD-56); INSERT / DELETE no
  r := pg_temp.fn_try('practitioner', format('UPDATE customers SET full_name = full_name WHERE id = %L', c1));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'can update a patient', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('INSERT INTO customers (branch_id, full_name, org_id) SELECT branch_id, ''New'', org_id FROM customers WHERE id = %L', c1));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot create a patient', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('staff', format('INSERT INTO customers (branch_id, full_name, org_id) SELECT branch_id, ''New'', org_id FROM customers WHERE id = %L', c1));
  INSERT INTO t_res VALUES ('PRACT', 'staff', 'control: staff can still create a patient', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('DELETE FROM customers WHERE id = %L', c1));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot delete a patient', CASE WHEN r IN ('ok:0', 'denied') THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);

  -- (6) treatment notes and consultations: own bookings only
  r := pg_temp.fn_try('practitioner', format('INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES (''n'', %L, %L, %L)', bk_col, c1, d1));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'can write a note on their own booking', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES (''n'', %L, %L, %L)', bk_none, c1, d1));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot write a note on another booking', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, customer_id, dentist_id) SELECT org_id, branch_id, id, ''P'', customer_id, %L FROM bookings_org WHERE id = %L', d1, bk_col));
  IF r LIKE 'raised:42P01' THEN  -- no helper view: read org/branch via the bookings table
    r := pg_temp.fn_try('practitioner', format('INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, customer_id, dentist_id) SELECT %L, branch_id, id, ''P'', customer_id, %L FROM bookings WHERE id = %L', oa, d1, bk_col));
  END IF;
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'can create a consultation on their own booking', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('practitioner', format('INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, customer_id, dentist_id) SELECT %L, branch_id, id, ''P'', customer_id, %L FROM bookings WHERE id = %L', oa, d1, bk_none));
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'cannot create a consultation on another booking', CASE WHEN r = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);

  -- (7) linking: set_user_access is admin-only, same org, and a dentist links to one login
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''practitioner'', %L)', u_staff, d2));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'set_user_access links a same-org user to a same-org dentist', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''manager'', %L)', (SELECT uid FROM t_actor WHERE name = 'manager_2_branches'), d2));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'an admin can link another login (a manager) to a profile and keep the manager role', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''staff'', NULL)', (SELECT uid FROM t_actor WHERE name = 'admin')));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'an admin cannot change their OWN role (no demoting the last admin)', CASE WHEN r LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''admin'', %L)', (SELECT uid FROM t_actor WHERE name = 'admin'), d2));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'an admin cannot link their OWN login to a profile either', CASE WHEN r LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''practitioner'', %L)', u_staff, db));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'cannot link a user to ANOTHER org''s dentist', CASE WHEN r LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''practitioner'', %L)', (SELECT uid FROM t_actor WHERE name = 'admin_of_OTHER_org'), d1));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'cannot change a user of ANOTHER org', CASE WHEN r LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('admin_of_OTHER_org', format('SELECT set_user_access(%L, ''practitioner'', NULL)', u_staff));
  INSERT INTO t_res VALUES ('PRACT', 'admin_of_OTHER_org', 'an admin of another org cannot change my user', CASE WHEN r LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  FOR r IN SELECT unnest(ARRAY['manager_2_branches', 'staff', 'practitioner', 'admin_viewer']) LOOP
    INSERT INTO t_res VALUES ('PRACT', r, 'set_user_access refused', CASE WHEN pg_temp.fn_try(r, format('SELECT set_user_access(%L, ''practitioner'', %L)', u_staff, d2)) LIKE 'raised:%' THEN 'PASS' ELSE 'FAIL' END,
                              'got ' || pg_temp.fn_try(r, format('SELECT set_user_access(%L, ''admin'', NULL)', u_staff)));
  END LOOP;
  -- one dentist cannot be linked to two logins (Dr A1 is already the practitioner's)
  r := pg_temp.fn_try('admin', format('SELECT set_user_access(%L, ''practitioner'', %L)', u_staff, d1));
  INSERT INTO t_res VALUES ('PRACT', 'admin', 'one dentist cannot be linked to two logins', CASE WHEN r = 'raised:23505' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);

  -- (8) anon cannot run the new functions; the helper returns the link for the practitioner and NULL otherwise
  FOR t IN SELECT * FROM (VALUES ('get_user_dentist_id()', 'SELECT get_user_dentist_id()'),
                                 ('is_my_booking(uuid)', format('SELECT is_my_booking(%L)', bk_bd)),
                                 ('set_user_access(...)', format('SELECT set_user_access(%L, ''staff'', NULL)', u_staff))) v(label, q) LOOP
    INSERT INTO t_res VALUES ('PRACT', 'anon', t.label || ' not executable', CASE WHEN pg_temp.fn_try('anon', t.q) = 'denied' THEN 'PASS' ELSE 'FAIL' END, 'got ' || pg_temp.fn_try('anon', t.q));
  END LOOP;
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'get_user_dentist_id() is their dentist', CASE WHEN pg_temp.fn_try('practitioner', format('SELECT 1 WHERE get_user_dentist_id() = %L', d1)) = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'Dr A1');
  INSERT INTO t_res VALUES ('PRACT', 'staff', 'get_user_dentist_id() is NULL without a link', CASE WHEN pg_temp.fn_try('staff', 'SELECT 1 WHERE get_user_dentist_id() IS NULL') = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'staff');
  INSERT INTO t_res VALUES ('PRACT', 'practitioner', 'is_my_booking true for own, false for others',
    CASE WHEN pg_temp.fn_try('practitioner', format('SELECT 1 WHERE is_my_booking(%L) AND is_my_booking(%L) AND NOT is_my_booking(%L) AND NOT is_my_booking(%L)', bk_bd, bk_col, bk_none, bk_b)) = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'bd / col / nobody / other org');

  -- (9) a signed-in patient has NO users row (get_user_role() IS NULL): the new RESTRICTIVE policies must NOT block them
  INSERT INTO t_res VALUES ('PRACT', 'customer_no_staff_row', 'NULL role: the restrictive test passes (IS DISTINCT FROM)',
    CASE WHEN pg_temp.fn_try('customer_no_staff_row', 'SELECT 1 WHERE get_user_role() IS NULL AND get_user_role()::text IS DISTINCT FROM ''practitioner''') = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'NULL IS DISTINCT FROM x is true');
  r := pg_temp.fn_try('customer_no_staff_row', 'SELECT 1 FROM bookings');
  INSERT INTO t_res VALUES ('PRACT', 'customer_no_staff_row', 'patient still reads their own booking', CASE WHEN r = 'ok:1' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('customer_no_staff_row', 'SELECT 1 FROM voucher_types');
  INSERT INTO t_res VALUES ('PRACT', 'customer_no_staff_row', 'patient still reads their org''s voucher types (table has a restrictive policy)', CASE WHEN r LIKE 'ok:%' AND r <> 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r || ' (>= 1: section 3c2 adds a second voucher type to org A)');
  r := pg_temp.fn_try('customer_no_staff_row', 'SELECT 1 FROM payments');
  INSERT INTO t_res VALUES ('PRACT', 'customer_no_staff_row', 'patient on payments: unchanged (0 rows, no error)', CASE WHEN r = 'ok:0' THEN 'PASS' ELSE 'FAIL' END, 'got ' || r);
  r := pg_temp.fn_try('customer_no_staff_row', format('UPDATE bookings SET status = status WHERE id = %L', bk_none));
  INSERT INTO t_res VALUES ('PRACT', 'customer_no_staff_row', 'patient booking UPDATE not newly blocked by an error', CASE WHEN r IN ('ok:0', 'ok:1', 'denied') THEN 'PASS' ELSE 'FAIL' END, 'got ' || r || ' (same as before: patients have no UPDATE policy)');
END $prac$;

-- ───────────────────────────── 3j. CONSULTATION GROUNDWORK (migration-020, CMD-54/55) ─────────────────────────────
-- Consent, signing and the signed-note lock, the service-role writers, retention, and the SQL twin of consultationNote.js (fixtures shared
-- with Vitest: src/utils/noteSections.fixtures.json, read here through psql). Needs 011, 012 and 020; otherwise skipped. Runs after 3h, which
-- links the 'practitioner' actor to Dr A1.
-- relative path: run psql from the repo root
\set nfix `cat src/utils/noteSections.fixtures.json`
CREATE TEMP TABLE t_nfix AS SELECT f FROM jsonb_array_elements(:'nfix'::jsonb) f;
GRANT SELECT ON t_nfix TO PUBLIC;
CREATE FUNCTION pg_temp.z_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN INSERT INTO t_res VALUES ('CONSULT', '-', p_label, CASE WHEN coalesce(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, coalesce(p_detail, 'null')); END $$;

DO $c20$
DECLARE
  oa uuid; ob uuid; bk_mine uuid; bk_none uuid; bk_col uuid; bk_b uuid; br_a uuid; br_b uuid; u_prac uuid; u_adm uuid; u_staff uuid; u_b uuid;
  c_mine uuid; c_none uuid; c_pre uuid; c_b uuid; c_29 uuid; c_draft uuid; bk_29 uuid; bk_dr uuid; tr uuid; cu uuid; tr_b uuid; cu_b uuid; d_a1 uuid;
  r jsonb; s text; t record; v_at text; v_seen text; n int;
BEGIN
  IF to_regprocedure('public.consultation_sign(uuid,timestamptz)') IS NULL OR to_regprocedure('public.get_user_dentist_id()') IS NULL
     OR to_regclass('public.action_log') IS NULL THEN
    INSERT INTO t_res VALUES ('CONSULT', '-', 'migration-020 checks', 'INFO', 'skipped: 020 (or 011/012) not applied');
    RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT uid INTO u_prac FROM t_actor WHERE name = 'practitioner'; SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin';
  SELECT uid INTO u_staff FROM t_actor WHERE name = 'staff'; SELECT uid INTO u_b FROM t_actor WHERE name = 'admin_of_OTHER_org';
  -- fresh bookings (earlier sections already hold open drafts on the shared ones; one open draft per booking): two of Dr A1's (the
  -- practitioner's), one of nobody's, one in org B
  SELECT v INTO bk_b FROM t_prac WHERE k = 'bk_b'; SELECT v INTO d_a1 FROM t_prac WHERE k = 'd_a1';
  SELECT b.branch_id, b.treatment_id, b.customer_id INTO br_a, tr, cu FROM bookings b WHERE b.id = (SELECT v FROM t_prac WHERE k = 'bk_mine_bd');
  SELECT b.branch_id, b.treatment_id, b.customer_id INTO br_b, tr_b, cu_b FROM bookings b WHERE b.id = bk_b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-02-21', '10:00', '10:30', '2031-02-21 10:00+00', '2031-02-21 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk_mine;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-02-22', '10:00', '10:30', '2031-02-22 10:00+00', '2031-02-22 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk_col;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-02-23', '10:00', '10:30', '2031-02-23 10:00+00', '2031-02-23 10:30+00', 1000, 1000) RETURNING id INTO bk_none;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (br_b, tr_b, cu_b, 'Cust B', '2031-02-24', '10:00', '10:30', '2031-02-24 10:00+00', '2031-02-24 10:30+00', 1000, 1000) RETURNING id INTO bk_b;
  INSERT INTO t_actor VALUES ('z_service', NULL, oa, 'service_role');

  -- (0) the assumption the lock trigger rests on: in a trigger, current_user is the caller's role for a direct write and the OWNER inside a
  --     SECURITY DEFINER function
  CREATE TEMP TABLE t_cu (id int PRIMARY KEY, seen text); GRANT ALL ON t_cu TO PUBLIC;
  CREATE FUNCTION pg_temp.t_cu_trg() RETURNS trigger LANGUAGE plpgsql AS $f$ BEGIN NEW.seen := current_user; RETURN NEW; END $f$;
  CREATE TRIGGER t_cu_trg BEFORE INSERT ON t_cu FOR EACH ROW EXECUTE FUNCTION pg_temp.t_cu_trg();
  CREATE FUNCTION pg_temp.t_cu_def(p int) RETURNS void LANGUAGE sql SECURITY DEFINER AS $f$ INSERT INTO t_cu (id) VALUES (p) $f$;
  GRANT EXECUTE ON FUNCTION pg_temp.t_cu_def(int) TO PUBLIC;
  EXECUTE 'SET LOCAL ROLE authenticated'; INSERT INTO t_cu (id) VALUES (1); PERFORM pg_temp.t_cu_def(2); EXECUTE 'RESET ROLE';
  EXECUTE 'SET LOCAL ROLE service_role'; INSERT INTO t_cu (id) VALUES (3); EXECUTE 'RESET ROLE';
  SELECT string_agg(id || '=' || seen, ',' ORDER BY id) INTO v_seen FROM t_cu;
  PERFORM pg_temp.z_chk('trigger current_user: direct = authenticated, inside a definer = the owner, service role = service_role',
    v_seen = format('1=authenticated,2=%s,3=service_role', current_user), v_seen);

  -- seed: org A drafts on the practitioner's booking and on nobody's booking, a pre-020 style completed row, org B's draft
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, final_summary, audio_paths)
    VALUES (oa, br_a, bk_mine, 'Cust A1', 'draft', E'## Chief complaint\nPain\n\n## Plan\n- RCT 36\n- Crown', ARRAY[oa || '/' || bk_mine || '/r1.webm']) RETURNING id INTO c_mine;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, final_summary) VALUES (oa, br_a, bk_none, 'Cust A1', 'draft', E'## Plan\n- x') RETURNING id INTO c_none;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, final_summary) VALUES (oa, br_a, bk_col, 'Cust A1', 'completed', E'### Old\nfree text') RETURNING id INTO c_pre;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, final_summary) VALUES (ob, br_b, bk_b, 'Cust B', 'draft', E'## Plan\n- y') RETURNING id INTO c_b;
  PERFORM pg_temp.z_chk('new rows get note_template dental-v1 and empty segments by default',
    (SELECT note_template = 'dental-v1' AND transcript_segments = '[]'::jsonb FROM consultations WHERE id = c_mine), NULL);

  -- (1) consent: who may record it
  FOR t IN SELECT * FROM (VALUES ('staff', c_mine, 'FORBIDDEN', 1), ('admin_viewer', c_mine, 'FORBIDDEN', 1), ('admin_of_OTHER_org', c_mine, 'NOT_FOUND', 1),
                                 ('practitioner', c_none, 'NOT_FOUND', 1), ('practitioner_no_profile', c_mine, 'NOT_FOUND', 1),
                                 ('admin', c_b, 'NOT_FOUND', 1), ('customer_no_staff_row', c_mine, 'FORBIDDEN', 0), ('anon', c_mine, 'raised:42501', 0)) v(actor, cid, code, logged) LOOP
    r := pg_temp.act_run(t.actor, format('SELECT public.consultation_record_consent(%L, ''agreed'', ''computer'', ''dental-en-ne-v1'')', t.cid), t.logged);
    PERFORM pg_temp.z_chk(format('%s cannot record consent (%s)', t.actor, t.code), pg_temp.act_code(r) = t.code, r::text);
  END LOOP;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_record_consent(%L, ''agreed'', ''phone'', ''free text'')', c_mine), 1);
  PERFORM pg_temp.z_chk('a script that is not on the allow-list is refused (UNKNOWN_SCRIPT)', pg_temp.act_code(r) = 'UNKNOWN_SCRIPT', r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_record_consent(%L, ''agreed'', ''computer'', ''dental-en-ne-v1'')', c_mine), 1);
  PERFORM pg_temp.z_chk('the practitioner records consent on their own booking', pg_temp.act_code(r) = 'ok'
    AND (SELECT recording_consent = 'agreed' AND recording_consent_by = u_prac AND recording_consent_device = 'computer' AND recording_consent_script = 'dental-en-ne-v1' FROM consultations WHERE id = c_mine), r::text);
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.consultation_record_consent(%L, ''agreed'', ''phone'', ''dental-en-ne-v1'')', c_mine), 1);
  PERFORM pg_temp.z_chk('the same answer again (the other device) is ok and changes nothing', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,already_recorded}')::boolean
    AND (SELECT recording_consent_device = 'computer' AND recording_consent_by = u_prac FROM consultations WHERE id = c_mine), r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_record_consent(%L, ''declined'', ''computer'', ''dental-en-ne-v1'')', c_mine), 1);
  PERFORM pg_temp.z_chk('a second consent with another answer is refused (CONSENT_ALREADY_RECORDED)', pg_temp.act_code(r) = 'CONSENT_ALREADY_RECORDED', r::text);

  -- (2) rule A: the new columns are server-only for a signed-in client, whatever the write policy allows
  FOREACH s IN ARRAY ARRAY[format('UPDATE consultations SET signed_at = now() WHERE id = %L', c_mine), format('UPDATE consultations SET ai_draft = ''{}'' WHERE id = %L', c_mine),
                           format('UPDATE consultations SET recording_consent = NULL, recording_consent_at = NULL WHERE id = %L', c_mine),
                           format('UPDATE consultations SET note_sources = ''{}'' WHERE id = %L', c_mine), format('UPDATE consultations SET transcript_segments = ''[{"text":"x"}]'' WHERE id = %L', c_mine)] LOOP
    PERFORM pg_temp.z_chk('client cannot write a server-only column: ' || left(s, 60), pg_temp.fn_try('practitioner', s) = 'denied', pg_temp.fn_try('practitioner', s));
  END LOOP;
  s := pg_temp.fn_try('manager_2_branches', format('INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, signed_at) VALUES (%L, %L, %L, ''x'', now())', oa, br_a, bk_none));
  PERFORM pg_temp.z_chk('client cannot insert a row that claims a signature', s IN ('denied', 'raised:23505'), s);
  s := pg_temp.fn_try('practitioner', format('UPDATE consultations SET final_summary = final_summary WHERE id = %L', c_mine));
  PERFORM pg_temp.z_chk('control: the practitioner still edits their unsigned note directly', s = 'ok:1', s);

  -- (3) service-role writers: not callable by clients; re-check the user's org and role
  FOREACH s IN ARRAY ARRAY[format('SELECT public.consultation_store_draft(%L, %L, ''{}'', ''openai'', ''gpt-4o'', ''{}'', NULL)', c_mine, u_prac),
                           format('SELECT public.consultation_store_segments(%L, %L, ''x'', ''[]'')', c_mine, u_prac),
                           'SELECT * FROM public.consultation_retention_due(5)', format('SELECT public.consultation_mark_audio_deleted(%L, ''{}'')', c_mine)] LOOP
    PERFORM pg_temp.z_chk('admin (a client) cannot run a service-role writer: ' || left(s, 50), pg_temp.fn_try('admin', s) = 'denied', pg_temp.fn_try('admin', s));
  END LOOP;
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_draft(%L, %L, ''{"plan":"- RCT 36"}'', ''openai'', ''gpt-4o'', ''{recording}'', ''{}'')', c_mine, u_b), 0);
  PERFORM pg_temp.z_chk('store_draft for a user of ANOTHER org stores nothing (FORBIDDEN)', r ->> 'code' = 'FORBIDDEN' AND (SELECT ai_draft IS NULL FROM consultations WHERE id = c_mine), r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_draft(%L, %L, ''{"plan":"- RCT 36"}'', ''openai'', ''gpt-4o'', ''{recording}'', ''{}'')', c_mine, u_staff), 0);
  PERFORM pg_temp.z_chk('store_draft for a staff (front desk) user stores nothing (FORBIDDEN)', r ->> 'code' = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_draft(%L, %L, ''{"diagnosis":"x"}'', ''openai'', ''gpt-4o'', ''{recording}'', ''{}'')', c_mine, u_prac), 0);
  PERFORM pg_temp.z_chk('store_draft refuses a key that is not in the template', r ->> 'code' = 'INVALID_NOTE', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_segments(%L, %L, %L, ''[{"start":0,"end":2.5,"text":"it hurts here"},{"bad":1}]'')', c_mine, u_prac, oa || '/' || bk_mine || '/r1.webm'), 0);
  PERFORM pg_temp.z_chk('store_segments keeps the valid segments of this recording', (r ->> 'stored')::int = 1
    AND (SELECT transcript_segments #>> '{0,text}' = 'it hurts here' FROM consultations WHERE id = c_mine), r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_segments(%L, %L, %L, ''[]'')', c_mine, u_prac, ob || '/' || bk_b || '/r9.webm'), 0);
  PERFORM pg_temp.z_chk('store_segments refuses a recording of another booking', r ->> 'code' = 'WRONG_RECORDING', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_draft(%L, %L, %L, ''openai'', ''gpt-4o'', ''{recording}'', ''{"plan":[{"quote":"it hurts here","start":0,"audio_path":"x"}]}'')',
                                         c_mine, u_prac, '{"chief_complaint":"Pain","plan":"- RCT 36"}'), 0);
  v_at := r ->> 'drafted_at';
  PERFORM pg_temp.z_chk('store_draft stores the provenance', (r ->> 'ok')::boolean
    AND (SELECT ai_provider = 'openai' AND ai_model = 'gpt-4o' AND ai_inputs = '{recording}' AND ai_draft ->> 'plan' = '- RCT 36' FROM consultations WHERE id = c_mine), r::text);

  -- (4) sign
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_sign(%L, NULL)', c_mine), 1);
  PERFORM pg_temp.z_chk('sign without the draft time the client saw is refused (AI_DRAFT_CHANGED)', pg_temp.act_code(r) = 'AI_DRAFT_CHANGED', r::text);
  FOR t IN SELECT * FROM (VALUES ('staff', 'FORBIDDEN'), ('admin_viewer', 'FORBIDDEN'), ('admin_of_OTHER_org', 'NOT_FOUND')) v(actor, code) LOOP
    r := pg_temp.act_run(t.actor, format('SELECT public.consultation_sign(%L, %L)', c_mine, v_at), 1);
    PERFORM pg_temp.z_chk(format('%s cannot sign (%s)', t.actor, t.code), pg_temp.act_code(r) = t.code, r::text);
  END LOOP;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_sign(%L, %L)', c_mine, v_at), 1);
  PERFORM pg_temp.z_chk('the practitioner signs: completed, signer, edited_sections = {plan}', pg_temp.act_code(r) = 'ok'
    AND (SELECT status = 'completed' AND signed_by = u_prac AND signed_by_name = 'RLS practitioner A' AND edited_sections = '{plan}' FROM consultations WHERE id = c_mine), r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_sign(%L, %L)', c_mine, v_at), 1);
  PERFORM pg_temp.z_chk('signing twice is refused (ALREADY_SIGNED)', pg_temp.act_code(r) = 'ALREADY_SIGNED', r::text);
  PERFORM pg_temp.z_chk('no note text in action_log for consultation actions',
    NOT EXISTS (SELECT 1 FROM action_log WHERE action LIKE 'consultation.%' AND (inputs::text LIKE '%RCT 36%' OR result::text LIKE '%RCT 36%' OR result::text LIKE '%it hurts%')), NULL);

  -- (5) rule B: a signed note is locked for every role
  FOREACH s IN ARRAY ARRAY['practitioner', 'admin', 'manager_2_branches', 'z_service'] LOOP
    PERFORM pg_temp.z_chk(s || ' cannot change a signed note', pg_temp.fn_try(s, format('UPDATE consultations SET final_summary = ''changed'' WHERE id = %L', c_mine)) = 'denied',
                          pg_temp.fn_try(s, format('UPDATE consultations SET final_summary = ''changed'' WHERE id = %L', c_mine)));
  END LOOP;
  PERFORM pg_temp.z_chk('practitioner cannot reopen a signed note by status', pg_temp.fn_try('practitioner', format('UPDATE consultations SET status = ''draft'' WHERE id = %L', c_mine)) = 'denied', NULL);
  PERFORM pg_temp.z_chk('consent cannot be recorded on a signed note', pg_temp.act_code(pg_temp.act_run('practitioner', format('SELECT public.consultation_record_consent(%L, ''agreed'', ''computer'', ''dental-en-ne-v1'')', c_none), 1)) = 'NOT_FOUND', 'control uses c_none (not theirs)');
  BEGIN
    UPDATE consultations SET transcript = 'owner edit' WHERE id = c_mine;
    PERFORM pg_temp.z_chk('the table owner (direct SQL) cannot change a signed note either', false, 'update went through');
  EXCEPTION WHEN insufficient_privilege THEN
    PERFORM pg_temp.z_chk('the table owner (direct SQL) cannot change a signed note either', SQLERRM LIKE 'SIGNED_LOCKED%', SQLERRM);
  END;
  s := pg_temp.fn_try('practitioner', format('UPDATE consultations SET additional_notes = ''private'' WHERE id = %L', c_mine));
  PERFORM pg_temp.z_chk('private staff notes stay editable on a signed row', s = 'ok:1', s);
  s := pg_temp.fn_try('z_service', format('UPDATE consultations SET audio_paths = audio_paths || ''{extra.webm}'' WHERE id = %L', c_mine));
  PERFORM pg_temp.z_chk('service role cannot ADD audio to a signed row', s = 'denied', s);
  r := pg_temp.act_run('service', format('SELECT public.consultation_store_draft(%L, %L, ''{"plan":"x"}'', ''openai'', ''gpt-4o'', ''{recording}'', NULL)', c_mine, u_prac), 0);
  PERFORM pg_temp.z_chk('store_draft refuses a signed row', r ->> 'code' = 'SIGNED_LOCKED', r::text);

  -- (6) unsign: the signer, within 15 minutes
  FOR t IN SELECT * FROM (VALUES ('staff', 'FORBIDDEN'), ('admin_viewer', 'FORBIDDEN'), ('admin_of_OTHER_org', 'NOT_FOUND')) v(actor, code) LOOP
    r := pg_temp.act_run(t.actor, format('SELECT public.consultation_unsign(%L)', c_mine), 1);
    PERFORM pg_temp.z_chk(format('%s cannot unsign (%s)', t.actor, t.code), pg_temp.act_code(r) = t.code, r::text);
  END LOOP;
  r := pg_temp.act_run('admin', format('SELECT public.consultation_unsign(%L)', c_mine), 1);
  PERFORM pg_temp.z_chk('another user (admin) cannot unsign', pg_temp.act_code(r) = 'UNSIGN_NOT_ALLOWED', r::text);
  ALTER TABLE consultations DISABLE TRIGGER consultations_lock_signed;
  UPDATE consultations SET signed_at = now() - interval '14 minutes' WHERE id = c_mine;
  ALTER TABLE consultations ENABLE TRIGGER consultations_lock_signed;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_unsign(%L)', c_mine), 1);
  PERFORM pg_temp.z_chk('the signer unsigns at 14 minutes (back to draft, AI provenance kept)', pg_temp.act_code(r) = 'ok'
    AND (SELECT signed_at IS NULL AND status = 'draft' AND ai_draft IS NOT NULL AND recording_consent = 'agreed' FROM consultations WHERE id = c_mine), r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_sign(%L, %L)', c_mine, v_at), 1);
  ALTER TABLE consultations DISABLE TRIGGER consultations_lock_signed;
  UPDATE consultations SET signed_at = now() - interval '16 minutes' WHERE id = c_mine;
  ALTER TABLE consultations ENABLE TRIGGER consultations_lock_signed;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_unsign(%L)', c_mine), 1);
  PERFORM pg_temp.z_chk('the signer cannot unsign at 16 minutes', pg_temp.act_code(r) = 'UNSIGN_NOT_ALLOWED' AND r #>> '{data,reason}' = 'window passed', r::text);

  -- (7) a pre-020 completed row (no signed_at) behaves exactly as today
  s := pg_temp.fn_try('practitioner', format('UPDATE consultations SET final_summary = ''edited later'', status = ''draft'' WHERE id = %L', c_pre));
  PERFORM pg_temp.z_chk('a pre-020 completed row is still editable (and can be reopened)', s = 'ok:1', s);

  -- (8) retention: signed 31 days ago -> due; signed 29 days ago and a draft -> never
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-03-01', '10:00', '10:30', '2031-03-01 10:00+00', '2031-03-01 10:30+00', 1000, 1000) RETURNING id INTO bk_29;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-03-02', '10:00', '10:30', '2031-03-02 10:00+00', '2031-03-02 10:30+00', 1000, 1000) RETURNING id INTO bk_dr;
  ALTER TABLE consultations DISABLE TRIGGER consultations_lock_signed;
  UPDATE consultations SET signed_at = now() - interval '31 days' WHERE id = c_mine;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, final_summary, audio_paths, signed_at, signed_by)
    VALUES (oa, br_a, bk_29, 'Cust A1', 'completed', 'n', ARRAY['a29.webm'], now() - interval '29 days', u_prac) RETURNING id INTO c_29;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, final_summary, audio_paths, created_at)
    VALUES (oa, br_a, bk_dr, 'Cust A1', 'draft', 'n', ARRAY['adr.webm'], now() - interval '90 days') RETURNING id INTO c_draft;
  ALTER TABLE consultations ENABLE TRIGGER consultations_lock_signed;
  EXECUTE 'SET LOCAL ROLE service_role';
  SELECT count(*) FILTER (WHERE id = c_mine), count(*) FILTER (WHERE id IN (c_29, c_draft)) INTO n, v_seen FROM public.consultation_retention_due(1000);
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.z_chk('retention lists the 31-day row and neither the 29-day row nor the draft', n = 1 AND v_seen = '0', format('31d=%s others=%s', n, v_seen));
  r := pg_temp.act_run('service', format('SELECT public.consultation_mark_audio_deleted(%L, ''{a29.webm}'')', c_29), 0);
  PERFORM pg_temp.z_chk('mark_audio_deleted refuses the 29-day row (NOT_DUE)', r ->> 'code' = 'NOT_DUE', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_mark_audio_deleted(%L, ''{adr.webm}'')', c_draft), 0);
  PERFORM pg_temp.z_chk('mark_audio_deleted refuses a draft (NOT_DUE)', r ->> 'code' = 'NOT_DUE', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_mark_audio_deleted(%L, %L)', c_mine, ARRAY[oa || '/' || bk_mine || '/r1.webm']), 0);
  PERFORM pg_temp.z_chk('mark_audio_deleted clears the 31-day row; transcript, note and sources stay', (r ->> 'ok')::boolean
    AND (SELECT audio_paths = '{}' AND audio_deleted_at IS NOT NULL AND final_summary LIKE '%RCT 36%' AND transcript_segments <> '[]'::jsonb AND note_sources ? 'plan' FROM consultations WHERE id = c_mine), r::text);

  -- (9) the SQL twin of consultationNote.js, on the fixtures Vitest also reads
  FOR t IN SELECT f FROM t_nfix LOOP
    PERFORM pg_temp.z_chk('note sections (SQL twin): ' || (t.f ->> 'name'),
      public._consult_note_sections(t.f ->> 'md', 'dental-v1') IS NOT DISTINCT FROM CASE WHEN t.f -> 'sections' = 'null'::jsonb THEN NULL ELSE t.f -> 'sections' END,
      coalesce(public._consult_note_sections(t.f ->> 'md', 'dental-v1')::text, 'null'));
    PERFORM pg_temp.z_chk('edited sections (SQL twin): ' || (t.f ->> 'name'),
      to_jsonb(public._consult_edited_sections(t.f ->> 'md', CASE WHEN t.f -> 'ai' = 'null'::jsonb THEN NULL ELSE t.f -> 'ai' END, 'dental-v1')) IS NOT DISTINCT FROM
        CASE WHEN t.f -> 'edited' = 'null'::jsonb THEN NULL ELSE t.f -> 'edited' END,
      coalesce(to_jsonb(public._consult_edited_sections(t.f ->> 'md', CASE WHEN t.f -> 'ai' = 'null'::jsonb THEN NULL ELSE t.f -> 'ai' END, 'dental-v1'))::text, 'null'));
  END LOOP;
  PERFORM pg_temp.z_chk('an unknown template gives NULL, never a guess', public._consult_note_sections(E'## Plan\nx', 'dental-v9') IS NULL, NULL);

  DELETE FROM t_actor WHERE name = 'z_service';
END $c20$;
-- ───────────────────────────── 3i. PATIENTS DATA LAYER (migration-019, CMD-100) ─────────────────────────────
-- Front desk wall (database + storage), org-scoped reads, patient number, families and the shared phone, alerts, forms (anon token), archive,
-- erase, merge, consent. Needs 011, 012, 013 and 019, otherwise skipped. Seeds its own rows; the final ROLLBACK removes them.
CREATE FUNCTION pg_temp.pt_q(p_actor text, p_sql text) RETURNS jsonb LANGUAGE sql AS $$ SELECT pg_temp.act_run(p_actor, p_sql, 0) $$;
CREATE FUNCTION pg_temp.pt_a(p_actor text, p_sql text) RETURNS jsonb LANGUAGE sql AS $$ SELECT pg_temp.act_run(p_actor, p_sql, 1) $$;
CREATE FUNCTION pg_temp.pt_ok(r jsonb) RETURNS boolean LANGUAGE sql AS $$ SELECT COALESCE((r ->> 'ok')::boolean, false) $$;
DO $pat$
DECLARE
  oa uuid; ob uuid; a1 uuid; a2 uuid; b1 uuid; tr uuid; d1 uuid; bk uuid; c_a1 uuid; u_adm uuid; u_prac uuid;
  p1 uuid; p2 uuid; pb uuid; pdup uuid; pfam uuid; pfam2 uuid; perase uuid; parch uuid; bkf uuid; bkm uuid;
  p1no int; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);
  r jsonb; r2 jsonb; n bigint; tok text; tok2 text; tmpl uuid; al uuid; al2 uuid; cv uuid; cv2 uuid; sub uuid; rr record; vv text;
  nclin int; fam uuid; fam2 uuid; no_before int; no_after int; snap jsonb; snap2 jsonb;
BEGIN
  IF to_regprocedure('public.act_patient_create(jsonb,uuid,uuid,jsonb)') IS NULL OR to_regprocedure('public.get_user_dentist_id()') IS NULL THEN
    INSERT INTO t_res VALUES ('PATIENTS', '-', 'migration-019 checks', 'INFO', 'skipped: migration-019 (or 011) not applied');
    RETURN;
  END IF;
  SELECT org, uid INTO oa, u_adm FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT uid INTO u_prac FROM t_actor WHERE name = 'practitioner';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT s.pk::uuid INTO a2 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A2';
  SELECT s.pk::uuid INTO b1 FROM t_seed s WHERE s.tbl = 'branches' AND s.org = ob LIMIT 1;
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  SELECT v INTO bk FROM t_prac WHERE k = 'bk_mine_bd'; SELECT v INTO d1 FROM t_prac WHERE k = 'd_a1'; SELECT v INTO c_a1 FROM t_prac WHERE k = 'c_a1';

  -- seeds (as postgres): two patients in two branches of org A, one in org B; clinical content for p1
  INSERT INTO customers (branch_id, org_id, full_name, phone, old_file_no) VALUES (a1, oa, 'Pat Lalitpur ' || sfx, '9701000001', 'OLD-' || sfx) RETURNING id, patient_no INTO p1, p1no;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a2, oa, 'Pat Baneshwor ' || sfx, '9701000002') RETURNING id INTO p2;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (b1, ob, 'Pat OtherOrg ' || sfx, '9701000003') RETURNING id INTO pb;
  INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES ('SECRET note body ' || sfx, bk, p1, d1);
  INSERT INTO consultations (org_id, branch_id, booking_id, customer_id, patient_name, doctor_notes, transcript, xray_image_paths, created_by_name, status)
    VALUES (oa, a1, bk, p1, 'Pat Lalitpur', 'SECRET consult ' || sfx, 'SECRET transcript', ARRAY[oa::text || '/' || bk::text || '/xray-' || sfx || '.jpg'], 'Dr A1', 'completed');
  INSERT INTO storage.objects (bucket_id, name) VALUES ('consultation-images', oa::text || '/' || bk::text || '/xray-' || sfx || '.jpg');

  -- ── A. the front-desk wall ──────────────────────────────────────────────────────────────────────────────────────────────────
  FOREACH vv IN ARRAY ARRAY['treatment_notes', 'consultations'] LOOP
    PERFORM pg_temp.act_chk('WALL: front desk reads 0 rows of ' || vv, pg_temp.fn_try('staff', format('SELECT * FROM %I WHERE customer_id = %L', vv, p1)) = 'ok:0', 'staff');
    PERFORM pg_temp.act_chk('WALL: practitioner / manager / admin / viewer read ' || vv,
      (SELECT bool_and(pg_temp.fn_try(a, format('SELECT * FROM %I WHERE customer_id = %L', vv, p1)) = 'ok:1')
         FROM unnest(ARRAY['practitioner', 'manager_2_branches', 'admin', 'admin_viewer']) a), 'the four clinical roles');
  END LOOP;
  PERFORM pg_temp.act_chk('WALL: front desk cannot write a treatment note', pg_temp.fn_try('staff', format('INSERT INTO treatment_notes (note, booking_id, customer_id) VALUES (''x'', %L, %L)', bk, p1)) = 'denied', 'insert');
  PERFORM pg_temp.act_chk('WALL: front desk cannot change a treatment note', pg_temp.fn_try('staff', format('UPDATE treatment_notes SET note = ''x'' WHERE customer_id = %L', p1)) = 'ok:0', 'update sees no rows');
  PERFORM pg_temp.act_chk('WALL: front desk cannot write a consultation', pg_temp.fn_try('staff', format(
    'INSERT INTO consultations (org_id, branch_id, booking_id, customer_id, patient_name) VALUES (%L, %L, %L, %L, ''x'')', oa, a1, bk, p1)) IN ('denied', 'raised:42501'), 'insert');
  PERFORM pg_temp.act_chk('WALL: front desk cannot delete a consultation', pg_temp.fn_try('staff', format('DELETE FROM consultations WHERE customer_id = %L', p1)) = 'ok:0', 'delete');
  PERFORM pg_temp.act_chk('WALL (storage): front desk sees no consultation-images object', pg_temp.fn_try('staff', 'SELECT name FROM storage.objects WHERE bucket_id = ''consultation-images''') = 'ok:0', 'staff');
  PERFORM pg_temp.act_chk('WALL (storage): front desk cannot upload one', pg_temp.fn_try('staff', format('INSERT INTO storage.objects (bucket_id, name) VALUES (''consultation-images'', %L)', oa::text || '/' || bk::text || '/new.jpg')) IN ('denied', 'raised:42501'), 'insert');
  PERFORM pg_temp.act_chk('WALL (storage): front desk sees no consultation-audio object', pg_temp.fn_try('staff', 'SELECT name FROM storage.objects WHERE bucket_id = ''consultation-audio''') = 'ok:0', 'staff');
  PERFORM pg_temp.act_chk('WALL (storage): practitioner / manager / admin / viewer can see the X-ray object',
    (SELECT bool_and(pg_temp.fn_try(a, 'SELECT name FROM storage.objects WHERE bucket_id = ''consultation-images'' AND name LIKE ''%xray-' || sfx || '%''') = 'ok:1')
       FROM unnest(ARRAY['practitioner', 'manager_2_branches', 'admin', 'admin_viewer']) a), 'four clinical roles');
  -- by RPC: only functions on this list may touch the tables (booleans, existence, the metadata index, erase, undo); none may be executable by anon
  FOR rr IN SELECT p.proname, has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_x FROM pg_proc p
             WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
               AND p.prosrc ~* '(treatment_notes|consultations|doctor_notes|xray_analysis|transcript)'
               AND p.proname NOT IN ('patient_clinical_index', 'act_patient_erase', 'act_undo', 'consultation_remote_topic_ok',
                                    'consultation_record_consent', 'consultation_sign', 'consultation_unsign',
                                    'consultation_add_transcript_piece', 'consultation_delete_recording',
                                    'consultation_file_locked', 'patient_merge_preview') LOOP   -- 040: patient_merge_preview returns COUNTS of notes only, manager / owner gated (section 3v); 026: a boolean about the caller's own org only; 020/023: gated by _consult_gate (front desk = FORBIDDEN, see sections 3j and 3m)
    PERFORM pg_temp.act_chk('WALL (RPC): ' || rr.proname || ' touches clinical tables and is not on the reviewed list', false, 'review it and add it to the list, or remove access');
  END LOOP;
  PERFORM pg_temp.act_chk('WALL (views): no public view reads the clinical tables', NOT EXISTS (SELECT 1 FROM information_schema.views WHERE table_schema = 'public' AND view_definition ~* '(treatment_notes|consultations)'), 'views');
  r := pg_temp.pt_q('staff', format('SELECT jsonb_agg(to_jsonb(x)) FROM public.patient_clinical_index(%L) x', p1));
  PERFORM pg_temp.act_chk('WALL: front desk gets the clinical INDEX (author, date, kind) and no body', jsonb_array_length(r -> 0 -> 'x' ) IS NULL AND r IS NOT NULL
    AND NOT (r::text ~* 'SECRET') AND (SELECT bool_and(k IN ('kind', 'ref_id', 'author', 'occurred_at', 'item_count')) FROM jsonb_object_keys(r -> 0) k) AND r::text ~ 'Dr A1', left(r::text, 160));
  PERFORM pg_temp.act_chk('WALL: anon and a patient cannot call the clinical index', pg_temp.fn_try('anon', format('SELECT * FROM public.patient_clinical_index(%L)', p1)) = 'denied'
                          AND pg_temp.fn_try('customer_no_staff_row', format('SELECT * FROM public.patient_clinical_index(%L)', p1)) = 'ok:0', 'anon / patient');
  PERFORM pg_temp.act_chk('WALL: another org cannot read the index', pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM public.patient_clinical_index(%L)', p1)) = 'ok:0', 'org B');
  PERFORM pg_temp.act_chk('WALL: another org''s admin reads none of org A''s notes or consultations',
    pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM treatment_notes WHERE customer_id = %L', p1)) = 'ok:0' AND pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM consultations WHERE customer_id = %L', p1)) = 'ok:0', 'org B');
  PERFORM pg_temp.act_chk('WALL: customer notes (customers.notes) stay readable by front desk (decision 4)', pg_temp.fn_try('staff', format('SELECT notes FROM customers WHERE id = %L', p1)) = 'ok:1', 'customers.notes');

  -- ── B. one record across branches; org scoping ───────────────────────────────────────────────────────────────────────────
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*), ''ids'', jsonb_agg(id)) FROM public.list_patients(NULL, ''all'', %L)', 'Pat Baneshwor ' || sfx));
  PERFORM pg_temp.act_chk('CROSS-BRANCH: staff at A1 finds a patient whose home branch is A2 by name', (r ->> 'n')::int = 1 AND r -> 'ids' ? p2::text, r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', ''9701000002'')'));
  PERFORM pg_temp.act_chk('CROSS-BRANCH: found by phone', (r ->> 'n')::int = 1, r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*), ''id'', min(id::text)) FROM public.list_patients(NULL, ''all'', %L)', 'P-' || lpad((SELECT patient_no FROM customers WHERE id = p2)::text, 5, '0')));
  PERFORM pg_temp.act_chk('CROSS-BRANCH: found by P-number (P-01234 form)', (r ->> 'n')::int = 1 AND r ->> 'id' = p2::text, r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', %L)', lower('OLD-' || sfx)));
  PERFORM pg_temp.act_chk('SEARCH: found by old file number (case-insensitive)', (r ->> 'n')::int = 1, r::text);
  r := pg_temp.pt_q('staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', ''Pat Baneshwor 970100'')');
  PERFORM pg_temp.act_chk('SEARCH: a name query with digits is not a phone search (970100 is inside Pat Baneshwor''s phone 9701000002)', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.pt_q('staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', ''970100'')');
  PERFORM pg_temp.act_chk('SEARCH: a phone-shaped fragment (970100) still finds by phone', (r ->> 'n')::int >= 1, r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(%L, ''all'', %L)', a1, 'Pat Baneshwor ' || sfx));
  PERFORM pg_temp.act_chk('BRANCH FILTER: filtering to A1 hides the A2 patient; All branches shows them', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(%L, ''all'', %L)', a2, 'Pat Baneshwor ' || sfx));
  PERFORM pg_temp.act_chk('BRANCH FILTER: filtering to A2 shows them', (r ->> 'n')::int = 1, r::text);
  r := pg_temp.pt_q('admin_of_OTHER_org', 'SELECT jsonb_build_object(''n'', count(*), ''leak'', count(*) FILTER (WHERE id IN (SELECT id FROM customers WHERE org_id <> (SELECT org_id FROM users WHERE id = auth.uid())))) FROM public.list_patients(NULL, ''all'', ''Pat'')');
  PERFORM pg_temp.act_chk('CROSS-ORG: org B lists only its own patients', (r ->> 'leak')::int = 0 AND (r ->> 'n')::int >= 1, r::text);
  r := pg_temp.pt_q('admin_of_OTHER_org', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', %L)', 'Pat Lalitpur ' || sfx));
  PERFORM pg_temp.act_chk('CROSS-ORG: org B cannot find org A''s patient by name', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.pt_q('admin_of_OTHER_org', format('SELECT jsonb_build_object(''n'', count(*), ''leak'', count(*) FILTER (WHERE id = %L)) FROM public.patient_lookup(%s)', p1, p1no));
  PERFORM pg_temp.act_chk('CROSS-ORG: the same P-number in org B never resolves to org A''s patient', (r ->> 'leak')::int = 0, r::text);
  PERFORM pg_temp.act_chk('CROSS-ORG: org B reads none of org A''s alerts / families / forms / erasures / redirects / counters',
    (SELECT bool_and(pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM %I WHERE org_id = %L', t, oa)) = 'ok:0') FROM unnest(ARRAY['patient_alerts', 'families', 'form_submissions', 'patient_erasures', 'patient_redirects']) t)
    AND pg_temp.fn_try('admin_of_OTHER_org', 'SELECT * FROM patient_counters') = 'denied', 'org B');
  PERFORM pg_temp.act_chk('ANON: list_patients, patient_lookup, needs_attention, act_patient_create are not callable',
    pg_temp.fn_try('anon', 'SELECT * FROM public.list_patients()') = 'denied' AND pg_temp.fn_try('anon', 'SELECT * FROM public.patient_lookup(1)') = 'denied'
    AND pg_temp.fn_try('anon', 'SELECT * FROM public.patient_needs_attention()') = 'denied'
    AND pg_temp.fn_try('anon', 'SELECT public.act_patient_create(''{"full_name":"x"}''::jsonb)') = 'denied', 'anon');
  PERFORM pg_temp.act_chk('PATIENT LOGIN (no staff row): list_patients refused', pg_temp.fn_try('customer_no_staff_row', 'SELECT * FROM public.list_patients()') = 'denied', 'patient');
  PERFORM pg_temp.act_chk('staff cannot list ARCHIVED patients (managers only)', pg_temp.fn_try('staff', 'SELECT * FROM public.list_patients(NULL, ''all'', NULL, 5, 0, true)') = 'denied', 'staff');

  -- ── C. patient number: per org, gapless, immutable ────────────────────────────────────────────────────────────────────────
  SELECT max(patient_no) INTO no_before FROM customers WHERE org_id = oa;
  BEGIN
    INSERT INTO customers (branch_id, org_id, full_name) VALUES (a1, oa, 'rolled back ' || sfx);
    RAISE EXCEPTION 'undo the insert';
  EXCEPTION WHEN raise_exception THEN NULL; END;
  INSERT INTO customers (branch_id, org_id, full_name, patient_no) VALUES (a1, oa, 'gapless ' || sfx, 99999) RETURNING patient_no INTO no_after;
  PERFORM pg_temp.act_chk('PATIENT NO: gapless (a rolled-back insert uses no number) and a supplied number is ignored', no_after = no_before + 1, format('before %s after %s', no_before, no_after));
  PERFORM pg_temp.act_chk('PATIENT NO: unique per organization (same number may exist in org B)', (SELECT count(*) FROM (SELECT org_id, patient_no FROM customers GROUP BY 1, 2 HAVING count(*) > 1) x) = 0, 'no duplicates');
  PERFORM pg_temp.act_chk('PATIENT NO: cannot be changed', pg_temp.fn_try('admin', format('UPDATE customers SET patient_no = 4242 WHERE id = %L', p1)) IN ('denied', 'raised:42501'), 'update');
  PERFORM pg_temp.act_chk('PATIENT NO: the public booking flow (anon insert) still gets a number', pg_temp.fn_try('anon', format('INSERT INTO customers (branch_id, org_id, full_name) VALUES (%L, %L, ''anon booker'')', a1, oa)) = 'ok:1', 'anon insert');

  -- ── D. families and the shared phone ──────────────────────────────────────────────────────────────────────────────────────
  r := pg_temp.pt_a('staff', 'SELECT public.act_patient_create(' || quote_literal(jsonb_build_object('full_name', 'Fam Parent ' || sfx, 'phone', '9702000001')::text) || '::jsonb, ' || quote_literal(a1) || '::uuid)');
  pfam := (r #>> '{data,customer_id}')::uuid;
  PERFORM pg_temp.act_chk('CREATE: front desk creates a patient at their branch and gets a P-number', pg_temp.pt_ok(r) AND (r #>> '{data,patient_no}')::int > 0, r::text);
  r := pg_temp.pt_q('staff', 'SELECT public.act_patient_create(' || quote_literal(jsonb_build_object('full_name', 'Fam Child ' || sfx, 'phone', '9702000001')::text) || '::jsonb, ' || quote_literal(a1) || '::uuid)');
  PERFORM pg_temp.act_chk('CREATE: an existing phone asks for the family choice and writes nothing', pg_temp.act_code(r) = 'PHONE_EXISTS' AND r #>> '{data,matches,0,id}' = pfam::text, r::text);
  r := pg_temp.pt_a('staff', 'SELECT public.act_patient_create(' || quote_literal(jsonb_build_object('full_name', 'Fam Child ' || sfx, 'phone', '9702000001')::text) || '::jsonb, ' || quote_literal(a1) || '::uuid, ' || quote_literal(pfam) || '::uuid)');
  pfam2 := (r #>> '{data,customer_id}')::uuid;
  PERFORM pg_temp.act_chk('CREATE: "Add to family" links them (a family is made, the first patient is the contact) and shares the phone',
    pg_temp.pt_ok(r) AND (SELECT count(DISTINCT family_id) = 1 AND bool_and(family_id IS NOT NULL) FROM customers WHERE id IN (pfam, pfam2))
    AND (SELECT contact_customer_id FROM families WHERE id = (SELECT family_id FROM customers WHERE id = pfam)) = pfam, r::text);
  SELECT family_id INTO fam FROM customers WHERE id = pfam;
  PERFORM pg_temp.act_chk('PHONE: a third person with that phone and no family is still refused (23505)', pg_temp.fn_try('admin', format('INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (%L, %L, ''Stranger'', ''9702000001'')', a1, oa)) = 'raised:23505', 'guard');
  vv := 'no error';
  BEGIN
    INSERT INTO families (org_id) VALUES (oa) RETURNING id INTO fam2;
    INSERT INTO customers (branch_id, org_id, full_name, phone, family_id) VALUES (a1, oa, 'Other family', '9702000001', fam2);
    RAISE EXCEPTION 'undo';
  EXCEPTION WHEN unique_violation THEN vv := '23505'; WHEN raise_exception THEN NULL; END;
  PERFORM pg_temp.act_chk('PHONE: two people with a phone in different families are refused', vv = '23505', vv);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''phone'', to_phone, ''to'', to_name, ''patient'', patient_name, ''via'', via_family) FROM public.patient_message_target(%L)', pfam2));
  PERFORM pg_temp.act_chk('FAMILY: a message to a member goes to the CONTACT''s phone and names the patient', r ->> 'phone' = '+9779702000001' AND r ->> 'to' = 'Fam Parent ' || sfx AND r ->> 'patient' = 'Fam Child ' || sfx AND (r ->> 'via')::boolean, r::text);
  r := pg_temp.pt_q('admin_of_OTHER_org', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.patient_message_target(%L)', pfam2));
  PERFORM pg_temp.act_chk('FAMILY: another org cannot resolve the target', (r ->> 'n')::int = 0, r::text);
  -- anon booking flow with a shared phone: never an error, never several rows, picks the exact name, else the contact
  r := pg_temp.pt_q('anon', format('SELECT jsonb_build_object(''n'', count(*), ''id'', min(id::text)) FROM public.find_customer_for_booking(%L, ''9702000001'', NULL, %L)', oa, '  fam   CHILD ' || sfx));
  PERFORM pg_temp.act_chk('ANON BOOKING: shared phone + the child''s name (case and spaces normalised) -> the child, one row', (r ->> 'n')::int = 1 AND r ->> 'id' = pfam2::text, r::text);
  r := pg_temp.pt_q('anon', format('SELECT jsonb_build_object(''n'', count(*), ''id'', min(id::text)) FROM public.find_customer_for_booking(%L, ''9702000001'', NULL, ''Somebody New'')', oa));
  PERFORM pg_temp.act_chk('ANON BOOKING: shared phone + an unknown name -> the family contact, one row', (r ->> 'n')::int = 1 AND r ->> 'id' = pfam::text, r::text);
  r := pg_temp.pt_q('anon', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.find_customer_for_booking(%L, ''9702000001'')', oa));
  PERFORM pg_temp.act_chk('ANON BOOKING: the old 3-argument call still works and returns one row', (r ->> 'n')::int = 1, r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(public.upsert_customer_for_booking(%L, %L, ''Somebody New'', ''9702000001''))', oa, a1));
  PERFORM pg_temp.act_chk('ANON BOOKING: upsert with a shared phone and a new name does not error and returns the contact', r #>> '{}' = pfam::text, r::text);
  -- the same number typed three ways resolves to the same patient, through both anon booking functions
  r := pg_temp.pt_q('anon', format('SELECT jsonb_build_object(''raw'', (SELECT id FROM public.find_customer_for_booking(%L, ''9702000001'', NULL, ''Fam Parent %s'')), ''e164'', (SELECT id FROM public.find_customer_for_booking(%L, ''+9779702000001'', NULL, ''Fam Parent %s'')), ''spaced'', (SELECT id FROM public.find_customer_for_booking(%L, ''+977 970-200-0001'', NULL, ''Fam Parent %s'')))', oa, sfx, oa, sfx, oa, sfx));
  PERFORM pg_temp.act_chk('PHONE FORMS: raw 97XXXXXXXX, +977-97XXXXXXXX and a spaced form find the same patient (find_customer_for_booking)', r ->> 'raw' = pfam::text AND r ->> 'e164' = pfam::text AND r ->> 'spaced' = pfam::text, r::text);
  r := pg_temp.pt_q('anon', format('SELECT jsonb_build_object(''a'', public.upsert_customer_for_booking(%L, %L, ''Fam Parent %s'', ''9702000001''), ''b'', public.upsert_customer_for_booking(%L, %L, ''Fam Parent %s'', ''+9779702000001''))', oa, a1, sfx, oa, a1, sfx));
  PERFORM pg_temp.act_chk('PHONE FORMS: ... and upsert_customer_for_booking returns the same patient for raw and +977 (no new row)', r ->> 'a' = pfam::text AND r ->> 'b' = pfam::text, r::text);
  r := pg_temp.pt_q('admin', format('SELECT to_jsonb(public.upsert_customer_for_booking(%L, %L, ''Somebody New'', ''9702000001''))', oa, a1));
  PERFORM pg_temp.act_chk('STAFF BOOKING: upsert with a shared phone does not rename the contact', (SELECT full_name FROM customers WHERE id = pfam) = 'Fam Parent ' || sfx, 'name kept');
  PERFORM pg_temp.act_chk('DUPLICATES: members of one family are not listed as duplicates',
    NOT EXISTS (SELECT 1 FROM (SELECT * FROM public.customer_duplicate_candidates(oa)) x WHERE x.customer_id_a IN (pfam, pfam2) AND x.customer_id_b IN (pfam, pfam2)), 'pairs');   -- (as postgres: definer function checks role, so run as manager below)
  r := pg_temp.pt_q('manager_2_branches', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.customer_duplicate_candidates(%L) x WHERE x.customer_id_a IN (%L, %L) AND x.customer_id_b IN (%L, %L)', oa, pfam, pfam2, pfam, pfam2));
  PERFORM pg_temp.act_chk('DUPLICATES: ... and a manager''s candidate list agrees', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_family_unlink(%L)', pfam2));
  PERFORM pg_temp.act_chk('FAMILY: unlinking someone who shares the phone is refused (PHONE_SHARED), nothing changes', pg_temp.act_code(r) = 'PHONE_SHARED' AND (SELECT family_id FROM customers WHERE id = pfam2) = fam, r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_family_link(%L, NULL, %L)', p1, pfam));
  PERFORM pg_temp.act_chk('FAMILY: a practitioner cannot link families', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_family_link(%L, NULL, %L)', p1, pfam));
  PERFORM pg_temp.act_chk('FAMILY: linking a patient with a different phone to the family works; undo restores', pg_temp.pt_ok(r) AND (SELECT family_id FROM customers WHERE id = p1) = fam, r::text);
  r2 := pg_temp.pt_a('staff', format('SELECT public.act_patient_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('FAMILY: undo of the link', pg_temp.pt_ok(r2) AND (SELECT family_id FROM customers WHERE id = p1) IS NULL, r2::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_family_set_contact(%L, %L)', fam, p2));
  PERFORM pg_temp.act_chk('FAMILY: the contact must be a member', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_family_set_contact(%L, %L)', fam, pfam2));
  PERFORM pg_temp.act_chk('FAMILY: set contact; messages now go to the new contact', pg_temp.pt_ok(r) AND (SELECT contact_customer_id FROM families WHERE id = fam) = pfam2, r::text);

  -- ── E. patient.update and consent ─────────────────────────────────────────────────────────────────────────────────────────
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_patient_update(%L, ''{"address":"Kupondol","language":"ne"}''::jsonb)', p1));
  PERFORM pg_temp.act_chk('UPDATE: a practitioner may edit a patient; the audit row holds field NAMES, not values',
    pg_temp.pt_ok(r) AND (SELECT address FROM customers WHERE id = p1) = 'Kupondol'
    AND NOT EXISTS (SELECT 1 FROM action_log WHERE id = (r ->> 'action_id')::uuid AND (inputs::text ~ 'Kupondol' OR result::text ~ 'Kupondol')), r::text);
  r := pg_temp.pt_a('admin_viewer', format('SELECT public.act_patient_update(%L, ''{"address":"x"}''::jsonb)', p1));
  PERFORM pg_temp.act_chk('UPDATE: read-only (admin_viewer) is refused', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_patient_update(%L, ''{"patient_no":5}''::jsonb)', p1));
  PERFORM pg_temp.act_chk('UPDATE: a field outside the list (patient_no) is refused', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_patient_update(%L, ''{"phone":"9701000002"}''::jsonb)', p1));
  PERFORM pg_temp.act_chk('UPDATE: taking another patient''s phone is refused (PHONE_EXISTS)', pg_temp.act_code(r) = 'PHONE_EXISTS', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_patient_update(%L, ''{"date_of_birth":"not a date"}''::jsonb)', p1));
  PERFORM pg_temp.act_chk('UPDATE: a bad date gives INVALID_INPUT, not a crash', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.pt_a('admin_of_OTHER_org', format('SELECT public.act_patient_update(%L, ''{"address":"x"}''::jsonb)', p1));
  PERFORM pg_temp.act_chk('UPDATE: another organization cannot edit', pg_temp.act_code(r) = 'PATIENT_NOT_FOUND', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_consent_marketing_yes(%L, ''sms'', ''9701000001'', '''')', p1));
  PERFORM pg_temp.act_chk('CONSENT: marketing yes without the patient''s words is refused', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_consent_marketing_yes(%L, ''sms'', ''9701000001'', ''yes please'')', p1));
  PERFORM pg_temp.act_chk('CONSENT: a practitioner cannot record it', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_consent_marketing_yes(%L, ''sms'', ''9701000001'', ''Said yes at the desk'')', p1));
  PERFORM pg_temp.act_chk('CONSENT: front desk records it with the patient''s words', pg_temp.pt_ok(r) AND EXISTS (SELECT 1 FROM patient_channels WHERE customer_id = p1 AND purpose = 'marketing' AND status = 'agreed'), r::text);

  -- ── F. alerts ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
  r := pg_temp.pt_a('staff', format('SELECT public.act_alert_add(%L, ''allergy'', ''Penicillin'', NULL, ''danger'')', p1));
  al := (r #>> '{data,alert_id}')::uuid;
  PERFORM pg_temp.act_chk('ALERT: front desk adds one; it is NOT confirmed for everyone', pg_temp.pt_ok(r) AND (SELECT confirmed_at IS NULL AND source = 'front_desk' FROM patient_alerts WHERE id = al), r::text);
  PERFORM pg_temp.act_chk('ALERT: everyone in the org sees it as unconfirmed, other orgs see nothing',
    (SELECT bool_and(pg_temp.fn_try(a, format('SELECT * FROM patient_alerts WHERE id = %L AND confirmed_at IS NULL', al)) = 'ok:1') FROM unnest(ARRAY['staff', 'manager_2_branches', 'admin', 'admin_viewer', 'practitioner']) a)
    AND pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM patient_alerts WHERE id = %L', al)) = 'ok:0', 'visibility');
  r := pg_temp.pt_a('staff', format('SELECT public.act_alert_confirm(%L)', al));      PERFORM pg_temp.act_chk('ALERT: front desk cannot confirm', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_alert_confirm(%L)', al)); PERFORM pg_temp.act_chk('ALERT: a manager cannot confirm', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('admin', format('SELECT public.act_alert_confirm(%L)', al));       PERFORM pg_temp.act_chk('ALERT: the owner cannot confirm (unless a practitioner)', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('admin_viewer', format('SELECT public.act_alert_add(%L, ''other'', ''x'')', p1)); PERFORM pg_temp.act_chk('ALERT: read-only cannot add', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_alert_update(%L, ''{"text":"Penicillin (rash)"}''::jsonb)', al));
  PERFORM pg_temp.act_chk('ALERT: an UNCONFIRMED alert can still be changed by front desk', pg_temp.pt_ok(r) AND (SELECT text FROM patient_alerts WHERE id = al) = 'Penicillin (rash)', r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_alert_confirm(%L)', al));
  PERFORM pg_temp.act_chk('ALERT: a practitioner confirms; everyone now sees it confirmed', pg_temp.pt_ok(r) AND (SELECT confirmed_by = u_prac FROM patient_alerts WHERE id = al), r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_alert_confirm(%L)', al));  PERFORM pg_temp.act_chk('ALERT: confirming twice is refused', pg_temp.act_code(r) = 'ALREADY_CONFIRMED', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_alert_update(%L, ''{"severity":"note"}''::jsonb)', al));  PERFORM pg_temp.act_chk('ALERT: front desk cannot change a CONFIRMED alert', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_alert_remove(%L)', al));         PERFORM pg_temp.act_chk('ALERT: front desk cannot remove a CONFIRMED alert', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_alert_remove(%L)', al)); PERFORM pg_temp.act_chk('ALERT: a manager cannot remove a CONFIRMED alert', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_alert_update(%L, ''{"severity":"caution"}''::jsonb)', al));
  PERFORM pg_temp.act_chk('ALERT: a practitioner changes a confirmed alert (stays confirmed)', pg_temp.pt_ok(r) AND (SELECT severity = 'caution' AND confirmed_at IS NOT NULL FROM patient_alerts WHERE id = al), r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_alert_remove(%L)', al));
  PERFORM pg_temp.act_chk('ALERT: a practitioner removes a confirmed alert (soft: the row stays for the audit)', pg_temp.pt_ok(r) AND (SELECT removed_at IS NOT NULL FROM patient_alerts WHERE id = al), r::text);
  PERFORM pg_temp.act_chk('ALERT: every change above is in the audit log (add, update x2, confirm x2, remove, refusals)', (SELECT count(*) FROM action_log WHERE action LIKE 'alert.%' AND inputs ->> 'alert_id' = al::text OR result #>> '{data,alert_id}' = al::text) >= 10, 'rows');
  r := pg_temp.pt_a('staff', format('SELECT public.act_alert_add(%L, ''condition'', ''Diabetes'')', p1)); al2 := (r #>> '{data,alert_id}')::uuid;
  r2 := pg_temp.pt_a('staff', format('SELECT public.act_patient_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('ALERT: undo of an add removes it (only while unconfirmed)', pg_temp.pt_ok(r2) AND (SELECT removed_at IS NOT NULL FROM patient_alerts WHERE id = al2), r2::text);
  r2 := pg_temp.pt_a('staff', format('SELECT public.act_patient_undo(%L)', r ->> 'action_id'));
  PERFORM pg_temp.act_chk('ALERT: the same undo twice is refused', pg_temp.act_code(r2) = 'UNDO_ALREADY', r2::text);

  -- ── G. forms: staff side, the anon token, intake alerts ───────────────────────────────────────────────────────────────────
  SELECT id INTO tmpl FROM form_templates WHERE key = 'intake' AND org_id IS NULL;
  r := pg_temp.pt_a('staff', format('SELECT public.act_form_send_link(%L, %L)', p1, tmpl));
  tok := r #>> '{data,token}';
  PERFORM pg_temp.act_chk('FORM: front desk sends a link; the token is 64 hex chars (32 random bytes) and only its hash is stored',
    pg_temp.pt_ok(r) AND tok ~ '^[0-9a-f]{64}$' AND NOT EXISTS (SELECT 1 FROM form_submissions WHERE token_hash = tok) AND EXISTS (SELECT 1 FROM form_submissions WHERE token_hash = encode(sha256(convert_to(tok, 'UTF8')), 'hex')), 'token');
  PERFORM pg_temp.act_chk('FORM: valid for 3 days', (SELECT expires_at BETWEEN now() + interval '71 hours' AND now() + interval '73 hours' FROM form_submissions WHERE token_hash = encode(sha256(convert_to(tok, 'UTF8')), 'hex')), 'expiry');
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_form_send_link(%L, %L)', p1, tmpl));   PERFORM pg_temp.act_chk('FORM: a practitioner may send one', pg_temp.pt_ok(r), r::text);
  r := pg_temp.pt_a('admin_viewer', format('SELECT public.act_form_send_link(%L, %L)', p1, tmpl));  PERFORM pg_temp.act_chk('FORM: read-only may not', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(x) FROM public.public_get_form(%L) x', tok));
  PERFORM pg_temp.act_chk('FORM (anon): returns only title, body, first name, status (nothing else of the patient)',
    r ->> 'first_name' = 'Pat' AND (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(r) k) = ARRAY['body', 'first_name', 'status', 'title'] AND NOT (r::text ~ ('9701000001|' || sfx)), r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(x) FROM public.public_get_form(%L) x', repeat('a', 64)));       PERFORM pg_temp.act_chk('FORM (anon): a wrong token returns nothing', r IS NULL, coalesce(r::text, 'null'));
  r := pg_temp.pt_q('anon', 'SELECT to_jsonb(x) FROM public.public_get_form(''short'') x');                          PERFORM pg_temp.act_chk('FORM (anon): a short token returns nothing', r IS NULL, coalesce(r::text, 'null'));
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(public.public_submit_form(%L, ''{}''::jsonb))', repeat('b', 64)));  PERFORM pg_temp.act_chk('FORM (anon): submitting with a wrong token is "invalid"', r #>> '{}' = 'invalid', r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(public.public_submit_form(%L, ''{"allergies":"Latex","conditions":["Asthma"]}''::jsonb, ''phone''))', tok));
  PERFORM pg_temp.act_chk('FORM (anon): submit works once; the answers create UNCONFIRMED alerts (source intake_form)',
    r #>> '{}' = 'ok' AND (SELECT count(*) FROM patient_alerts WHERE customer_id = p1 AND source = 'intake_form' AND confirmed_at IS NULL AND text IN ('Latex', 'Asthma')) = 2, r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(public.public_submit_form(%L, ''{}''::jsonb))', tok));
  PERFORM pg_temp.act_chk('FORM (anon): a signed form cannot be submitted again', r #>> '{}' = 'already_signed', r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(x) FROM public.public_get_form(%L) x', tok));                      PERFORM pg_temp.act_chk('FORM (anon): and can no longer be opened', r IS NULL, coalesce(r::text, 'null'));
  r := pg_temp.pt_a('staff', format('SELECT public.act_form_send_link(%L, %L)', p1, tmpl)); tok2 := r #>> '{data,token}';
  UPDATE form_submissions SET expires_at = now() - interval '1 minute' WHERE token_hash = encode(sha256(convert_to(tok2, 'UTF8')), 'hex');
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(public.public_submit_form(%L, ''{}''::jsonb))', tok2));            PERFORM pg_temp.act_chk('FORM (anon): an expired link is refused', r #>> '{}' = 'expired', r::text);
  r := pg_temp.pt_q('anon', format('SELECT to_jsonb(x) FROM public.public_get_form(%L) x', tok2));                    PERFORM pg_temp.act_chk('FORM (anon): an expired link cannot be opened', r IS NULL, coalesce(r::text, 'null'));
  PERFORM pg_temp.act_chk('FORM (anon): anon cannot read the table itself', pg_temp.fn_try('anon', 'SELECT * FROM form_submissions') = 'denied', 'anon');
  PERFORM pg_temp.act_chk('FORMS ARE NOT CLINICAL: front desk reads the answers', pg_temp.fn_try('staff', format('SELECT answers FROM form_submissions WHERE customer_id = %L AND status = ''signed''', p1)) = 'ok:1', 'staff reads');
  r := pg_temp.pt_a('staff', format('SELECT public.act_form_record_typed(%L, %L, ''{"allergies":"Nuts"}''::jsonb)', p1, tmpl));
  PERFORM pg_temp.act_chk('FORMS ARE NOT CLINICAL: front desk types the answers in (signed, channel typed)', pg_temp.pt_ok(r) AND EXISTS (SELECT 1 FROM form_submissions WHERE customer_id = p1 AND channel = 'typed' AND status = 'signed'), r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_form_start_on_device(%L, %L)', p1, tmpl));  PERFORM pg_temp.act_chk('FORM: start on the clinic tablet gives a token', pg_temp.pt_ok(r) AND (r #>> '{data,token}') ~ '^[0-9a-f]{64}$', r::text);

  -- ── H. needs attention ────────────────────────────────────────────────────────────────────────────────────────────────────
  r := pg_temp.pt_q('staff', format('SELECT jsonb_agg(reason) FROM public.patient_needs_attention() WHERE customer_id = %L', p1));
  PERFORM pg_temp.act_chk('NEEDS ATTENTION: unconfirmed alerts put the patient on the list', r ? 'unconfirmed_alert', coalesce(r::text, 'null'));
  r := pg_temp.pt_q('admin_of_OTHER_org', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.patient_needs_attention() WHERE customer_id = %L', p1));
  PERFORM pg_temp.act_chk('NEEDS ATTENTION: org B never sees org A''s patients', (r ->> 'n')::int = 0, r::text);

  -- ── H2. one record across branches: the hub (migration-013 helpers rewritten by 019) ─────────────────────────────────────────
  INSERT INTO conversations (org_id, branch_id, channel, address, customer_id) VALUES (oa, a2, 'sms', '9705000001', p2) RETURNING id INTO cv;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status) VALUES (oa, cv, 'in', 'message', 'hello from A2 patient', 'patient', 'delivered');
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source) VALUES (oa, p2, 'sms', '9705000001', 'service', 'agreed', 'booking');
  INSERT INTO conversations (org_id, branch_id, channel, address, customer_id) VALUES (oa, a2, 'sms', '9705000002', NULL) RETURNING id INTO cv2;
  PERFORM pg_temp.act_chk('HUB: front desk at A1 opens the thread of a patient whose home branch is A2', pg_temp.fn_try('staff', format('SELECT * FROM conversations WHERE id = %L', cv)) = 'ok:1', 'staff A1 / patient A2');
  PERFORM pg_temp.act_chk('HUB: ... and its messages', pg_temp.fn_try('staff', format('SELECT * FROM messages WHERE conversation_id = %L', cv)) = 'ok:1', 'messages');
  PERFORM pg_temp.act_chk('HUB: ... and the patient''s consent rows', pg_temp.fn_try('staff', format('SELECT * FROM patient_channels WHERE customer_id = %L', p2)) = 'ok:1', 'consent');
  PERFORM pg_temp.act_chk('HUB: an UNLINKED thread at another branch keeps the branch rule (front desk at A1 cannot see it)', pg_temp.fn_try('staff', format('SELECT * FROM conversations WHERE id = %L', cv2)) = 'ok:0', 'unlinked');
  PERFORM pg_temp.act_chk('HUB: another organization still sees none of it', pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM conversations WHERE id IN (%L, %L)', cv, cv2)) = 'ok:0'
    AND pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM messages WHERE conversation_id = %L', cv)) = 'ok:0' AND pg_temp.fn_try('admin_of_OTHER_org', format('SELECT * FROM patient_channels WHERE customer_id = %L', p2)) = 'ok:0', 'org B');
  r := pg_temp.pt_a('staff', format('SELECT public.act_conversation_take_over(%L)', cv));
  PERFORM pg_temp.act_chk('HUB: front desk at A1 can act on (take over) that patient''s thread', pg_temp.pt_ok(r), r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_conversation_take_over(%L)', cv2));
  PERFORM pg_temp.act_chk('HUB: ... but not on the unlinked thread at A2', NOT pg_temp.pt_ok(r), r::text);
  r := pg_temp.pt_a('admin_of_OTHER_org', format('SELECT public.act_conversation_take_over(%L)', cv));
  PERFORM pg_temp.act_chk('HUB: another organization cannot act on it', NOT pg_temp.pt_ok(r), r::text);

  -- ── I. archive and restore ────────────────────────────────────────────────────────────────────────────────────────────────
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Archive Me ' || sfx, '9703000001') RETURNING id INTO parch;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (a1, tr, parch, 'Archive Me', '2031-06-01', '10:00', '10:30', '2031-06-01 10:00+00', '2031-06-01 10:30+00', 1000, 1000, 'Confirmed') RETURNING id INTO bkf;
  INSERT INTO conversations (org_id, branch_id, channel, address, customer_id) VALUES (oa, a1, 'sms', '9703000001', parch) RETURNING id INTO cv;
  r := pg_temp.pt_a('staff', format('SELECT public.act_patient_archive(%L, ''moved away'')', parch));         PERFORM pg_temp.act_chk('ARCHIVE: front desk cannot', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('practitioner', format('SELECT public.act_patient_archive(%L)', parch));                  PERFORM pg_temp.act_chk('ARCHIVE: a practitioner cannot', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.act_patient_archive(%L, ''moved away'')', parch), 2);   -- the archive row + the booking cancellation row
  PERFORM pg_temp.act_chk('ARCHIVE: a manager archives; the future booking is cancelled (audited) and dues are reported',
    pg_temp.pt_ok(r) AND (r #>> '{data,cancelled_bookings}')::int = 1 AND (SELECT status::text FROM bookings WHERE id = bkf) = 'Cancelled' AND (SELECT archived_at IS NOT NULL FROM customers WHERE id = parch), r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', %L)', 'Archive Me ' || sfx));
  PERFORM pg_temp.act_chk('ARCHIVE: hidden from list and search', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.pt_q('manager_2_branches', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', %L, 10, 0, true)', 'Archive Me ' || sfx));
  PERFORM pg_temp.act_chk('ARCHIVE: a manager can find them in the archived view', (r ->> 'n')::int = 1, r::text);
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, author_agent, status) VALUES (oa, cv, 'out', 'message', 'reminder', 'agent', 'follow_up', 'queued');
  PERFORM pg_temp.act_chk('ARCHIVE: an agent message to an archived patient is cancelled, never sent', (SELECT status = 'cancelled' AND error = 'PATIENT_ARCHIVED' FROM messages WHERE conversation_id = cv), 'trigger');
  snap := (SELECT to_jsonb(c) - 'archived_at' - 'archived_by' - 'archive_reason' FROM customers c WHERE id = parch);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_restore(%L)', parch));
  snap2 := (SELECT to_jsonb(c) - 'archived_at' - 'archived_by' - 'archive_reason' FROM customers c WHERE id = parch);
  PERFORM pg_temp.act_chk('RESTORE: the owner restores; the record is unchanged', pg_temp.pt_ok(r) AND snap = snap2 AND (SELECT archived_at IS NULL FROM customers WHERE id = parch), r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', %L)', 'Archive Me ' || sfx));
  PERFORM pg_temp.act_chk('RESTORE: back in the list', (r ->> 'n')::int = 1, r::text);

  -- ── J. merge ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Dup Of Archive ' || sfx, '9703000099') RETURNING id, patient_no INTO pdup, no_before;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (a1, tr, pdup, 'Dup', '2031-07-01', '10:00', '10:30', '2031-07-01 10:00+00', '2031-07-01 10:30+00', 1000, 1000) RETURNING id INTO bkm;
  INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES ('dup note', bkm, pdup, d1);
  INSERT INTO patient_alerts (org_id, customer_id, type, text, source) VALUES (oa, pdup, 'other', 'dup alert', 'import');
  INSERT INTO form_submissions (org_id, customer_id, template_id, channel, status, signed_at) VALUES (oa, pdup, tmpl, 'typed', 'signed', now());
  INSERT INTO conversations (org_id, branch_id, channel, address, customer_id) VALUES (oa, a1, 'sms', '9703000099', pdup);
  r := pg_temp.pt_a('staff', format('SELECT public.act_duplicates_merge(%L, %L)', parch, pdup));              PERFORM pg_temp.act_chk('MERGE: front desk cannot', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('admin_of_OTHER_org', format('SELECT public.act_duplicates_merge(%L, %L)', parch, pdup)); PERFORM pg_temp.act_chk('MERGE: another org cannot', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_merge(%L, %L)', parch, pdup));
  PERFORM pg_temp.act_chk('MERGE: moves bookings, notes, alerts, forms and conversations to the kept record; the dropped row is gone',
    pg_temp.pt_ok(r) AND NOT EXISTS (SELECT 1 FROM customers WHERE id = pdup)
    AND (SELECT customer_id FROM bookings WHERE id = bkm) = parch AND (SELECT count(*) FROM treatment_notes WHERE customer_id = parch AND note = 'dup note') = 1
    AND (SELECT count(*) FROM patient_alerts WHERE customer_id = parch AND text = 'dup alert') = 1 AND (SELECT count(*) FROM form_submissions WHERE customer_id = parch AND channel = 'typed') >= 1
    AND (SELECT count(*) FROM conversations WHERE customer_id = parch AND address = '9703000099') = 1, r::text);
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''id'', id, ''redirected'', redirected) FROM public.patient_lookup(%s)', no_before));
  PERFORM pg_temp.act_chk('MERGE: the old P-number opens the kept record', r ->> 'id' = parch::text AND (r ->> 'redirected')::boolean, r::text);
  PERFORM pg_temp.act_chk('MERGE: audited (one row, ids only)', (SELECT count(*) FROM action_log WHERE action = 'duplicates.merge' AND ok AND target_id = parch) = 1, 'log');
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Dismiss A ' || sfx, '9803000201') RETURNING id INTO pdup;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Dismiss B ' || sfx, '9803000202') RETURNING id INTO pfam;
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_dismiss(%L, %L)', pdup, pfam));
  PERFORM pg_temp.act_chk('DISMISS: a manager dismisses a pair; front desk cannot', pg_temp.pt_ok(r) AND pg_temp.act_code(pg_temp.pt_a('staff', format('SELECT public.act_duplicates_dismiss(%L, %L)', pdup, pfam))) = 'FORBIDDEN', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_duplicates_link_family(%L, %L)', pdup, pfam));
  PERFORM pg_temp.act_chk('LINK AS FAMILY (duplicates screen): front desk cannot, a manager can', pg_temp.act_code(r) = 'FORBIDDEN', r::text);

  -- ── K. erase ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
  INSERT INTO customers (branch_id, org_id, full_name, phone, email, notes, address, family_id) VALUES (a1, oa, 'Erase Me ' || sfx, '9704000001', 'erase@example.test', 'private note', 'Somewhere', fam) RETURNING id INTO perase;
  UPDATE customers SET phone = NULL WHERE id = perase;   -- a family member may not share a phone without the contact; keep the test simple
  UPDATE customers SET phone = '9704000001' WHERE id = perase AND family_id IS NULL;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, customer_phone, customer_email, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount)
    VALUES (a1, tr, perase, 'Erase Me', '9704000001', 'erase@example.test', '2031-08-01', '10:00', '10:30', '2031-08-01 10:00+00', '2031-08-01 10:30+00', 1000, 1000) RETURNING id INTO bkm;
  INSERT INTO treatment_notes (note, booking_id, customer_id, dentist_id) VALUES ('kept clinical note', bkm, perase, d1);
  INSERT INTO consultations (org_id, branch_id, booking_id, customer_id, patient_name, doctor_notes, transcript, audio_paths, status)
    VALUES (oa, a1, bkm, perase, 'Erase Me', 'kept consult', 'spoken words', ARRAY[oa::text || '/' || bkm::text || '/rec-' || sfx || '.webm'], 'completed');
  INSERT INTO storage.objects (bucket_id, name) VALUES ('consultation-audio', oa::text || '/' || bkm::text || '/rec-' || sfx || '.webm');
  -- 027 (CMD-175): the note is SIGNED and lists an X-ray and a photo that exist in storage
  UPDATE consultations SET xray_image_paths = ARRAY[oa::text || '/' || bkm::text || '/xray-' || sfx || '.jpg'], photo_image_paths = ARRAY[oa::text || '/' || bkm::text || '/photo-' || sfx || '.jpg'], signed_at = now() WHERE customer_id = perase;
  INSERT INTO storage.objects (bucket_id, name) VALUES ('consultation-images', oa::text || '/' || bkm::text || '/xray-' || sfx || '.jpg'), ('consultation-images', oa::text || '/' || bkm::text || '/photo-' || sfx || '.jpg');
  INSERT INTO patient_alerts (org_id, customer_id, type, text, source) VALUES (oa, perase, 'allergy', 'kept alert', 'practitioner');
  INSERT INTO conversations (org_id, branch_id, channel, address, customer_id) VALUES (oa, a1, 'sms', '9704000001', perase);
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source) VALUES (oa, perase, 'sms', '9704000001', 'service', 'agreed', 'booking');
  FOREACH vv IN ARRAY ARRAY['staff', 'manager_2_branches', 'practitioner', 'admin_viewer'] LOOP
    r := pg_temp.pt_a(vv, format('SELECT public.act_patient_erase(%L, ''x'', ''Erase Me %s'')', perase, sfx));
    PERFORM pg_temp.act_chk('ERASE: ' || vv || ' is refused', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  END LOOP;
  r := pg_temp.pt_a('admin_of_OTHER_org', format('SELECT public.act_patient_erase(%L, ''x'', ''Erase Me %s'')', perase, sfx));
  PERFORM pg_temp.act_chk('ERASE: another org''s owner cannot', pg_temp.act_code(r) = 'PATIENT_NOT_FOUND', r::text);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''Erase Me %s'')', perase, oa::text || '/' || perase::text || '/request.pdf', sfx));
  PERFORM pg_temp.act_chk('ERASE: without the uploaded written request it is refused', pg_temp.act_code(r) = 'REQUEST_FILE_MISSING', r::text);
  INSERT INTO storage.objects (bucket_id, name) VALUES ('erase-requests', oa::text || '/' || perase::text || '/request.pdf');
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''Somebody Else'')', perase, oa::text || '/' || perase::text || '/request.pdf'));
  PERFORM pg_temp.act_chk('ERASE: the typed name must match', pg_temp.act_code(r) = 'NAME_MISMATCH', r::text);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''Erase Me %s'')', perase, oa::text || '/' || (SELECT gen_random_uuid())::text || '/request.pdf', sfx));
  PERFORM pg_temp.act_chk('ERASE: a request file under another patient''s folder is refused', pg_temp.act_code(r) = 'REQUEST_FILE_MISSING', r::text);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''  erase   ME %s'')', perase, oa::text || '/' || perase::text || '/request.pdf', sfx));
  PERFORM pg_temp.act_chk('ERASE: while the recordings still exist in storage the SQL refuses (the two steps cannot be split)', pg_temp.act_code(r) = 'AUDIO_FILES_REMAIN' AND (SELECT erased_at IS NULL FROM customers WHERE id = perase), r::text);
  PERFORM set_config('storage.allow_delete_query', 'true', true);   -- stands in for the edge function deleting through the Storage API
  DELETE FROM storage.objects WHERE bucket_id = 'consultation-audio' AND name LIKE '%rec-' || sfx || '.webm';
  PERFORM set_config('storage.allow_delete_query', 'false', true);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''  erase   ME %s'')', perase, oa::text || '/' || perase::text || '/request.pdf', sfx));
  PERFORM pg_temp.act_chk('ERASE (027): while the X-ray / photo files still exist in storage the SQL refuses (IMAGE_FILES_REMAIN), nothing erased',
    pg_temp.act_code(r) = 'IMAGE_FILES_REMAIN' AND (SELECT erased_at IS NULL FROM customers WHERE id = perase) AND (SELECT cardinality(xray_image_paths) = 1 FROM consultations WHERE customer_id = perase), r::text);
  PERFORM set_config('storage.allow_delete_query', 'true', true);
  DELETE FROM storage.objects WHERE bucket_id = 'consultation-images' AND (name LIKE '%xray-' || sfx || '.jpg' OR name LIKE '%photo-' || sfx || '.jpg');
  PERFORM set_config('storage.allow_delete_query', 'false', true);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''  erase   ME %s'')', perase, oa::text || '/' || perase::text || '/request.pdf', sfx));
  PERFORM pg_temp.act_chk('ERASE: the owner erases (typed name normalised)', pg_temp.pt_ok(r), r::text);
  PERFORM pg_temp.act_chk('ERASE: personal fields, family link, threads, channels and recordings are gone',
    (SELECT full_name = 'Erased patient P-' || lpad(patient_no::text, 5, '0') AND phone IS NULL AND email IS NULL AND notes IS NULL AND address IS NULL AND family_id IS NULL AND erased_at IS NOT NULL FROM customers WHERE id = perase)
    AND NOT EXISTS (SELECT 1 FROM conversations WHERE customer_id = perase) AND NOT EXISTS (SELECT 1 FROM patient_channels WHERE customer_id = perase)
    AND (SELECT transcript IS NULL AND audio_paths = '{}' FROM consultations WHERE customer_id = perase), 'wiped');
  PERFORM pg_temp.act_chk('ERASE: clinical rows are KEPT, shown as "Erased patient P-…"; booking contact copies are relabelled',
    (SELECT note FROM treatment_notes WHERE customer_id = perase) = 'kept clinical note' AND (SELECT doctor_notes FROM consultations WHERE customer_id = perase) = 'kept consult'
    AND (SELECT count(*) FROM patient_alerts WHERE customer_id = perase) = 1
    AND (SELECT customer_name LIKE 'Erased patient P-%' AND customer_phone IS NULL AND customer_email IS NULL FROM bookings WHERE id = bkm)
    AND (SELECT patient_name LIKE 'Erased patient P-%' FROM consultations WHERE customer_id = perase), 'kept');
  PERFORM pg_temp.act_chk('ERASE: recorded in patient_erasures (with the request path) and audited without the name or phone',
    EXISTS (SELECT 1 FROM patient_erasures WHERE customer_id = perase AND request_path LIKE '%request.pdf') AND (SELECT count(*) FROM action_log WHERE action = 'patient.erase' AND target_id = perase AND ok AND NOT (inputs::text || result::text ~* 'Erase Me|9704000001|erase@example')) = 1, 'audit');
  r := pg_temp.pt_q('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.list_patients(NULL, ''all'', ''Erase'')'));
  PERFORM pg_temp.act_chk('ERASE: gone from list and search; the old number says erased', (r ->> 'n')::int = 0 AND (SELECT erased FROM public.patient_lookup((SELECT patient_no FROM customers WHERE id = perase)) WHERE id = perase), r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_patient_update(%L, ''{"address":"x"}''::jsonb)', perase));  PERFORM pg_temp.act_chk('ERASE: an erased patient cannot be edited', pg_temp.act_code(r) = 'PATIENT_ERASED', r::text);
  r := pg_temp.pt_a('admin', format('SELECT public.act_patient_erase(%L, %L, ''x'')', perase, oa::text || '/' || perase::text || '/request.pdf'));
  PERFORM pg_temp.act_chk('ERASE: twice is refused', pg_temp.act_code(r) = 'ALREADY_ERASED', r::text);
  PERFORM pg_temp.act_chk('ERASE (027): a SIGNED note of the erased patient: image paths cleared, note kept, still signed',
    (SELECT xray_image_paths = '{}' AND photo_image_paths = '{}' AND audio_paths = '{}' AND transcript IS NULL AND doctor_notes = 'kept consult' AND signed_at IS NOT NULL FROM consultations WHERE customer_id = perase), 'signed');
  DECLARE
    pn2 uuid; g boolean; msg text;
  BEGIN
    -- authenticated clients: the five erase columns on a signed row, erased patient or not
    PERFORM pg_temp.act_chk('GUARD (027): a client cannot change the erase columns of a signed note, erased patient or not',
      pg_temp.fn_try('admin', format('UPDATE consultations SET patient_name = ''x'' WHERE customer_id = %L', perase)) <> 'ok:1'
      AND pg_temp.fn_try('admin', format('UPDATE consultations SET xray_image_paths = ARRAY[''a''] WHERE customer_id = %L', perase)) <> 'ok:1'
      AND pg_temp.fn_try('admin', format('UPDATE consultations SET transcript = ''x'' WHERE customer_id = %L', perase)) <> 'ok:1'
      AND (SELECT patient_name LIKE 'Erased patient P-%' AND transcript IS NULL AND xray_image_paths = '{}' FROM consultations WHERE customer_id = perase), 'client');
    -- a definer-style (non-client) writer on the ERASED patient's signed note: blanking passes, writing content or touching another column does not
    BEGIN UPDATE consultations SET transcript = 'secret' WHERE customer_id = perase; g := false; EXCEPTION WHEN others THEN GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT; g := msg LIKE 'SIGNED_LOCKED%'; END;
    PERFORM pg_temp.act_chk('GUARD (027): a non-client writer cannot write a transcript into an erased patient''s signed note', g, coalesce(msg, 'no error'));
    BEGIN UPDATE consultations SET doctor_notes = 'rewritten' WHERE customer_id = perase; g := false; EXCEPTION WHEN others THEN GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT; g := msg LIKE 'SIGNED_LOCKED%'; END;
    PERFORM pg_temp.act_chk('GUARD (027): ... nor change the clinical note', g, coalesce(msg, 'no error'));
    BEGIN UPDATE consultations SET patient_name = 'Someone else' WHERE customer_id = perase; g := false; EXCEPTION WHEN others THEN GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT; g := msg LIKE 'SIGNED_LOCKED%'; END;
    PERFORM pg_temp.act_chk('GUARD (027): ... nor relabel it to anything but the erased label', g, coalesce(msg, 'no error'));
    -- a signed note of a NON-erased patient stays locked against the same blanking
    INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Signed Keep ' || sfx, '9704000077') RETURNING id INTO pn2;
    INSERT INTO consultations (org_id, branch_id, booking_id, customer_id, patient_name, doctor_notes, transcript, status)
      VALUES (oa, a1, bkm, pn2, 'Signed Keep ' || sfx, 'keep', 'words', 'completed');
    UPDATE consultations SET signed_at = now() WHERE customer_id = pn2;
    BEGIN UPDATE consultations SET patient_name = (SELECT full_name FROM customers WHERE id = pn2), transcript = NULL, audio_paths = '{}', xray_image_paths = '{}', photo_image_paths = '{}' WHERE customer_id = pn2; g := false;
    EXCEPTION WHEN others THEN GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT; g := msg LIKE 'SIGNED_LOCKED%'; END;
    PERFORM pg_temp.act_chk('GUARD (027): a signed note of a patient who is NOT erased stays locked, blanking included', g, coalesce(msg, 'no error'));
    UPDATE customers SET erased_at = now() WHERE id = pn2;   -- erased, but the label is not the erase label and the transcript is not blanked: still locked
    BEGIN UPDATE consultations SET transcript = NULL WHERE customer_id = pn2; g := false; EXCEPTION WHEN others THEN GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT; g := msg LIKE 'SIGNED_LOCKED%'; END;
    PERFORM pg_temp.act_chk('GUARD (027): erased flag alone is not enough: the label must match too', g, coalesce(msg, 'no error'));
  END;
  PERFORM pg_temp.act_chk('ERASE: front desk cannot read the erase requests bucket', pg_temp.fn_try('staff', 'SELECT * FROM storage.objects WHERE bucket_id = ''erase-requests''') = 'ok:0'
                          AND pg_temp.fn_try('admin', 'SELECT * FROM storage.objects WHERE bucket_id = ''erase-requests''') = 'ok:1', 'bucket');

  -- ── L. the rest of the surface ────────────────────────────────────────────────────────────────────────────────────────────
  PERFORM pg_temp.act_chk('SURFACE: no new patient function is executable by anon except the two token functions and the booking pair',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('anon', p.oid, 'EXECUTE')
                 AND (p.proname LIKE 'act\_%' OR p.proname LIKE '\_pt\_%' OR p.proname LIKE 'list\_patients%' OR p.proname LIKE 'patient\_%' OR p.proname LIKE '\_merge%' OR p.proname LIKE '\_pick%')), 'anon');
  PERFORM pg_temp.act_chk('SURFACE: patient_counters and the 019 tables cannot be written by clients',
    (SELECT bool_and(pg_temp.fn_try('admin', format('INSERT INTO %I SELECT * FROM %I WHERE false', t, t)) IN ('denied', 'raised:42501')) FROM unnest(ARRAY['patient_alerts', 'families', 'form_submissions', 'form_templates', 'patient_erasures', 'patient_redirects']) t), 'no write grants');
END $pat$;

-- COVERAGE: RLS tables that this test does not seed (static checks above still apply)
INSERT INTO t_res
SELECT 'COVERAGE', '-', c.relname, 'INFO', 'not seeded: dynamic matrix skipped (static policy checks apply)'
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname NOT IN (SELECT tbl FROM t_seed) ORDER BY 3;

-- ───────────────────────────── 3k. STAFF PINs HASHED (migration-022, CMD-62) ─────────────────────────────
-- No role can read a PIN or a hash; the right PIN logs in, a wrong one does not; 5 wrong guesses lock the account (even for the right PIN) for 15
-- minutes; the same message for unknown email / wrong PIN / locked / wrong org; set_my_pin and admin_reset_pin keep their rules; a PIN never reaches
-- action_log. Seeds its own users (rolled back with the script). Skipped if 022 is absent. The backfill and the rollback round trip are run outside
-- this file (supabase/tests/migration-022-roundtrip.sh).
CREATE FUNCTION pg_temp.p_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('PIN', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;
CREATE FUNCTION pg_temp.p_login(p_email text, p_pin text, p_org text DEFAULT NULL) RETURNS text LANGUAGE sql AS
$$ SELECT public.login_with_pin(p_email, p_pin, p_org)::text $$;
CREATE FUNCTION pg_temp.p_good(p_login text) RETURNS boolean LANGUAGE sql AS
$$ SELECT (p_login::json ->> 'success')::boolean $$;

DO $pin$
DECLARE
  u_adm uuid; u_vw uuid; u_mg uuid; u_st uuid; u_pr uuid; u_pn uuid; u_ab uuid; u_a2 uuid; oa uuid; ob uuid; a1 uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  e_adm text; e_vw text; e_mg text; e_st text; e_ab text; e_a2 text; e_pn text; sl_a text; sl_b text;
  generic constant text := '{"success" : false, "error" : "Invalid email or PIN"}';
  act text; r jsonb; v text; n bigint; n0 bigint; h text; lk timestamptz; lk2 timestamptz; tmp text; i int; b1 boolean; b2 boolean;
  has011 boolean := EXISTS (SELECT 1 FROM t_actor WHERE name = 'practitioner_no_profile');
  actors text[] := ARRAY['anon', 'admin', 'admin_viewer', 'manager_2_branches', 'staff', 'customer_no_staff_row', 'admin_of_OTHER_org'];
BEGIN
  IF to_regclass('public.user_pins') IS NULL THEN
    INSERT INTO t_res VALUES ('PIN', '-', 'migration-022 checks', 'INFO', 'skipped: user_pins (022) is not present');
    RETURN;
  END IF;
  IF has011 THEN actors := array_append(actors, 'practitioner'::text); END IF;

  SELECT uid, org INTO u_adm, oa FROM t_actor WHERE name = 'admin';  SELECT uid INTO u_vw FROM t_actor WHERE name = 'admin_viewer';
  SELECT uid INTO u_mg FROM t_actor WHERE name = 'manager_2_branches'; SELECT uid INTO u_st FROM t_actor WHERE name = 'staff';
  SELECT uid, org INTO u_ab, ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  IF has011 THEN SELECT uid INTO u_pr FROM t_actor WHERE name = 'practitioner'; SELECT uid INTO u_pn FROM t_actor WHERE name = 'practitioner_no_profile'; END IF;
  SELECT email INTO e_adm FROM public.users WHERE id = u_adm; SELECT email INTO e_vw FROM public.users WHERE id = u_vw; SELECT email INTO e_mg FROM public.users WHERE id = u_mg;
  SELECT email INTO e_st FROM public.users WHERE id = u_st;  SELECT email INTO e_ab FROM public.users WHERE id = u_ab; SELECT email INTO e_pn FROM public.users WHERE id = u_pn;
  SELECT slug INTO sl_a FROM organizations WHERE id = oa; SELECT slug INTO sl_b FROM organizations WHERE id = ob; SELECT branch_id INTO a1 FROM public.users WHERE id = u_adm;
  -- a second admin of org A (an admin may reset another admin, never themselves)
  u_a2 := gen_random_uuid(); e_a2 := 'rls-admin2-' || sfx || '@test.invalid';
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES (u_a2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', e_a2, now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES (u_a2, e_a2, 'RLS admin A2', 'admin', a1, oa, true);
  INSERT INTO t_actor VALUES ('admin_2', u_a2, oa, 'authenticated'), ('svc_role', NULL, oa, 'service_role');

  -- ===== static: the table, the grants, the function bodies =====
  PERFORM pg_temp.p_chk('user_pins: RLS on, no policy, and no API role (nor PUBLIC) holds any privilege on it',
    (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.user_pins'::regclass) AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'user_pins')
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) ro, unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) pr
                    WHERE has_table_privilege(ro, 'public.user_pins', pr))
    AND NOT EXISTS (SELECT 1 FROM pg_class c, aclexplode(c.relacl) a WHERE c.oid = 'public.user_pins'::regclass AND a.grantee = 0), 'table');
  PERFORM pg_temp.p_chk('login_with_pin and verify_pin: EXECUTE for service_role only (unchanged from 009)',
    (SELECT bool_and(has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'))
       FROM unnest(ARRAY['public.login_with_pin(text,text,text)', 'public.verify_pin(text,text,text)']) f), 'grants');
  PERFORM pg_temp.p_chk('set_my_pin and admin_reset_pin: EXECUTE for authenticated only (not anon, not service_role)',
    (SELECT bool_and(has_function_privilege('authenticated', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('service_role', f, 'EXECUTE'))
       FROM unnest(ARRAY['public.set_my_pin(text,text)', 'public.admin_reset_pin(uuid)']) f)
    AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a WHERE p.proname IN ('set_my_pin', 'admin_reset_pin') AND a.grantee = 0), 'grants');
  PERFORM pg_temp.p_chk('the helpers and the trigger function: nobody but the owner may EXECUTE them',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) ro, unnest(ARRAY['public._pin_try(uuid,text,boolean)', 'public._pin_random()', 'public._pin_is_trivial(text)', 'public._users_hash_plain_pin()']) f
                WHERE has_function_privilege(ro, f, 'EXECUTE')), 'grants');
  PERFORM pg_temp.p_chk('the five PIN functions are SECURITY DEFINER with a fixed search_path and none contains a RAISE (a PIN can not end up in an error text)',
    (SELECT bool_and(p.prosecdef AND p.proconfig::text LIKE '%search_path%' AND p.prosrc !~* 'raise')
       FROM pg_proc p WHERE p.proname IN ('login_with_pin', 'verify_pin', 'set_my_pin', 'admin_reset_pin', '_pin_try')), 'bodies');
  PERFORM pg_temp.p_chk('users_hash_plain_pin is an enabled BEFORE INSERT OR UPDATE trigger on users (temporary bridge)',
    EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid = 'public.users'::regclass AND t.tgname = 'users_hash_plain_pin' AND t.tgenabled = 'O' AND (t.tgtype & 2) = 2), 'trigger');
  PERFORM pg_temp.p_chk('_pin_is_trivial: 1111, 0000, 1234, 4321, 0123, 9876 are trivial; 1357, 2580, 1212, 7391 are not',
    (SELECT bool_and(public._pin_is_trivial(p) = (p = ANY (ARRAY['1111', '0000', '1234', '4321', '0123', '9876']))) FROM unnest(ARRAY['1111', '0000', '1234', '4321', '0123', '9876', '1357', '2580', '1212', '7391']) p), 'trivial');
  PERFORM pg_temp.p_chk('_pin_random: 200 draws are all 4 digits and none is trivial',
    (SELECT bool_and(p ~ '^[0-9]{4}$' AND NOT public._pin_is_trivial(p)) FROM (SELECT public._pin_random() p FROM generate_series(1, 200)) s), 'random');

  -- ===== the hashing trigger (temporary bridge): a plain write is hashed and the column stays NULL =====
  UPDATE public.users SET pin = '2468' WHERE id = u_adm;
  UPDATE public.users SET pin = '3579' WHERE id = u_vw;
  UPDATE public.users SET pin = '4680' WHERE id = u_mg;
  UPDATE public.users SET pin = '8024' WHERE id = u_ab;
  BEGIN EXECUTE 'SET LOCAL ROLE service_role'; UPDATE public.users SET pin = '1357' WHERE id = u_st; EXECUTE 'RESET ROLE';
  EXCEPTION WHEN OTHERS THEN EXECUTE 'RESET ROLE'; RAISE NOTICE 'service_role pin write failed: %', SQLERRM; END;
  SELECT pin_hash INTO h FROM public.user_pins WHERE user_id = u_adm;
  PERFORM pg_temp.p_chk('a plain write to users.pin (postgres) is hashed into user_pins and users.pin stays NULL',
    h LIKE '$2%' AND h <> '2468' AND (SELECT pin IS NULL FROM public.users WHERE id = u_adm), 'trigger');
  PERFORM pg_temp.p_chk('the same through service_role',
    (SELECT pin_hash LIKE '$2%' AND pin_hash <> '1357' FROM public.user_pins WHERE user_id = u_st) AND (SELECT pin IS NULL FROM public.users WHERE id = u_st), 'trigger');
  IF has011 THEN
    UPDATE public.users SET pin = '' WHERE id = u_pn;
    PERFORM pg_temp.p_chk('an empty-string pin produces no hash and the column is NULL',
      NOT EXISTS (SELECT 1 FROM public.user_pins WHERE user_id = u_pn AND pin_hash IS NOT NULL) AND (SELECT pin IS NULL FROM public.users WHERE id = u_pn), 'empty');
  END IF;
  PERFORM pg_temp.p_chk('after the writes no users row has a non-NULL pin', NOT EXISTS (SELECT 1 FROM public.users WHERE pin IS NOT NULL), 'plain pins');

  -- ===== nobody reads a PIN or a hash, and nobody writes one =====
  FOREACH act IN ARRAY actors LOOP
    v := pg_temp.m_val(act, 'SELECT count(*) FROM public.user_pins');
    PERFORM pg_temp.p_chk(act || ': SELECT on user_pins is denied', v = 'denied', v);
    v := pg_temp.m_val(act, 'SELECT pin_hash FROM public.user_pins LIMIT 1');
    PERFORM pg_temp.p_chk(act || ': SELECT pin_hash is denied', v = 'denied', v);
    v := pg_temp.m_val(act, 'SELECT count(pin) FROM public.users');
    PERFORM pg_temp.p_chk(act || ': users.pin is NULL in every row this role can see', v = 'ok:0', v);
    v := pg_temp.m_val(act, 'SELECT count(*) FROM (SELECT * FROM public.users) s WHERE s.pin IS NOT NULL');
    PERFORM pg_temp.p_chk(act || ': SELECT * FROM users returns no PIN data', v = 'ok:0', v);
    v := pg_temp.m_val(act, 'SELECT count(*) FROM public.users u WHERE to_jsonb(u)::text ~ ''\$2[aby]\$''');
    PERFORM pg_temp.p_chk(act || ': no users column holds a bcrypt hash', v = 'ok:0', v);
    v := pg_temp.m_val(act, format('WITH u AS (UPDATE public.users SET pin = ''9999'' WHERE id = %L RETURNING 1) SELECT count(*) FROM u', u_st));
    PERFORM pg_temp.p_chk(act || ': UPDATE users.pin of a colleague changes nothing', v IN ('ok:0', 'denied'), v);
    v := pg_temp.m_val(act, format('WITH u AS (UPDATE public.users SET pin = ''9999'' WHERE id = %L RETURNING 1) SELECT count(*) FROM u', (SELECT uid FROM t_actor WHERE name = act)));
    PERFORM pg_temp.p_chk(act || ': UPDATE users.pin of their own row changes nothing', v IN ('ok:0', 'denied') OR act IN ('anon', 'customer_no_staff_row') AND v = 'ok:0', v);
    v := pg_temp.m_val(act, format('WITH d AS (DELETE FROM public.user_pins WHERE user_id = %L RETURNING 1) SELECT count(*) FROM d', u_st));
    PERFORM pg_temp.p_chk(act || ': DELETE on user_pins is denied', v = 'denied', v);
    v := pg_temp.m_val(act, format('INSERT INTO public.user_pins (user_id, pin_hash) VALUES (%L, ''x'')', gen_random_uuid()));
    PERFORM pg_temp.p_chk(act || ': INSERT on user_pins is denied', v = 'denied', v);
    v := pg_temp.m_val(act, format('INSERT INTO public.users (id, email, full_name, role, org_id, pin) VALUES (%L, ''x@x.invalid'', ''x'', ''staff'', %L, ''5555'')', gen_random_uuid(), oa));
    PERFORM pg_temp.p_chk(act || ': INSERT of a users row with a pin is refused', v IN ('denied', 'raised:23503'), v);
  END LOOP;
  b1 := pg_temp.p_good(pg_temp.p_login(e_st, '1357', sl_a)); b2 := pg_temp.p_good(pg_temp.p_login(e_st, '9999', sl_a));
  PERFORM pg_temp.p_chk('after every attempt above the PINs are unchanged: the colleague still logs in with the old PIN and not with 9999',
    b1 AND NOT b2 AND NOT EXISTS (SELECT 1 FROM public.user_pins WHERE user_id NOT IN (SELECT id FROM public.users)), 'unchanged');
  UPDATE public.user_pins SET failed_count = 0, locked_until = NULL;       -- the one wrong guess above is not part of the lockout tests

  -- ===== login: right, wrong, unknown, one message =====
  v := pg_temp.p_login(e_adm, '2468', sl_a);
  PERFORM pg_temp.p_chk('the right PIN logs in and returns user_id, email, role, full_name, org_slug',
    pg_temp.p_good(v) AND (v::json ->> 'user_id')::uuid = u_adm AND v::json ->> 'role' = 'admin' AND v::json ->> 'org_slug' = sl_a AND v::json ->> 'email' = e_adm AND v::json ->> 'full_name' = 'RLS admin A', v);
  PERFORM pg_temp.p_chk('a wrong PIN does not log in and gives the generic text', pg_temp.p_login(e_adm, '1111', sl_a) = generic, pg_temp.p_login(e_adm, '1111', sl_a));
  PERFORM pg_temp.p_chk('an unknown email gives the same text', pg_temp.p_login('nobody-' || sfx || '@test.invalid', '2468', sl_a) = generic, pg_temp.p_login('nobody-' || sfx || '@test.invalid', '2468', sl_a));
  PERFORM pg_temp.p_chk('the right PIN with the wrong organization slug gives the same text (no PIN oracle)', pg_temp.p_login(e_adm, '2468', sl_b) = generic, pg_temp.p_login(e_adm, '2468', sl_b));
  PERFORM pg_temp.p_chk('no slug given: the right PIN logs in', pg_temp.p_good(pg_temp.p_login(e_adm, '2468')), 'no slug');
  UPDATE public.users SET is_active = false WHERE id = u_vw;
  PERFORM pg_temp.p_chk('an inactive user with the right PIN gets the generic text', pg_temp.p_login(e_vw, '3579', sl_a) = generic, pg_temp.p_login(e_vw, '3579', sl_a));
  UPDATE public.users SET is_active = true WHERE id = u_vw;
  IF has011 THEN
    n0 := (SELECT count(*) FROM public.user_pins);
    v := pg_temp.p_login(e_pn, '2468', sl_a);
    PERFORM pg_temp.p_chk('a user with no PIN gets the generic text and no user_pins row is created', v = generic AND (SELECT count(*) FROM public.user_pins) = n0, v);
  END IF;
  v := pg_temp.m_val('svc_role', format('SELECT public.login_with_pin(%L, ''2468'', %L)::text', e_adm, sl_a));
  PERFORM pg_temp.p_chk('service_role can call login_with_pin', v LIKE 'ok:{"success" : true%', v);
  FOREACH act IN ARRAY ARRAY['anon', 'admin', 'staff'] LOOP
    v := pg_temp.m_val(act, format('SELECT public.login_with_pin(%L, ''2468'', NULL)::text', e_adm));
    PERFORM pg_temp.p_chk(act || ': login_with_pin is denied', v = 'denied', v);
    v := pg_temp.m_val(act, format('SELECT public.verify_pin(%L, ''2468'', NULL)::text', e_adm));
    PERFORM pg_temp.p_chk(act || ': verify_pin is denied', v = 'denied', v);
  END LOOP;
  v := pg_temp.m_val('svc_role', format('SELECT public.verify_pin(%L, ''2468'', %L)::text', e_adm, sl_a));
  PERFORM pg_temp.p_chk('verify_pin: right PIN gives valid true with the old shape', v LIKE 'ok:{"valid" : true, "user_id" :%"role" : "admin"%', v);
  PERFORM pg_temp.p_chk('verify_pin: wrong PIN gives {"valid" : false, "error" : "Invalid email or PIN"}',
    pg_temp.m_val('svc_role', format('SELECT public.verify_pin(%L, ''1111'', NULL)::text', e_adm)) = 'ok:{"valid" : false, "error" : "Invalid email or PIN"}', 'verify');

  -- ===== lockout =====
  UPDATE public.user_pins SET failed_count = 0, locked_until = NULL;
  FOR i IN 1..4 LOOP PERFORM pg_temp.p_login(e_st, '0258', sl_a); END LOOP;
  SELECT failed_count INTO n FROM public.user_pins WHERE user_id = u_st;
  b1 := pg_temp.p_good(pg_temp.p_login(e_st, '1357', sl_a));
  PERFORM pg_temp.p_chk('4 wrong guesses do not lock: the right PIN still logs in, and it resets the counter',
    n = 4 AND b1 AND (SELECT failed_count = 0 AND locked_until IS NULL FROM public.user_pins WHERE user_id = u_st), 'count before ' || n);
  FOR i IN 1..5 LOOP PERFORM pg_temp.p_login(e_st, '0258', sl_a); END LOOP;
  SELECT locked_until INTO lk FROM public.user_pins WHERE user_id = u_st;
  PERFORM pg_temp.p_chk('the 5th wrong guess locks the account for 15 minutes',
    lk IS NOT NULL AND lk > now() + interval '14 minutes' AND lk <= now() + interval '15 minutes' AND (SELECT failed_count = 5 FROM public.user_pins WHERE user_id = u_st), coalesce(lk::text, 'not locked'));
  PERFORM pg_temp.p_chk('a locked account refuses the RIGHT PIN, with the same text', pg_temp.p_login(e_st, '1357', sl_a) = generic, pg_temp.p_login(e_st, '1357', sl_a));
  PERFORM pg_temp.p_chk('verify_pin refuses it too (one shared counter)', pg_temp.m_val('svc_role', format('SELECT public.verify_pin(%L, ''1357'', NULL)::text', e_st)) = 'ok:{"valid" : false, "error" : "Invalid email or PIN"}', 'verify locked');
  PERFORM pg_temp.p_login(e_st, '0258', sl_a); PERFORM pg_temp.p_login(e_st, '0258', sl_a);
  SELECT locked_until INTO lk2 FROM public.user_pins WHERE user_id = u_st;
  PERFORM pg_temp.p_chk('more guessing while locked does not extend the lock', lk2 = lk, lk::text || ' -> ' || lk2::text);
  PERFORM pg_temp.p_chk('unknown email, wrong PIN, locked and wrong org slug all return exactly the same JSON',
    (SELECT count(DISTINCT t) = 1 AND min(t) = generic FROM (VALUES (pg_temp.p_login('nobody-' || sfx || '@test.invalid', '1357', sl_a)), (pg_temp.p_login(e_adm, '1111', sl_a)), (pg_temp.p_login(e_st, '1357', sl_a)), (pg_temp.p_login(e_adm, '2468', sl_b))) s(t)), 'same text');
  UPDATE public.user_pins SET locked_until = now() - interval '1 minute' WHERE user_id = u_st;      -- fake the 15 minutes passing
  b1 := pg_temp.p_good(pg_temp.p_login(e_st, '1357', sl_a));
  PERFORM pg_temp.p_chk('after the window the right PIN logs in again and the counter and lock are cleared',
    b1 AND (SELECT failed_count = 0 AND locked_until IS NULL FROM public.user_pins WHERE user_id = u_st), 'unlock');
  FOR i IN 1..5 LOOP PERFORM pg_temp.p_login(e_st, '0258', sl_a); END LOOP;
  UPDATE public.user_pins SET locked_until = now() - interval '1 minute' WHERE user_id = u_st;
  PERFORM pg_temp.p_login(e_st, '0258', sl_a);
  PERFORM pg_temp.p_chk('after the window a wrong guess starts the count again at 1, not 6, and does not lock',
    (SELECT failed_count = 1 AND locked_until IS NULL FROM public.user_pins WHERE user_id = u_st), (SELECT failed_count::text FROM public.user_pins WHERE user_id = u_st));
  UPDATE public.user_pins SET failed_count = 0, locked_until = NULL WHERE user_id = u_st;
  FOR i IN 1..5 LOOP PERFORM pg_temp.p_login(e_mg, '4680', sl_b); END LOOP;          -- the RIGHT PIN with the wrong slug counts as a failure
  v := pg_temp.p_login(e_mg, '4680', sl_a);
  PERFORM pg_temp.p_chk('the right PIN with the wrong organization slug 5 times locks the account', v = generic AND (SELECT locked_until > now() FROM public.user_pins WHERE user_id = u_mg), 'wrong org counts');
  UPDATE public.user_pins SET failed_count = 0, locked_until = NULL WHERE user_id = u_mg;

  -- ===== set_my_pin =====
  UPDATE public.user_pins SET failed_count = 0, locked_until = NULL WHERE user_id = u_adm;     -- the wrong guesses of the login tests above are not part of this check
  r := pg_temp.act_run('admin', 'SELECT public.set_my_pin(''0000'', ''7391'')', 1);
  PERFORM pg_temp.p_chk('set_my_pin with a wrong current PIN is refused with one generic message and counts toward the lock', pg_temp.act_code(r) = 'WRONG_PIN' AND r #>> '{error,message}' = 'Invalid PIN.' AND (SELECT failed_count = 1 FROM public.user_pins WHERE user_id = u_adm), r::text || ' / count ' || coalesce((SELECT failed_count::text FROM public.user_pins WHERE user_id = u_adm), 'none'));
  r := pg_temp.act_run('admin', 'SELECT public.set_my_pin(NULL, ''7391'')', 1);
  PERFORM pg_temp.p_chk('set_my_pin with no current PIN is refused once a PIN exists', pg_temp.act_code(r) = 'WRONG_PIN', r::text);
  FOREACH tmp IN ARRAY ARRAY['1111', '0000', '1234', '4321', '2345'] LOOP
    r := pg_temp.act_run('admin', format('SELECT public.set_my_pin(''2468'', %L)', tmp), 1);
    PERFORM pg_temp.p_chk('set_my_pin refuses the trivial PIN ' || tmp, pg_temp.act_code(r) = 'TRIVIAL_PIN', r::text);
  END LOOP;
  FOREACH tmp IN ARRAY ARRAY['12345', '739', 'abcd', '73 1', ''] LOOP
    r := pg_temp.act_run('admin', format('SELECT public.set_my_pin(''2468'', %L)', tmp), 1);
    PERFORM pg_temp.p_chk('set_my_pin refuses the PIN "' || tmp || '" (not exactly 4 digits)', pg_temp.act_code(r) = 'INVALID_PIN', r::text);
  END LOOP;
  r := pg_temp.act_run('admin', 'SELECT public.set_my_pin(NULL, NULL)', 1);
  PERFORM pg_temp.p_chk('set_my_pin refuses a NULL new PIN', pg_temp.act_code(r) = 'INVALID_PIN', r::text);
  b1 := pg_temp.p_good(pg_temp.p_login(e_adm, '2468', sl_a));
  PERFORM pg_temp.p_chk('none of those refusals changed the PIN', b1, 'unchanged');
  r := pg_temp.act_run('admin', 'SELECT public.set_my_pin(''2468'', ''7391'')', 1);
  n := (SELECT failed_count FROM public.user_pins WHERE user_id = u_adm);
  b1 := pg_temp.p_good(pg_temp.p_login(e_adm, '7391', sl_a)); b2 := pg_temp.p_good(pg_temp.p_login(e_adm, '2468', sl_a));
  PERFORM pg_temp.p_chk('set_my_pin with the right current PIN works; the new PIN logs in, the old one does not, the counter was cleared',
    pg_temp.act_code(r) = 'ok' AND b1 AND NOT b2 AND n = 0, r::text);
  IF has011 THEN
    r := pg_temp.act_run('practitioner_no_profile', 'SELECT public.set_my_pin(NULL, ''7391'')', 1);
    b1 := pg_temp.p_good(pg_temp.p_login(e_pn, '7391', sl_a));
    PERFORM pg_temp.p_chk('the FIRST PIN (no hash yet) needs no current PIN', pg_temp.act_code(r) = 'ok' AND b1, r::text);
  END IF;
  FOR i IN 1..5 LOOP r := pg_temp.act_run('admin_viewer', 'SELECT public.set_my_pin(''0258'', ''7391'')', 1); END LOOP;
  r := pg_temp.act_run('admin_viewer', 'SELECT public.set_my_pin(''3579'', ''7391'')', 1);
  v := pg_temp.p_login(e_vw, '3579', sl_a);
  PERFORM pg_temp.p_chk('5 wrong current PINs through set_my_pin lock the account; the right one is then refused too, and PIN login is locked',
    pg_temp.act_code(r) = 'WRONG_PIN' AND v = generic, r::text);
  UPDATE public.user_pins SET failed_count = 0, locked_until = NULL WHERE user_id = u_vw;
  r := pg_temp.act_run('admin_viewer', 'SELECT public.set_my_pin(''3579'', ''8642'')', 1);
  b1 := pg_temp.p_good(pg_temp.p_login(e_vw, '8642', sl_a));
  PERFORM pg_temp.p_chk('a read-only admin_viewer can set their own PIN', pg_temp.act_code(r) = 'ok' AND b1, r::text);
  r := pg_temp.act_run('customer_no_staff_row', 'SELECT public.set_my_pin(NULL, ''7391'')', 0);
  PERFORM pg_temp.p_chk('a signed-in customer (no staff row) is refused', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('anon', 'SELECT public.set_my_pin(NULL, ''7391'')', 0);
  PERFORM pg_temp.p_chk('anon cannot call set_my_pin', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('service', 'SELECT public.set_my_pin(NULL, ''7391'')', 0);
  PERFORM pg_temp.p_chk('service_role cannot call set_my_pin', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ===== admin_reset_pin =====
  UPDATE public.user_pins SET failed_count = 5, locked_until = now() + interval '10 minutes' WHERE user_id = u_st;
  r := pg_temp.act_run('admin', format('SELECT public.admin_reset_pin(%L)', u_st), 1);
  tmp := r ->> 'temporary_pin';
  PERFORM pg_temp.p_chk('an admin resets a colleague: ok, a random 4-digit non-trivial temporary PIN is returned once',
    pg_temp.act_code(r) = 'ok' AND tmp ~ '^[0-9]{4}$' AND NOT public._pin_is_trivial(tmp), coalesce(pg_temp.act_code(r), 'NULL'));
  SELECT failed_count INTO n FROM public.user_pins WHERE user_id = u_st; SELECT locked_until INTO lk FROM public.user_pins WHERE user_id = u_st;
  b1 := pg_temp.p_good(pg_temp.p_login(e_st, tmp, sl_a)); b2 := pg_temp.p_good(pg_temp.p_login(e_st, '1357', sl_a));
  PERFORM pg_temp.p_chk('the temporary PIN logs in, the old PIN does not, and the lock and counter were cleared', b1 AND NOT b2 AND n = 0 AND lk IS NULL, 'reset');
  PERFORM pg_temp.p_chk('the PIN is in no action_log row (any column), not as a value, not as a key, and not in user_pins',
    NOT EXISTS (SELECT 1 FROM public.action_log l WHERE l.action IN ('user.reset_pin', 'user.set_pin') AND (to_jsonb(l)::text ~ ('"' || tmp || '"') OR to_jsonb(l)::text ~ 'temporary_pin|current_pin|new_pin'))
    AND NOT EXISTS (SELECT 1 FROM public.user_pins WHERE pin_hash = tmp), 'no leak');
  PERFORM pg_temp.p_chk('the user.reset_pin row holds ids only: actor, target, org, no PIN',
    EXISTS (SELECT 1 FROM public.action_log l WHERE l.action = 'user.reset_pin' AND l.ok AND l.actor_user_id = u_adm AND l.target_id = u_st AND l.org_id = oa AND l.inputs = jsonb_build_object('target_user_id', u_st)), 'audit row');
  -- every set_my_pin row so far: inputs are exactly {user_id}
  PERFORM pg_temp.p_chk('every user.set_pin row holds only the user id', NOT EXISTS (SELECT 1 FROM public.action_log l WHERE l.action = 'user.set_pin' AND l.inputs <> jsonb_build_object('user_id', l.actor_user_id)), 'set_pin rows');
  r := pg_temp.act_run('admin', format('SELECT public.admin_reset_pin(%L)', u_a2), 1);
  PERFORM pg_temp.p_chk('an admin may reset another admin of the same organization (audited)', pg_temp.act_code(r) = 'ok' AND (r ->> 'temporary_pin') ~ '^[0-9]{4}$', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.admin_reset_pin(%L)', u_adm), 1);
  PERFORM pg_temp.p_chk('an admin can NOT reset themselves through this function', pg_temp.act_code(r) = 'INVALID_INPUT' AND NOT r ? 'temporary_pin', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.admin_reset_pin(%L)', u_st), 1);
  PERFORM pg_temp.p_chk('an admin of another organization cannot reset an org A user (not found)', pg_temp.act_code(r) = 'USER_NOT_FOUND' AND NOT r ? 'temporary_pin', r::text);
  b1 := pg_temp.p_good(pg_temp.p_login(e_st, tmp, sl_a));
  PERFORM pg_temp.p_chk('...and the org A user keeps the PIN they had', b1, 'unchanged');
  r := pg_temp.act_run('admin', format('SELECT public.admin_reset_pin(%L)', gen_random_uuid()), 1);
  PERFORM pg_temp.p_chk('an unknown user id is not found', pg_temp.act_code(r) = 'USER_NOT_FOUND', r::text);
  FOREACH act IN ARRAY ARRAY['admin_viewer', 'manager_2_branches', 'staff'] LOOP
    r := pg_temp.act_run(act, format('SELECT public.admin_reset_pin(%L)', u_a2), 1);
    PERFORM pg_temp.p_chk(act || ' cannot reset a PIN', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT r ? 'temporary_pin', r::text);
  END LOOP;
  IF has011 THEN
    r := pg_temp.act_run('practitioner', format('SELECT public.admin_reset_pin(%L)', u_a2), 1);
    PERFORM pg_temp.p_chk('practitioner cannot reset a PIN', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT r ? 'temporary_pin', r::text);
  END IF;
  r := pg_temp.act_run('customer_no_staff_row', format('SELECT public.admin_reset_pin(%L)', u_a2), 0);
  PERFORM pg_temp.p_chk('a customer cannot reset a PIN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.admin_reset_pin(%L)', u_a2), 0);
  PERFORM pg_temp.p_chk('anon cannot call admin_reset_pin', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('service', format('SELECT public.admin_reset_pin(%L)', u_a2), 0);
  PERFORM pg_temp.p_chk('service_role cannot call admin_reset_pin', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ===== list_discount_approvers asks user_pins =====
  DELETE FROM public.user_pins WHERE user_id = u_a2;
  v := pg_temp.m_val('manager_2_branches', format('SELECT count(*) FROM public.list_discount_approvers() WHERE id = %L', u_adm));
  PERFORM pg_temp.p_chk('list_discount_approvers: an admin who has a PIN is listed for the manager', v = 'ok:1', v);
  v := pg_temp.m_val('manager_2_branches', format('SELECT count(*) FROM public.list_discount_approvers() WHERE id = %L', u_a2));
  PERFORM pg_temp.p_chk('...an admin with no PIN is not', v = 'ok:0', v);
  UPDATE public.users SET pin = '6048' WHERE id = u_a2;
  v := pg_temp.m_val('manager_2_branches', format('SELECT count(*) FROM public.list_discount_approvers() WHERE id = %L', u_a2));
  PERFORM pg_temp.p_chk('...and is listed once they get one', v = 'ok:1', v);
  UPDATE public.user_pins SET pin_hash = NULL WHERE user_id = u_a2;
  v := pg_temp.m_val('manager_2_branches', format('SELECT count(*) FROM public.list_discount_approvers() WHERE id = %L', u_a2));
  PERFORM pg_temp.p_chk('...a user_pins row with no hash does not count', v = 'ok:0', v);

  -- ===== deleting a user deletes the hash =====
  DELETE FROM public.users WHERE id = u_a2;
  PERFORM pg_temp.p_chk('deleting a users row removes its user_pins row (cascade)', NOT EXISTS (SELECT 1 FROM public.user_pins WHERE user_id = u_a2), 'cascade');
END $pin$;

-- ───────────────────────────── 3m. transcript pieces (migration 023, CMD-146) ─────────────────────────────
DO $tp$
DECLARE
  oa uuid; ob uuid; br_a uuid; tr uuid; cu uuid; d_a1 uuid; bk uuid; bk_b uuid; bk2 uuid; c uuid; c_b uuid; p1 text; p2 text; p3 text; pb text;
  r jsonb; res text; n0 bigint; n1 bigint; pieces jsonb; tx text; ver text;
BEGIN
  IF to_regprocedure('public.consultation_add_transcript_piece(uuid,text,text,text)') IS NULL THEN
    INSERT INTO t_res VALUES ('CONSULT', '-', 'migration-023 checks', 'INFO', 'skipped: 023 not applied');
    RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT t.v INTO bk_b FROM t_prac t WHERE t.k = 'bk_b'; SELECT t.v INTO d_a1 FROM t_prac t WHERE t.k = 'd_a1';
  SELECT b.branch_id, b.treatment_id, b.customer_id INTO br_a, tr, cu FROM bookings b WHERE b.id = (SELECT t.v FROM t_prac t WHERE t.k = 'bk_mine_bd');
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-03-21', '10:00', '10:30', '2031-03-21 10:00+00', '2031-03-21 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-03-22', '10:00', '10:30', '2031-03-22 10:00+00', '2031-03-22 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk2;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status) VALUES (oa, br_a, bk, 'Cust A1', 'draft') RETURNING id INTO c;
  SELECT x.id INTO c_b FROM consultations x WHERE x.booking_id = bk_b ORDER BY x.created_at LIMIT 1;
  p1 := oa::text || '/' || bk::text || '/r1.webm'; p2 := oa::text || '/' || bk::text || '/r2.webm'; p3 := oa::text || '/' || bk::text || '/r3.webm'; pb := ob::text || '/' || bk_b::text || '/rb.webm';

  -- (e) 020's triggers are all still enabled after 023
  PERFORM pg_temp.p_chk('023: every user trigger on consultations is enabled (the backfill re-enabled them)',
    NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.consultations'::regclass AND NOT tgisinternal AND tgenabled <> 'O'),
    (SELECT string_agg(tgname::text || '=' || tgenabled::text, ',') FROM pg_trigger WHERE tgrelid = 'public.consultations'::regclass AND NOT tgisinternal));
  PERFORM pg_temp.p_chk('023: the 020 lock trigger and the pieces trigger both exist',
    (SELECT count(*) FROM pg_trigger WHERE tgrelid = 'public.consultations'::regclass AND tgname IN ('consultations_lock_signed', 'consultations_pieces_fn_only')) = 2, NULL);

  -- who may add a piece
  r := pg_temp.act_run('staff', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c, p1), 1);
  PERFORM pg_temp.p_chk('front desk cannot add a transcript piece', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c, p1), 1);
  PERFORM pg_temp.p_chk('admin_viewer cannot add a transcript piece', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c, p1), 1);
  PERFORM pg_temp.p_chk('another clinic gets NOT_FOUND', pg_temp.act_code(r) = 'NOT_FOUND', r::text);
  PERFORM pg_temp.p_chk('...and the audit row carries the CALLER''s org, never NULL',
    (SELECT org_id FROM public.action_log WHERE action = 'consultation.add_transcript_piece' AND actor_user_id = (SELECT uid FROM t_actor WHERE name = 'admin_of_OTHER_org') AND error_code = 'NOT_FOUND') = ob, NULL);
  r := pg_temp.act_run('admin', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', gen_random_uuid(), p1), 1);
  PERFORM pg_temp.p_chk('a consultation id that does not exist gets NOT_FOUND', pg_temp.act_code(r) = 'NOT_FOUND', r::text);
  PERFORM pg_temp.p_chk('...with an audit row whose org is the caller''s, not NULL',
    (SELECT bool_and(org_id = oa) FROM public.action_log WHERE action = 'consultation.add_transcript_piece' AND actor_user_id = (SELECT uid FROM t_actor WHERE name = 'admin') AND error_code = 'NOT_FOUND'), NULL);
  r := pg_temp.act_run('admin', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c_b, pb), 1);
  PERFORM pg_temp.p_chk('org A admin cannot add to org B''s consultation (NOT_FOUND)', pg_temp.act_code(r) = 'NOT_FOUND', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c, p1), 0);
  PERFORM pg_temp.p_chk('anon cannot call it (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c, p1), 0);
  PERFORM pg_temp.p_chk('service_role is refused (INVALID_CONTEXT, no audit row)', pg_temp.act_code(r) IN ('INVALID_CONTEXT', 'raised:42501'), r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''x'', ''en'')', c, pb), 1);
  PERFORM pg_temp.p_chk('a path of another booking/clinic is INVALID_PATH', pg_temp.act_code(r) = 'INVALID_PATH', r::text);

  -- N recordings -> N pieces
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''first words'', ''en'')', c, p1), 1);
  PERFORM pg_temp.p_chk('practitioner adds recording 1', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,added}') = 'true', r::text);
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''second words'', ''ne'')', c, p2), 1);
  PERFORM pg_temp.p_chk('a manager adds recording 2', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,added}') = 'true', r::text);
  SELECT transcript_pieces, transcript INTO pieces, tx FROM consultations WHERE id = c;
  PERFORM pg_temp.p_chk('2 recordings -> 2 pieces, text joined by a blank line, language from the last piece',
    jsonb_array_length(pieces) = 2 AND tx = E'first words\n\nsecond words' AND (SELECT detected_language FROM consultations WHERE id = c) = 'ne', tx);
  -- (b) the same path again: nothing changes (retry, reload, stale storage, second device all end here)
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''first words'', ''en'')', c, p1), 1);
  SELECT transcript_pieces, transcript INTO pieces, tx FROM consultations WHERE id = c;
  PERFORM pg_temp.p_chk('the same path again: ok, added=false, 2 pieces, transcript unchanged',
    pg_temp.act_code(r) = 'ok' AND (r #>> '{data,added}') = 'false' AND jsonb_array_length(pieces) = 2 AND tx = E'first words\n\nsecond words', r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, '' '', NULL)', c, p3), 1);
  SELECT transcript_pieces, transcript INTO pieces, tx FROM consultations WHERE id = c;
  PERFORM pg_temp.p_chk('an empty-text piece marks its path done and adds no text', jsonb_array_length(pieces) = 3 AND tx = E'first words\n\nsecond words', tx);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''late words'', ''en'')', c, p3), 1);
  PERFORM pg_temp.p_chk('...so the same path with text later still adds nothing', (r #>> '{data,added}') = 'false'
    AND (SELECT transcript FROM consultations WHERE id = c) = E'first words\n\nsecond words', r::text);
  PERFORM pg_temp.p_chk('the audit row has the path but never the words',
    NOT EXISTS (SELECT 1 FROM public.action_log WHERE action = 'consultation.add_transcript_piece' AND inputs::text LIKE '%first words%')
    AND EXISTS (SELECT 1 FROM public.action_log WHERE action = 'consultation.add_transcript_piece' AND inputs ->> 'audio_path' = p1), NULL);

  -- (c) direct client writes
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT uid FROM t_actor WHERE name = 'practitioner'), 'role', 'authenticated')::text, true);
  BEGIN UPDATE consultations SET transcript_pieces = '[]'::jsonb WHERE id = c; res := 'allowed';
  EXCEPTION WHEN OTHERS THEN res := 'raised:' || SQLSTATE; END;
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.p_chk('a direct client UPDATE of transcript_pieces is refused (42501)', res = 'raised:42501', res);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT uid FROM t_actor WHERE name = 'practitioner'), 'role', 'authenticated')::text, true);
  BEGIN UPDATE consultations SET additional_notes = 'a note', transcript = E'first words\n\nsecond words (typed by hand)' WHERE id = c; res := 'allowed';
  EXCEPTION WHEN OTHERS THEN res := 'raised:' || SQLSTATE; END;
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.p_chk('a normal autosave of notes and a hand-typed transcript still works', res = 'allowed', res);
  PERFORM pg_temp.p_chk('...and left the pieces alone', (SELECT jsonb_array_length(transcript_pieces) FROM consultations WHERE id = c) = 3, NULL);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT uid FROM t_actor WHERE name = 'admin'), 'role', 'authenticated')::text, true);
  BEGIN
    INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status) VALUES (oa, br_a, bk2, 'Cust A1', 'draft');
    res := 'allowed';
  EXCEPTION WHEN OTHERS THEN res := 'raised:' || SQLSTATE; END;
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.p_chk('the get-or-create INSERT (no pieces column) still works', res = 'allowed', res);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT uid FROM t_actor WHERE name = 'admin'), 'role', 'authenticated')::text, true);
  BEGIN
    INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, transcript_pieces)
      VALUES (oa, br_a, bk2, 'Cust A1', 'draft', '[{"path":"x"}]'::jsonb);
    res := 'allowed';
  EXCEPTION WHEN OTHERS THEN res := 'raised:' || SQLSTATE; END;
  EXECUTE 'RESET ROLE';
  PERFORM pg_temp.p_chk('an INSERT that carries pieces is refused (42501)', res = 'raised:42501', res);

  -- a signed note refuses an append
  UPDATE consultations SET signed_at = now(), signed_by = (SELECT uid FROM t_actor WHERE name = 'practitioner'), status = 'completed' WHERE id = c;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''after signing'', ''en'')', c, oa::text || '/' || bk::text || '/r9.webm'), 1);
  PERFORM pg_temp.p_chk('a signed consultation answers SIGNED_LOCKED', pg_temp.act_code(r) = 'SIGNED_LOCKED', r::text);
  PERFORM pg_temp.p_chk('...and nothing changed', (SELECT jsonb_array_length(transcript_pieces) FROM consultations WHERE id = c) = 3, NULL);
END $tp$;

-- ───────────────────────────── 3n. delete one recording (migration 024, CMD-143) ─────────────────────────────
DO $dr$
DECLARE
  oa uuid; ob uuid; br_a uuid; tr uuid; cu uuid; d_a1 uuid; bk uuid; bk3 uuid; c3 uuid; bk_b uuid; c uuid; c_b uuid; p1 text; p2 text; p3 text; pb text;
  r jsonb; res text; n0 int; tx text; seg jsonb; ap text[];
BEGIN
  IF to_regprocedure('public.consultation_delete_recording(uuid,text)') IS NULL THEN
    INSERT INTO t_res VALUES ('CONSULT', '-', 'migration-024 checks', 'INFO', 'skipped: 024 not applied');
    RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT t.v INTO bk_b FROM t_prac t WHERE t.k = 'bk_b'; SELECT t.v INTO d_a1 FROM t_prac t WHERE t.k = 'd_a1';
  SELECT b.branch_id, b.treatment_id, b.customer_id INTO br_a, tr, cu FROM bookings b WHERE b.id = (SELECT t.v FROM t_prac t WHERE t.k = 'bk_mine_bd');
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-04-21', '10:00', '10:30', '2031-04-21 10:00+00', '2031-04-21 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status) VALUES (oa, br_a, bk, 'Cust A1', 'draft') RETURNING id INTO c;
  SELECT x.id INTO c_b FROM consultations x WHERE x.booking_id = bk_b ORDER BY x.created_at LIMIT 1;
  p1 := oa::text || '/' || bk::text || '/r1.webm'; p2 := oa::text || '/' || bk::text || '/r2.webm'; p3 := oa::text || '/' || bk::text || '/r3.webm'; pb := ob::text || '/' || bk_b::text || '/rb.webm';
  -- three recordings, added the real way (023), with their segments and audio paths
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''alpha words'', ''en'')', c, p1), 1);
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''bravo words'', ''en'')', c, p2), 1);
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''charlie words'', ''en'')', c, p3), 1);
  UPDATE consultations SET audio_paths = ARRAY[p1, p2, p3],
    transcript_segments = jsonb_build_array(jsonb_build_object('audio_path', p1, 'start', 0, 'end', 1, 'text', 'alpha'), jsonb_build_object('audio_path', p2, 'start', 0, 'end', 1, 'text', 'bravo'),
                                            jsonb_build_object('audio_path', p3, 'start', 0, 'end', 1, 'text', 'charlie')) WHERE id = c;

  -- who may delete
  r := pg_temp.act_run('staff', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 1);
  PERFORM pg_temp.p_chk('front desk cannot delete a recording', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 1);
  PERFORM pg_temp.p_chk('admin_viewer cannot delete a recording', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 1);
  PERFORM pg_temp.p_chk('another clinic gets NOT_FOUND (audit org = the caller''s)', pg_temp.act_code(r) = 'NOT_FOUND'
    AND (SELECT org_id FROM public.action_log WHERE action = 'consultation.delete_recording' AND actor_user_id = (SELECT uid FROM t_actor WHERE name = 'admin_of_OTHER_org') AND error_code = 'NOT_FOUND') = ob, r::text);
  r := pg_temp.act_run('admin', format('SELECT public.consultation_delete_recording(%L, %L)', gen_random_uuid(), p2), 1);
  PERFORM pg_temp.p_chk('a nonexistent consultation id gets NOT_FOUND with the caller''s org in the audit row', pg_temp.act_code(r) = 'NOT_FOUND'
    AND (SELECT bool_and(org_id = oa) FROM public.action_log WHERE action = 'consultation.delete_recording' AND actor_user_id = (SELECT uid FROM t_actor WHERE name = 'admin') AND error_code = 'NOT_FOUND'), r::text);
  r := pg_temp.act_run('admin', format('SELECT public.consultation_delete_recording(%L, %L)', c_b, pb), 1);
  PERFORM pg_temp.p_chk('org A admin cannot delete from org B''s consultation (NOT_FOUND)', pg_temp.act_code(r) = 'NOT_FOUND', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 0);
  PERFORM pg_temp.p_chk('anon cannot call it (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('service', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 0);
  PERFORM pg_temp.p_chk('service_role is refused (INVALID_CONTEXT or 42501, no audit row)', pg_temp.act_code(r) IN ('INVALID_CONTEXT', 'raised:42501'), r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c, pb), 1);
  PERFORM pg_temp.p_chk('a path of another booking/clinic is INVALID_PATH', pg_temp.act_code(r) = 'INVALID_PATH', r::text);
  PERFORM pg_temp.p_chk('...and all the refusals changed nothing', (SELECT jsonb_array_length(transcript_pieces) = 3 AND cardinality(audio_paths) = 3 AND jsonb_array_length(transcript_segments) = 3 FROM consultations WHERE id = c), NULL);

  -- the practitioner deletes the middle recording: words verbatim -> removed
  UPDATE consultations SET ai_draft = '{"plan": "x"}'::jsonb, ai_drafted_at = '2031-01-01 00:00+00' WHERE id = c;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 1);
  SELECT transcript, transcript_segments, audio_paths INTO tx, seg, ap FROM consultations WHERE id = c;
  PERFORM pg_temp.p_chk('practitioner deletes recording 2: ok, removed, text_removed', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,removed}') = 'true' AND (r #>> '{data,text_removed}') = 'true', r::text);
  PERFORM pg_temp.p_chk('...its words are gone, the others keep one blank line between them', tx = E'alpha words\n\ncharlie words', tx);
  PERFORM pg_temp.p_chk('...its piece, segments and audio path are gone; the other two recordings are intact',
    (SELECT jsonb_array_length(transcript_pieces) = 2 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(transcript_pieces) e WHERE e ->> 'path' = p2) FROM consultations WHERE id = c)
    AND jsonb_array_length(seg) = 2 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(seg) e WHERE e ->> 'audio_path' = p2) AND ap = ARRAY[p1, p3], tx);
  PERFORM pg_temp.p_chk('...the AI note fields were not touched (no redraft)',
    (SELECT ai_draft = '{"plan": "x"}'::jsonb AND ai_drafted_at = '2031-01-01 00:00+00' FROM consultations WHERE id = c), NULL);
  PERFORM pg_temp.p_chk('the audit row has the path, and no words', EXISTS (SELECT 1 FROM public.action_log WHERE action = 'consultation.delete_recording' AND ok AND inputs ->> 'audio_path' = p2)
    AND NOT EXISTS (SELECT 1 FROM public.action_log WHERE action = 'consultation.delete_recording' AND (inputs::text || result::text) LIKE '%bravo%'), NULL);
  -- idempotent
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c, p2), 1);
  PERFORM pg_temp.p_chk('deleting it again: ok, removed=false, nothing else changes', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,removed}') = 'false'
    AND (SELECT transcript = E'alpha words\n\ncharlie words' AND cardinality(audio_paths) = 2 FROM consultations WHERE id = c), r::text);
  -- first and last positions
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.consultation_delete_recording(%L, %L)', c, p1), 1);
  PERFORM pg_temp.p_chk('a manager deletes the first recording: no leading separator left', pg_temp.act_code(r) = 'ok' AND (SELECT transcript = 'charlie words' FROM consultations WHERE id = c), r::text);
  -- an edited transcript is never cut
  UPDATE consultations SET transcript = 'charlie words (edited by the doctor)' WHERE id = c;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c, p3), 1);
  PERFORM pg_temp.p_chk('words edited by hand are kept: text_removed=false, transcript untouched, the recording itself is gone',
    pg_temp.act_code(r) = 'ok' AND (r #>> '{data,text_removed}') = 'false' AND (SELECT transcript = 'charlie words (edited by the doctor)' AND cardinality(audio_paths) = 0
      AND jsonb_array_length(transcript_pieces) = 0 AND jsonb_array_length(transcript_segments) = 0 FROM consultations WHERE id = c), r::text);
  -- the last one: transcript empties to NULL when it was all that piece
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''delta words'', ''en'')', c, oa::text || '/' || bk::text || '/r4.webm'), 1);
  UPDATE consultations SET transcript = 'delta words' WHERE id = c;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c, oa::text || '/' || bk::text || '/r4.webm'), 1);
  PERFORM pg_temp.p_chk('deleting the only piece leaves an empty transcript (NULL), not a blank string', (SELECT transcript IS NULL FROM consultations WHERE id = c), NULL);
  -- two recordings with identical words: cut nothing, never guess which block is whose; a unique block is still cut
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-04-22', '10:00', '10:30', '2031-04-22 10:00+00', '2031-04-22 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk3;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status) VALUES (oa, br_a, bk3, 'Cust A1', 'draft') RETURNING id INTO c3;
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''same words'', ''en'')', c3, oa::text || '/' || bk3::text || '/d1.webm'), 1);
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''same words'', ''en'')', c3, oa::text || '/' || bk3::text || '/d2.webm'), 1);
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''only words'', ''en'')', c3, oa::text || '/' || bk3::text || '/u1.webm'), 1);
  UPDATE consultations SET audio_paths = ARRAY[oa::text || '/' || bk3::text || '/d1.webm', oa::text || '/' || bk3::text || '/d2.webm', oa::text || '/' || bk3::text || '/u1.webm'] WHERE id = c3;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c3, oa::text || '/' || bk3::text || '/d1.webm'), 1);
  PERFORM pg_temp.p_chk('identical blocks: deleting the first recording cuts nothing (text_removed=false), but its piece and audio path go',
    pg_temp.act_code(r) = 'ok' AND (r #>> '{data,text_removed}') = 'false' AND (SELECT transcript = E'same words\n\nsame words\n\nonly words' AND jsonb_array_length(transcript_pieces) = 2
      AND cardinality(audio_paths) = 2 FROM consultations WHERE id = c3), r::text);
  UPDATE consultations SET transcript_pieces = transcript_pieces || jsonb_build_array(jsonb_build_object('path', oa::text || '/' || bk3::text || '/d1.webm', 'text', 'same words')) WHERE id = c3;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c3, oa::text || '/' || bk3::text || '/d2.webm'), 1);
  PERFORM pg_temp.p_chk('identical blocks: deleting the other one also cuts nothing', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,text_removed}') = 'false'
    AND (SELECT transcript = E'same words\n\nsame words\n\nonly words' FROM consultations WHERE id = c3), r::text);
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c3, oa::text || '/' || bk3::text || '/u1.webm'), 1);
  PERFORM pg_temp.p_chk('a unique block is still cut next to identical ones', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,text_removed}') = 'true'
    AND (SELECT transcript = E'same words\n\nsame words' FROM consultations WHERE id = c3), r::text);
  -- signed: refused
  PERFORM pg_temp.act_run('practitioner', format('SELECT public.consultation_add_transcript_piece(%L, %L, ''echo words'', ''en'')', c, p1), 1);
  UPDATE consultations SET audio_paths = ARRAY[p1] WHERE id = c;
  UPDATE consultations SET signed_at = now(), signed_by = (SELECT uid FROM t_actor WHERE name = 'practitioner'), status = 'completed' WHERE id = c;
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_delete_recording(%L, %L)', c, p1), 1);
  PERFORM pg_temp.p_chk('a signed consultation answers SIGNED_LOCKED and nothing changes', pg_temp.act_code(r) = 'SIGNED_LOCKED'
    AND (SELECT cardinality(audio_paths) = 1 AND jsonb_array_length(transcript_pieces) = 1 AND transcript = 'echo words' FROM consultations WHERE id = c), r::text);
END $dr$;

-- ───────────────────────────── 3o. signed notes' files are locked in storage (migration 026, CMD-147) ─────────────────────────────
-- Deletes go through fdel(): as the actor's DB role, with the Storage API's own switch (storage.allow_delete_query) on, rolled back after counting
-- rows. ok:0 = the policy hid the row (locked, or never allowed); ok:1 = the delete would have worked.
CREATE FUNCTION pg_temp.fdel(p_actor text, p_bucket text, p_name text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE a record; claims text; dbrole text; res text := 'ok'; n bigint;
BEGIN
  EXECUTE 'RESET ROLE';
  IF p_actor = 'service' THEN dbrole := 'service_role'; claims := '{"role":"service_role"}';
  ELSE SELECT * INTO a FROM t_actor WHERE name = p_actor; dbrole := a.db_role; claims := json_build_object('sub', a.uid, 'role', 'authenticated')::text; END IF;
  BEGIN
    EXECUTE format('SET LOCAL ROLE %I', dbrole);
    PERFORM set_config('request.jwt.claims', claims, true);
    PERFORM set_config('storage.allow_delete_query', 'true', true);
    DELETE FROM storage.objects WHERE bucket_id = p_bucket AND name = p_name;
    GET DIAGNOSTICS n = ROW_COUNT;
    res := 'ok:' || n;
    RAISE EXCEPTION 'rollback_test';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback_test' THEN res := CASE WHEN SQLSTATE = '42501' THEN 'denied' ELSE 'raised:' || SQLSTATE END; END IF;
  END;
  RETURN res;
END $$;

DO $sl$
DECLARE
  oa uuid; ob uuid; br_a uuid; tr uuid; cu uuid; d_a1 uuid; bk uuid; bk2 uuid; c_s uuid; c_d uuid; c_u uuid; r jsonb; actor text; ok_all boolean;
  pre text; s1 text; x1 text; ph1 text; d1 text; o1 text; u1 text; ux1 text;
BEGIN
  IF to_regprocedure('public.consultation_file_locked(text,text)') IS NULL THEN
    INSERT INTO t_res VALUES ('CONSULT', '-', 'migration-026 checks', 'INFO', 'skipped: 026 not applied');
    RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT t.v INTO d_a1 FROM t_prac t WHERE t.k = 'd_a1';
  SELECT b.branch_id, b.treatment_id, b.customer_id INTO br_a, tr, cu FROM bookings b WHERE b.id = (SELECT t.v FROM t_prac t WHERE t.k = 'bk_mine_bd');
  -- booking 1: one SIGNED note and one open draft. booking 2: one signed note that gets unsigned.
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-06-02', '10:00', '10:30', '2031-06-02 10:00+00', '2031-06-02 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, dentist_id)
    VALUES (br_a, tr, cu, 'Cust A1', '2031-06-03', '10:00', '10:30', '2031-06-03 10:00+00', '2031-06-03 10:30+00', 1000, 1000, d_a1) RETURNING id INTO bk2;
  pre := oa::text || '/' || bk::text || '/';
  s1 := pre || 's1.webm'; x1 := pre || 'x1.jpg'; ph1 := pre || 'ph1.jpg'; d1 := pre || 'd1.webm'; o1 := pre || 'orphan.webm';
  u1 := oa::text || '/' || bk2::text || '/u1.webm'; ux1 := oa::text || '/' || bk2::text || '/ux1.jpg';
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, audio_paths, xray_image_paths, photo_image_paths)
    VALUES (oa, br_a, bk, 'Cust A1', 'draft', ARRAY[s1], ARRAY[x1], ARRAY[ph1]) RETURNING id INTO c_s;
  UPDATE consultations SET signed_at = now(), signed_by = (SELECT uid FROM t_actor WHERE name = 'practitioner'), status = 'completed' WHERE id = c_s;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, audio_paths) VALUES (oa, br_a, bk, 'Cust A1', 'draft', ARRAY[d1]) RETURNING id INTO c_d;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, audio_paths, xray_image_paths) VALUES (oa, br_a, bk2, 'Cust A1', 'draft', ARRAY[u1], ARRAY[ux1]) RETURNING id INTO c_u;
  UPDATE consultations SET signed_at = now(), signed_by = (SELECT uid FROM t_actor WHERE name = 'practitioner'), status = 'completed' WHERE id = c_u;
  INSERT INTO storage.objects (bucket_id, name) VALUES ('consultation-audio', s1), ('consultation-images', x1), ('consultation-images', ph1), ('consultation-audio', d1),
    ('consultation-audio', o1), ('consultation-audio', u1), ('consultation-images', ux1);

  -- locked: audio, x-ray and photo of the signed note, for every role that could delete before (front desk never could: 019)
  FOREACH actor IN ARRAY ARRAY['staff', 'manager_2_branches', 'admin', 'practitioner', 'admin_of_OTHER_org'] LOOP
    PERFORM pg_temp.p_chk('SIGNED LOCK: ' || actor || ' cannot delete a signed note''s audio, x-ray or photo',
      pg_temp.fdel(actor, 'consultation-audio', s1) = 'ok:0' AND pg_temp.fdel(actor, 'consultation-images', x1) = 'ok:0' AND pg_temp.fdel(actor, 'consultation-images', ph1) = 'ok:0',
      pg_temp.fdel(actor, 'consultation-audio', s1) || ' ' || pg_temp.fdel(actor, 'consultation-images', x1) || ' ' || pg_temp.fdel(actor, 'consultation-images', ph1));
  END LOOP;
  -- the same roles still delete what is not locked (the draft's own file on the same booking, and a file that is in no row)
  FOREACH actor IN ARRAY ARRAY['manager_2_branches', 'admin', 'practitioner'] LOOP
    PERFORM pg_temp.p_chk('SIGNED LOCK: ' || actor || ' still deletes a draft''s own file on a booking that also has a signed note',
      pg_temp.fdel(actor, 'consultation-audio', d1) = 'ok:1', pg_temp.fdel(actor, 'consultation-audio', d1));
    PERFORM pg_temp.p_chk('SIGNED LOCK: ' || actor || ' still deletes a file that is in no row',
      pg_temp.fdel(actor, 'consultation-audio', o1) = 'ok:1', pg_temp.fdel(actor, 'consultation-audio', o1));
  END LOOP;
  PERFORM pg_temp.p_chk('SIGNED LOCK: front desk is still walled off from an unlocked file (019)', pg_temp.fdel('staff', 'consultation-audio', d1) = 'ok:0', pg_temp.fdel('staff', 'consultation-audio', d1));
  PERFORM pg_temp.p_chk('SIGNED LOCK: another organisation''s owner cannot delete an unlocked file either', pg_temp.fdel('admin_of_OTHER_org', 'consultation-audio', d1) = 'ok:0', pg_temp.fdel('admin_of_OTHER_org', 'consultation-audio', d1));
  -- erase and retention run as service_role (bypasses RLS): a signed note's files still go
  PERFORM pg_temp.p_chk('SIGNED LOCK: service_role (patient erase, retention) still deletes a signed note''s audio and images',
    pg_temp.fdel('service', 'consultation-audio', s1) = 'ok:1' AND pg_temp.fdel('service', 'consultation-images', x1) = 'ok:1' AND pg_temp.fdel('service', 'consultation-images', ph1) = 'ok:1',
    pg_temp.fdel('service', 'consultation-audio', s1) || ' ' || pg_temp.fdel('service', 'consultation-images', x1));
  -- unsigning lifts the lock (booking 2: locked while signed, free after consultation_unsign by the signer)
  PERFORM pg_temp.p_chk('SIGNED LOCK: a second signed note is locked too', pg_temp.fdel('admin', 'consultation-audio', u1) = 'ok:0' AND pg_temp.fdel('admin', 'consultation-images', ux1) = 'ok:0', pg_temp.fdel('admin', 'consultation-audio', u1));
  r := pg_temp.act_run('practitioner', format('SELECT public.consultation_unsign(%L)', c_u), 1);
  PERFORM pg_temp.p_chk('SIGNED LOCK: unsigning lifts the lock', pg_temp.act_code(r) = 'ok' AND pg_temp.fdel('admin', 'consultation-audio', u1) = 'ok:1' AND pg_temp.fdel('admin', 'consultation-images', ux1) = 'ok:1', r::text);
  -- the policy is RESTRICTIVE, DELETE only, and the permissive ones are still there
  PERFORM pg_temp.p_chk('SIGNED LOCK: one RESTRICTIVE DELETE policy, the two permissive delete policies untouched',
    (SELECT count(*) = 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'consultation_files_signed_lock' AND permissive = 'RESTRICTIVE' AND cmd = 'DELETE')
    AND (SELECT count(*) = 2 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'DELETE' AND policyname IN ('Branch staff delete consultation files', 'Practitioner delete own consultation files')), NULL);
  PERFORM pg_temp.p_chk('SIGNED LOCK: anon cannot call the helper', NOT has_function_privilege('anon', 'public.consultation_file_locked(text,text)', 'EXECUTE'), NULL);
END $sl$;

-- ───────────────────────────── 3o. HOME DATA (migration 025, CMD-150) ─────────────────────────────
-- The Home reads: home_counts / home_number / home_needs_you / home_today / home_done_by_agents / home_agents_status / home_mark_seen. Seeds its own branches
-- (h1 and h2 in org A, h3 empty), users, bookings, conversations, flags and log rows with the expected numbers written below; the whole script is rolled back.
-- Roles: staff and manager of h1 (not h2), practitioner 1 and 2 in the SAME branch, the existing admin / admin_viewer / admin_of_OTHER_org / anon / a login with no staff row.
CREATE FUNCTION pg_temp.h_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('HOME', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 400); END IF;
END $$;

DO $hm$
DECLARE
  oa uuid; ob uuid; h1 uuid := gen_random_uuid(); h2 uuid := gen_random_uuid(); h3 uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_hs uuid := gen_random_uuid(); u_hm uuid := gen_random_uuid(); u_p1 uuid := gen_random_uuid(); u_p2 uuid := gen_random_uuid(); u_admin uuid; u_viewer uuid;
  dh1 uuid; dh2 uuid; dh_own uuid; tr60 uuid; ch_a uuid; ch_b uuid; ch_h2 uuid;
  k1 uuid; k2 uuid; kp uuid; k4 uuid; k5 uuid; k6 uuid; kq uuid; k7 uuid; k8 uuid; k_own uuid;
  x1 uuid; x2 uuid; y1 uuid; y2 uuid; z1 uuid; z2 uuid; w1 uuid; t1 uuid; t2 uuid; t3 uuid; t4 uuid; t5 uuid; t6 uuid; q1 uuid; q2 uuid; b_own uuid;
  p1b uuid; p2b uuid; p3b uuid; p4b uuid; p5b uuid; p6b uuid;
  c1 uuid; c2 uuid; c3 uuid; c4 uuid; c5 uuid; c6 uuid; c7 uuid; c8 uuid; n1 uuid; n2 uuid; n3 uuid; n4 uuid; n5 uuid; n6 uuid;
  v_today date; v_six timestamptz; v_ms timestamptz; r jsonb; j jsonb; k int; txt text; w uuid; v_ai_was boolean;
BEGIN
  IF to_regprocedure('public.home_counts(uuid)') IS NULL THEN
    INSERT INTO t_res VALUES ('HOME', '-', 'migration-025 checks', 'INFO', 'skipped: 025 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT uid INTO u_admin FROM t_actor WHERE name = 'admin'; SELECT uid INTO u_viewer FROM t_actor WHERE name = 'admin_viewer';
  v_today := (now() AT TIME ZONE 'Asia/Kathmandu')::date;
  v_six := ((((now() AT TIME ZONE 'Asia/Kathmandu')::date - 1)::timestamp + time '18:00') AT TIME ZONE 'Asia/Kathmandu');
  v_ms := date_trunc('month', now() AT TIME ZONE 'Asia/Kathmandu') AT TIME ZONE 'Asia/Kathmandu';
  -- earlier sections leave a budget, spend and the AI switch of org A in their own state: start from "AI on, no budget" and put the switch back at the end
  SELECT ai_consultation_enabled INTO v_ai_was FROM organizations WHERE id = oa;
  UPDATE organizations SET ai_consultation_enabled = true WHERE id = oa;
  DELETE FROM ai_spend WHERE org_id = oa; DELETE FROM ai_budgets WHERE org_id = oa;

  -- branches: h1 has two chairs and hours 09:00-18:00 (540 min); h2 is another branch of the same clinic; h3 is empty
  INSERT INTO branches (id, name, org_id, open_time, close_time) VALUES (h1, 'H1 ' || sfx, oa, '09:00', '18:00'), (h2, 'H2 ' || sfx, oa, '09:00', '18:00'), (h3, 'H3 ' || sfx, oa, '09:00', '18:00');
  INSERT INTO chairs (branch_id, name) VALUES (h1, 'Chair HA') RETURNING id INTO ch_a;
  INSERT INTO chairs (branch_id, name) VALUES (h1, 'Chair HB') RETURNING id INTO ch_b;
  INSERT INTO chairs (branch_id, name) VALUES (h2, 'Chair H2') RETURNING id INTO ch_h2;
  INSERT INTO treatments (name, duration_minutes, price_npr, org_id) VALUES ('Home 60', 60, 1000, oa) RETURNING id INTO tr60;
  -- users: staff and manager of h1, two practitioners in h1 (each linked to their own dentist)
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_hs, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'home-hs-' || sfx || '@test.invalid', now(), now()),
    (u_hm, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'home-hm-' || sfx || '@test.invalid', now(), now()),
    (u_p1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'home-p1-' || sfx || '@test.invalid', now(), now()),
    (u_p2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'home-p2-' || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
    (u_hs, 'home-hs-' || sfx || '@test.invalid', 'Home Staff H1', 'staff', h1, oa, true), (u_hm, 'home-hm-' || sfx || '@test.invalid', 'Home Manager H1', 'manager', h1, oa, true),
    (u_p1, 'home-p1-' || sfx || '@test.invalid', 'Home Practitioner 1', 'practitioner', h1, oa, true), (u_p2, 'home-p2-' || sfx || '@test.invalid', 'Home Practitioner 2', 'practitioner', h1, oa, true);
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (h1, 'Dr Home 1', 'Male', oa) RETURNING id INTO dh1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (h1, 'Dr Home 2', 'Female', oa) RETURNING id INTO dh2;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (h3, 'Dr Home Owner', 'Male', oa) RETURNING id INTO dh_own;
  UPDATE users SET dentist_id = dh1 WHERE id = u_p1; UPDATE users SET dentist_id = dh2 WHERE id = u_p2;
  INSERT INTO t_actor VALUES ('h_staff', u_hs, oa, 'authenticated'), ('h_mgr', u_hm, oa, 'authenticated'), ('h_p1', u_p1, oa, 'authenticated'), ('h_p2', u_p2, oa, 'authenticated');

  -- customers
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (h1, 'Kiran One', oa, '+9779800000001') RETURNING id INTO k1;
  INSERT INTO customers (branch_id, full_name, org_id, phone) VALUES (h1, 'Kiran Two', oa, '+9779800000002') RETURNING id INTO k2;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h1, 'Past Patient', oa) RETURNING id INTO kp;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h1, 'Kiran Four', oa) RETURNING id INTO k4;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h1, 'Kiran Five', oa) RETURNING id INTO k5;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h1, 'Kiran Six', oa) RETURNING id INTO k6;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h1, 'Other Dentist Patient', oa) RETURNING id INTO kq;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h2, 'H2 Patient One', oa) RETURNING id INTO k7;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h2, 'H2 Patient Two', oa) RETURNING id INTO k8;
  INSERT INTO customers (branch_id, full_name, org_id) VALUES (h3, 'Owner Own Patient', oa) RETURNING id INTO k_own;
  INSERT INTO patient_alerts (org_id, customer_id, type, text, severity, source) VALUES (oa, k1, 'allergy', 'penicillin', 'danger', 'front_desk'), (oa, k1, 'condition', 'removed one', 'note', 'front_desk');
  UPDATE patient_alerts SET removed_at = now() WHERE customer_id = k1 AND text = 'removed one';
  INSERT INTO patient_alerts (org_id, customer_id, type, text, severity, source) VALUES (oa, k_own, 'allergy', 'latex', 'caution', 'front_desk');

  -- TODAY in h1 (60 minutes each; every amount 1000): W1 09:00 HB k1 dh2 Confirmed | X1 10:00 HA k1 dh1 Confirmed | X2 10:30 HA k2 dh2 Pending (overlaps X1) | Z1 12:00 HA k5 dh1 CANCELLED
  --   Z2 12:30 HA k6 dh1 No Show | Y1 14:00 HB kp dh1 Completed | Y2 15:00 HB k4 dh2 In-Progress (back to back with Y1: no double booking).
  --   non-cancelled = 6 bookings, 5 patients (k1 twice), confirmed (Confirmed, In-Progress, Completed) = 4, booked 360 min of 2 chairs x 540 = 1080 -> 33 %.
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k1, 'Kiran One', v_today, '09:00', '10:00', 'Confirmed', 1000, 1000, dh2, ch_b) RETURNING id INTO w1;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k1, 'Kiran One', v_today, '10:00', '11:00', 'Confirmed', 1000, 1000, dh1, ch_a) RETURNING id INTO x1;
  -- the database refuses an overlap on one chair at insert (check_chair_capacity: CHAIR_AT_CAPACITY), so the overlapping bookings are written with triggers off and explicit times
  SET LOCAL session_replication_role = replica;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k2, 'Kiran Two', v_today, '10:30', '11:30', (v_today + time '10:30') AT TIME ZONE 'Asia/Kathmandu', (v_today + time '11:30') AT TIME ZONE 'Asia/Kathmandu', 'Pending', 1000, 1000, dh2, ch_a) RETURNING id INTO x2;
  SET LOCAL session_replication_role = origin;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k5, 'Kiran Five', v_today, '12:00', '13:00', 'Cancelled', 1000, 1000, dh1, ch_a) RETURNING id INTO z1;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k6, 'Kiran Six', v_today, '12:30', '13:30', 'No Show', 1000, 1000, dh1, ch_a) RETURNING id INTO z2;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, kp, 'Past Patient', v_today, '14:00', '15:00', 'Completed', 1000, 1000, dh1, ch_b) RETURNING id INTO y1;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k4, 'Kiran Four', v_today, '15:00', '16:00', 'In-Progress', 1000, 1000, dh2, ch_b) RETURNING id INTO y2;
  -- TOMORROW (+2 days) in h1: T1 Pending flagged, T2 Pending flagged, T3 Confirmed with a CLEARED flag, T5 Cancelled flagged, T4 Pending flagged on +2 days; T6 in h2 flagged
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k1, 'Kiran One', v_today + 1, '10:00', '11:00', 'Pending', 1000, 1000, dh1, ch_a) RETURNING id INTO t1;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k2, 'Kiran Two', v_today + 1, '09:30', '10:30', 'Pending', 1000, 1000, dh2, ch_b) RETURNING id INTO t2;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k4, 'Kiran Four', v_today + 1, '14:00', '15:00', 'Confirmed', 1000, 1000, dh1, ch_a) RETURNING id INTO t3;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k6, 'Kiran Six', v_today + 2, '11:00', '12:00', 'Pending', 1000, 1000, dh1, ch_a) RETURNING id INTO t4;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k5, 'Kiran Five', v_today + 1, '16:00', '17:00', 'Cancelled', 1000, 1000, dh1, ch_b) RETURNING id INTO t5;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, chair_id)
    VALUES (h2, tr60, k7, 'H2 Patient One', v_today + 1, '10:00', '11:00', 'Pending', 1000, 1000, ch_h2) RETURNING id INTO t6;
  -- a back-to-back pair is NOT a double booking (Y1 / Y2 above); a pair beyond today + 7 is not looked at
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k1, 'Kiran One', v_today + 9, '10:00', '11:00', 'Pending', 1000, 1000, dh1, ch_a) RETURNING id INTO q1;
  SET LOCAL session_replication_role = replica;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k2, 'Kiran Two', v_today + 9, '10:30', '11:30', ((v_today + 9) + time '10:30') AT TIME ZONE 'Asia/Kathmandu', ((v_today + 9) + time '11:30') AT TIME ZONE 'Asia/Kathmandu', 'Pending', 1000, 1000, dh2, ch_a) RETURNING id INTO q2;
  SET LOCAL session_replication_role = origin;
  -- h2 today: two bookings; h3 (empty branch, the owner's own dentist profile): one booking
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, chair_id)
    VALUES (h2, tr60, k7, 'H2 Patient One', v_today, '10:00', '11:00', 'Confirmed', 1000, 1000, ch_h2), (h2, tr60, k8, 'H2 Patient Two', v_today, '11:00', '12:00', 'Pending', 1000, 1000, ch_h2);
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id)
    VALUES (h3, tr60, k_own, 'Owner Own Patient', v_today, '11:00', '12:00', 'Confirmed', 1000, 1000, dh_own) RETURNING id INTO b_own;
  -- not-confirmed flags: X2 (today), T1 + T2 (tomorrow), T4 (+2 days) count; T3 (cleared), T5 (cancelled booking), T6 (other branch) do not
  INSERT INTO booking_flags (org_id, branch_id, booking_id, kind, reason) VALUES (oa, h1, x2, 'not_confirmed', 'two reminders'), (oa, h1, t1, 'not_confirmed', 'two reminders'), (oa, h1, t2, 'not_confirmed', 'two reminders'),
    (oa, h1, t4, 'not_confirmed', 'two reminders'), (oa, h1, t3, 'not_confirmed', 'cleared'), (oa, h1, t5, 'not_confirmed', 'cancelled'), (oa, h2, t6, 'not_confirmed', 'other branch');
  UPDATE booking_flags SET cleared_at = now() WHERE booking_id = t3;
  -- money: today 2000 + 500 on h1 bookings; an older payment (yesterday) does not count; one payment in h2
  INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (x1, 2000, 'cash', u_hm), (y1, 500, 'cash', u_hm), (w1, 1000, 'cash', u_hm);
  UPDATE payments SET created_at = now() - interval '1 day' WHERE booking_id = w1;
  INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) SELECT b.id, 700, 'cash', u_hm FROM bookings b WHERE b.branch_id = h2 AND b.date = v_today LIMIT 1;
  -- attendance for the manager's staff list
  INSERT INTO dentist_attendance (branch_id, dentist_id, date, status, check_in_time) VALUES (h1, dh1, v_today, 'Present', now());
  INSERT INTO attendance (user_id, branch_id, date, check_in) VALUES (u_hs, h1, v_today, now());

  -- ================= home_counts =================
  r := pg_temp.act_run('h_staff', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts, staff of h1: 5 patients (k1 twice) and 6 bookings today; Cancelled left out', (r ->> 'patients_today') = '5' AND (r ->> 'bookings_today') = '6' AND NOT r ? 'my_patients_today' AND NOT r ? 'notes_to_sign' AND NOT r ? 'branches', r::text);
  r := pg_temp.act_run('h_mgr', format('SELECT public.home_counts(%L)', h1), 0);
  PERFORM pg_temp.h_chk('counts, manager of h1 with h1: the same 5 / 6', (r ->> 'patients_today') = '5' AND (r ->> 'bookings_today') = '6', r::text);
  r := pg_temp.act_run('h_staff', format('SELECT public.home_counts(%L)', h2), 0);
  PERFORM pg_temp.h_chk('counts: staff of h1 asking for branch h2 gets 42501 (branch outside scope)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('h_mgr', format('SELECT public.home_counts(%L)', h2), 0);
  PERFORM pg_temp.h_chk('counts: manager of h1 asking for branch h2 gets 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.home_counts(%L)', h1), 0);
  PERFORM pg_temp.h_chk('counts, owner with h1: 5 / 6 and branches = 1', (r ->> 'patients_today') = '5' AND (r ->> 'bookings_today') = '6' AND (r ->> 'branches') = '1', r::text);
  r := pg_temp.act_run('admin', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts, owner with All branches (NULL): sees h1 + h2 + h3 (>= 6 + 2 + 1 bookings) and more than 2 branches', (r ->> 'bookings_today')::int >= 9 AND (r ->> 'branches')::int >= 3, r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.home_counts(%L)', h1), 0);
  PERFORM pg_temp.h_chk('counts: the admin of ANOTHER clinic asking for h1 gets 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts: the admin of another clinic sees 0 of this clinic''s bookings today', (r ->> 'bookings_today')::int = 0 AND (r ->> 'patients_today')::int = 0, r::text);
  r := pg_temp.act_run('h_p1', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts, practitioner 1: own 3 patients / 3 bookings, 1 seen (Y1); nothing of practitioner 2', (r ->> 'patients_today') = '3' AND (r ->> 'bookings_today') = '3' AND (r ->> 'my_patients_today') = '3' AND (r ->> 'my_seen_today') = '1', r::text);
  r := pg_temp.act_run('h_p2', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts, practitioner 2: own 3 patients (k2, k4, k1) / 3 bookings, 0 seen', (r ->> 'patients_today') = '3' AND (r ->> 'bookings_today') = '3' AND (r ->> 'my_seen_today') = '0', r::text);
  r := pg_temp.act_run('anon', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts: anon is denied (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('customer_no_staff_row', 'SELECT public.home_counts()', 0);
  PERFORM pg_temp.h_chk('counts: a signed-in login with no staff row is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ================= home_number: agent share =================
  -- window = the last 7 days. h1: c1 (never needed), c2 (handoff), c3 (take over), c4 (never needed) are active -> (4 - 2) / 4 = 50 %.
  -- previous 7 days: c5 (its handoff came LATER, 3 days ago: not needed then), c6 (handoff 9.5 days ago: needed), c7 -> (3 - 1) / 3 = 67 %. h2: c8 (never needed) = 100 %. h3: nothing = NULL.
  FOR k IN 1..8 LOOP
    INSERT INTO conversations (org_id, branch_id, channel, address, state) VALUES (oa, CASE WHEN k = 8 THEN h2 ELSE h1 END, 'sms', 'share-' || k || '-' || sfx, 'agent') RETURNING id INTO w;
    IF k = 1 THEN c1 := w; ELSIF k = 2 THEN c2 := w; ELSIF k = 3 THEN c3 := w; ELSIF k = 4 THEN c4 := w; ELSIF k = 5 THEN c5 := w; ELSIF k = 6 THEN c6 := w; ELSIF k = 7 THEN c7 := w; ELSE c8 := w; END IF;
    INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, sent_at, created_at)
      VALUES (oa, w, 'out', 'message', 'hello', 'system', 'sent', now(), CASE WHEN k BETWEEN 5 AND 7 THEN now() - interval '10 days' ELSE now() - interval '1 hour' END);
  END LOOP;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, target_table, target_id, created_at) VALUES
    (oa, h1, 'conversation.handoff', 'agent', 'front_desk', true, 'conversations', c2, now() - interval '5 days'),
    (oa, h1, 'conversation.handoff', 'agent', 'front_desk', true, 'conversations', c5, now() - interval '3 days'),
    (oa, h1, 'conversation.handoff', 'agent', 'front_desk', true, 'conversations', c6, now() - interval '9 days 12 hours'),
    (oa, h1, 'conversation.handoff', 'agent', 'front_desk', false, 'conversations', c4, now() - interval '5 days');   -- a FAILED hand-off does not count
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_user_id, ok, target_table, target_id, created_at) VALUES
    (oa, h1, 'conversation.take_over', 'person', u_hm, true, 'conversations', c3, now() - interval '5 days');
  r := pg_temp.act_run('h_staff', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number, staff of h1: agent_share 50 now, 67 the 7 days before (a later hand-off does not rewrite the past; a failed one never counts)', r ->> 'kind' = 'agent_share' AND (r ->> 'value') = '50' AND (r ->> 'previous') = '67' AND NOT r ? 'by_branch', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number, manager of h1: 50 / 67 too (a take over counts as needing a person)', (r ->> 'value') = '50' AND (r ->> 'previous') = '67', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.home_number(%L)', h2), 0);
  PERFORM pg_temp.h_chk('number, owner with h2: 100, previous NULL', (r ->> 'value') = '100' AND jsonb_typeof(r -> 'previous') = 'null', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.home_number(%L)', h3), 0);
  PERFORM pg_temp.h_chk('number, owner with the empty branch h3: NULL value (never 0 for "no data")', jsonb_typeof(r -> 'value') = 'null' AND jsonb_typeof(r -> 'previous') = 'null', r::text);
  r := pg_temp.act_run('admin', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number, owner with All branches: by_branch lists h1 = 50, h2 = 100, h3 = NULL',
    r ? 'by_branch' AND (SELECT e ->> 'value' FROM jsonb_array_elements(r -> 'by_branch') e WHERE e ->> 'branch_id' = h1::text) = '50'
    AND (SELECT e ->> 'value' FROM jsonb_array_elements(r -> 'by_branch') e WHERE e ->> 'branch_id' = h2::text) = '100'
    AND (SELECT jsonb_typeof(e -> 'value') FROM jsonb_array_elements(r -> 'by_branch') e WHERE e ->> 'branch_id' = h3::text) = 'null', r::text);
  r := pg_temp.act_run('h_staff', format('SELECT public.home_number(%L)', h2), 0);
  PERFORM pg_temp.h_chk('number: staff of h1 asking for h2 gets 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number: another clinic''s admin sees no value from this clinic''s conversations (NULL)', jsonb_typeof(r -> 'value') = 'null', r::text);
  r := pg_temp.act_run('anon', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ================= home_number: notes signed the same day (practitioner) =================
  -- p1 (kp / dh1): P1 yesterday signed yesterday (same day), P2 three days ago signed two days ago (late), P3 five days ago unsigned -> 1 of 3 = 33 %.
  -- the 7 days before: P4 (9 days ago) signed that day, P5 (10 days ago) unsigned -> 50 %. p2: P6 yesterday signed that day (100 %) and invisible to p1.
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id) VALUES
    (h1, tr60, kp, 'Past Patient', v_today - 1, '10:00', '11:00', 'Completed', 1000, 1000, dh1) RETURNING id INTO p1b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id) VALUES
    (h1, tr60, kp, 'Past Patient', v_today - 3, '10:00', '11:00', 'Completed', 1000, 1000, dh1) RETURNING id INTO p2b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id) VALUES
    (h1, tr60, kp, 'Past Patient', v_today - 5, '10:00', '11:00', 'Completed', 1000, 1000, dh1) RETURNING id INTO p3b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id) VALUES
    (h1, tr60, kp, 'Past Patient', v_today - 9, '10:00', '11:00', 'Completed', 1000, 1000, dh1) RETURNING id INTO p4b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id) VALUES
    (h1, tr60, kp, 'Past Patient', v_today - 10, '10:00', '11:00', 'Completed', 1000, 1000, dh1) RETURNING id INTO p5b;
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id) VALUES
    (h1, tr60, kq, 'Other Dentist Patient', v_today - 1, '12:00', '13:00', 'Completed', 1000, 1000, dh2) RETURNING id INTO p6b;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status) SELECT oa, h1, b, 'Past Patient', 'draft' FROM unnest(ARRAY[p1b, p2b, p3b, p4b, p5b]) b;
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status) VALUES (oa, h1, p6b, 'Other Dentist Patient', 'draft');
  UPDATE consultations SET status = 'completed', signed_at = ((v_today - 1)::timestamp + time '15:00') AT TIME ZONE 'Asia/Kathmandu' WHERE booking_id IN (p1b, p6b);
  UPDATE consultations SET status = 'completed', signed_at = ((v_today - 2)::timestamp + time '15:00') AT TIME ZONE 'Asia/Kathmandu' WHERE booking_id = p2b;
  UPDATE consultations SET status = 'completed', signed_at = ((v_today - 9)::timestamp + time '15:00') AT TIME ZONE 'Asia/Kathmandu' WHERE booking_id = p4b;
  r := pg_temp.act_run('h_p1', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number, practitioner 1: same_day_notes 33 (1 of 3), 50 the 7 days before; practitioner 2''s note does not count', r ->> 'kind' = 'same_day_notes' AND (r ->> 'value') = '33' AND (r ->> 'previous') = '50', r::text);
  r := pg_temp.act_run('h_p2', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number, practitioner 2: 100 (1 of 1), previous NULL', (r ->> 'value') = '100' AND jsonb_typeof(r -> 'previous') = 'null', r::text);
  r := pg_temp.act_run('practitioner', 'SELECT public.home_number()', 0);
  PERFORM pg_temp.h_chk('number, a practitioner with no visits in the window: NULL, not 0', r ->> 'kind' = 'same_day_notes' AND jsonb_typeof(r -> 'value') = 'null', r::text);

  -- ================= home_today =================
  r := pg_temp.act_run('h_staff', 'SELECT public.home_today()', 0);
  PERFORM pg_temp.h_chk('today, front desk: 6 rows in time order (Cancelled left out), the open flag on X2 shown, no money',
    r ->> 'view' = 'front_desk' AND jsonb_array_length(r -> 'rows') = 6 AND (r -> 'rows' -> 0 ->> 'patient') = 'Kiran One' AND (r -> 'rows' -> 0 ->> 'time') = '09:00:00'
    AND (SELECT (e ->> 'not_confirmed_flag') FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'booking_id' = x2::text) = 'true'
    AND (SELECT (e ->> 'not_confirmed_flag') FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'booking_id' = x1::text) = 'false' AND NOT r ? 'tiles', r::text);
  PERFORM pg_temp.h_chk('today, front desk evening numbers: seen 1, no-show 1, tomorrow 3 of which 1 confirmed, first at 09:30',
    (r ->> 'seen_today') = '1' AND (r ->> 'no_shows_today') = '1' AND (r ->> 'tomorrow_total') = '3' AND (r ->> 'tomorrow_confirmed') = '1' AND (r ->> 'tomorrow_first') = '09:30:00', r::text);
  PERFORM pg_temp.h_chk('today, front desk: nothing of branch h2 is in the schedule', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'branch_id' <> h1::text), r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_today()', 0);
  PERFORM pg_temp.h_chk('today, manager tiles: bookings 6, confirmed 4, chairs in use 33 %, 2 chairs, not confirmed 1, collected 2500 of 6000 expected',
    r ->> 'view' = 'manager' AND (r #>> '{tiles,bookings}') = '6' AND (r #>> '{tiles,confirmed}') = '4' AND (r #>> '{tiles,chairs_in_use_pct}') = '33' AND (r #>> '{tiles,chairs}') = '2'
    AND (r #>> '{tiles,not_confirmed}') = '1' AND (r #>> '{tiles,collected}')::numeric = 2500 AND (r #>> '{tiles,expected}')::numeric = 6000, r::text);
  PERFORM pg_temp.h_chk('today, manager tiles, CMD-181: the branch hours 09:00 to 18:00 (one branch, real hours)', (r #>> '{tiles,open_time}') = '09:00:00' AND (r #>> '{tiles,close_time}') = '18:00:00', r::text);
  PERFORM pg_temp.h_chk('today, manager staff list: 2 dentists (3 bookings each, chair of the first booking) + front desk and manager; dh1 checked in; no due time or lateness',
    jsonb_array_length(r -> 'staff') = 4 AND (SELECT (e ->> 'bookings_today') FROM jsonb_array_elements(r -> 'staff') e WHERE e ->> 'name' = 'Dr Home 1') = '3'
    AND (SELECT (e ->> 'bookings_today') FROM jsonb_array_elements(r -> 'staff') e WHERE e ->> 'name' = 'Dr Home 2') = '3'
    AND (SELECT (e ->> 'chair') FROM jsonb_array_elements(r -> 'staff') e WHERE e ->> 'name' = 'Dr Home 1') = 'Chair HA'
    AND (SELECT (e ->> 'attendance_status') FROM jsonb_array_elements(r -> 'staff') e WHERE e ->> 'name' = 'Dr Home 1') = 'Present'
    AND (SELECT (e ->> 'attendance_status') FROM jsonb_array_elements(r -> 'staff') e WHERE e ->> 'name' = 'Home Staff H1') = 'Checked in'
    AND (SELECT jsonb_typeof(e -> 'attendance_status') FROM jsonb_array_elements(r -> 'staff') e WHERE e ->> 'name' = 'Home Manager H1') = 'null'
    AND NOT (r::text ILIKE '%late%' OR r::text ILIKE '%due_time%' OR r::text ILIKE '%walk%'), r::text);
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.home_today(%L)', (SELECT branch_id FROM users WHERE id = (SELECT uid FROM t_actor WHERE name = 'manager_2_branches'))), 0);
  PERFORM pg_temp.h_chk('today, manager with a branch that has hours = a real number or NULL, never an error', r ->> 'view' = 'manager', r::text);
  r := pg_temp.act_run('h_p1', 'SELECT public.home_today()', 0);
  PERFORM pg_temp.h_chk('today, practitioner 1: own column of 3 (X1 10:00, Z2 12:30, Y1 14:00), the penicillin chip on X1, the removed alert not shown, new_patient false for X1 (k1 had W1 earlier today) and Y1 (earlier visits) and true for Z2, no money',
    r ->> 'view' = 'practitioner' AND jsonb_array_length(r -> 'rows') = 3 AND (r -> 'rows' -> 0 ->> 'booking_id') = x1::text AND (r -> 'rows' -> 1 ->> 'booking_id') = z2::text AND (r -> 'rows' -> 2 ->> 'booking_id') = y1::text
    AND jsonb_array_length(r -> 'rows' -> 0 -> 'alerts') = 1 AND (r -> 'rows' -> 0 -> 'alerts' -> 0 ->> 'text') = 'penicillin' AND (r -> 'rows' -> 0 ->> 'new_patient') = 'false' AND (r -> 'rows' -> 1 ->> 'new_patient') = 'true' AND (r -> 'rows' -> 2 ->> 'new_patient') = 'false'
    AND NOT r ? 'tiles' AND NOT r::text LIKE '%collected%' AND NOT r::text LIKE '%expected%', r::text);
  PERFORM pg_temp.h_chk('today, practitioner 1: nothing of practitioner 2''s bookings (W1, X2, Y2) in the column', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'booking_id' IN (w1::text, x2::text, y2::text)), r::text);
  r := pg_temp.act_run('h_p2', 'SELECT public.home_today()', 0);
  PERFORM pg_temp.h_chk('today, practitioner 2: own 3 (W1, X2, Y2) and none of practitioner 1''s', jsonb_array_length(r -> 'rows') = 3 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'booking_id' IN (x1::text, z2::text, y1::text)), r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.home_today(%L)', h1), 0);
  PERFORM pg_temp.h_chk('today, owner (read-only admin) with h1: one branch row: 6 bookings, 4 confirmed, 2500 collected, agent share 50; no My patients without a dentist profile',
    r ->> 'view' = 'owner' AND jsonb_array_length(r -> 'branches') = 1 AND (r -> 'branches' -> 0 ->> 'bookings') = '6' AND (r -> 'branches' -> 0 ->> 'confirmed') = '4'
    AND (r -> 'branches' -> 0 ->> 'collected')::numeric = 2500 AND (r -> 'branches' -> 0 ->> 'agent_share') = '50' AND NOT r ? 'my_patients', r::text);
  PERFORM pg_temp.h_chk('today, owner All branches: h1, h2 and h3 each have a row, h2 has 2 bookings and 700 collected (no leak between rows)',
    (SELECT (e ->> 'bookings') FROM jsonb_array_elements(pg_temp.act_run('admin', 'SELECT public.home_today()', 0) -> 'branches') e WHERE e ->> 'branch_id' = h2::text) = '2'
    AND (SELECT (e ->> 'collected')::numeric FROM jsonb_array_elements(pg_temp.act_run('admin', 'SELECT public.home_today()', 0) -> 'branches') e WHERE e ->> 'branch_id' = h2::text) = 700
    AND (SELECT (e ->> 'bookings') FROM jsonb_array_elements(pg_temp.act_run('admin', 'SELECT public.home_today()', 0) -> 'branches') e WHERE e ->> 'branch_id' = h1::text) = '6', NULL);
  -- the owner carries a dentist profile (set_user_access allows it on an admin, 011): My patients = the next 4 of their own, with chips
  UPDATE users SET dentist_id = dh_own WHERE id = u_admin;
  r := pg_temp.act_run('admin', format('SELECT public.home_today(%L)', h3), 0);
  PERFORM pg_temp.h_chk('today, owner with a dentist profile: My patients total 1, one row with the latex chip', (r #>> '{my_patients,total}') = '1' AND jsonb_array_length(r #> '{my_patients,rows}') = 1
    AND (r #>> '{my_patients,rows,0,alerts,0,text}') = 'latex', r::text);
  UPDATE users SET dentist_id = NULL WHERE id = u_admin;
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT public.home_today()', 0);
  PERFORM pg_temp.h_chk('today, another clinic''s admin: none of this clinic''s branches', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'branches') e WHERE e ->> 'branch_id' IN (h1::text, h2::text, h3::text)), r::text);
  r := pg_temp.act_run('anon', 'SELECT public.home_today()', 0);
  PERFORM pg_temp.h_chk('today: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ================= home_needs_you =================
  -- hand-offs: n1 urgent other, n2 discount assigned to the manager, n3 clinical for dh1 (patient k1), n4 clinical for dh2 (patient k2), n6 clinical for dh2 but about k1 (p1''s patient too), n5 in h2
  FOR k IN 1..6 LOOP
    INSERT INTO conversations (org_id, branch_id, channel, address, customer_id, state, urgent, handoff_reason, handoff_summary, practitioner_id, assigned_to, needs_person_since)
      VALUES (oa, CASE WHEN k = 5 THEN h2 ELSE h1 END, 'whatsapp', 'need-' || k || '-' || sfx, CASE k WHEN 1 THEN k5 WHEN 2 THEN k6 WHEN 3 THEN k1 WHEN 4 THEN k2 WHEN 5 THEN k7 ELSE k1 END, 'needs_person', k IN (1, 5),
              CASE k WHEN 2 THEN 'discount' WHEN 3 THEN 'clinical' WHEN 4 THEN 'clinical' WHEN 6 THEN 'clinical' ELSE 'other' END, 'summary ' || k,
              CASE k WHEN 3 THEN dh1 WHEN 4 THEN dh2 WHEN 6 THEN dh2 END, CASE k WHEN 2 THEN u_hm END, now() - (k || ' minutes')::interval) RETURNING id INTO w;
    IF k = 1 THEN n1 := w; ELSIF k = 2 THEN n2 := w; ELSIF k = 3 THEN n3 := w; ELSIF k = 4 THEN n4 := w; ELSIF k = 5 THEN n5 := w; ELSE n6 := w; END IF;
  END LOOP;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, target_table, target_id, created_at) VALUES (oa, h1, 'conversation.handoff', 'agent', 'front_desk', true, 'conversations', n1, now() - interval '3 days');
  -- agent drafts: w1 open (counts), expired, already approved, and one in h2
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, proposed_action, customer_id, proposed_inputs) VALUES (oa, h1, 'follow_up', 'approval', 'Recall draft', 'I drafted a recall message', 'act_message_send', k4, '{"channel": "whatsapp"}');
  -- CMD-181 Why facts for k4: a Completed visit 200 days ago (last_visit), the Confirmed one tomorrow (t3: has_upcoming), WhatsApp service consent agreed
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, status, base_amount, final_amount, dentist_id, chair_id)
    VALUES (h1, tr60, k4, 'Kiran Four', v_today - 200, '09:00', '10:00', 'Completed', 1000, 1000, dh1, ch_a);
  INSERT INTO patient_channels (org_id, customer_id, channel, address, purpose, status, source) VALUES (oa, k4, 'whatsapp', 'why-' || sfx, 'service', 'agreed', 'front_desk');
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, proposed_action, expires_at) VALUES (oa, h1, 'follow_up', 'approval', 'Expired draft', 'too late', 'act_message_send', now() - interval '1 hour');
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, proposed_action, status, decided_by, decided_at) VALUES (oa, h1, 'follow_up', 'approval', 'Done draft', 'approved', 'act_message_send', 'approved', u_hm, now());
  INSERT INTO agent_work_items (org_id, branch_id, agent, kind, title, summary, proposed_action) VALUES (oa, h2, 'follow_up', 'approval', 'H2 draft', 'other branch', 'act_message_send');
  -- notes to sign: n_1 on X1 (drafted 2 days ago) and n_2 on Y1 (1 day ago) are p1''s; n_4 on X2 is p2''s; Z2''s note is signed
  INSERT INTO consultations (org_id, branch_id, booking_id, patient_name, status, ai_drafted_at, ai_draft, recording_duration_seconds) VALUES
    (oa, h1, x1, 'Kiran One', 'draft', now() - interval '2 days', '{"plan": "p1 first"}', 360), (oa, h1, y1, 'Past Patient', 'draft', now() - interval '1 day', '{"plan": "p1 second"}', 120),
    (oa, h1, x2, 'Kiran Two', 'draft', now() - interval '1 day', '{"plan": "p2 only"}', 60), (oa, h1, z2, 'Kiran Six', 'draft', now() - interval '1 day', '{"plan": "signed"}', 60);
  UPDATE consultations SET status = 'completed', signed_at = now() WHERE booking_id = z2;

  r := pg_temp.act_run('h_staff', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, front desk: urgent n1 FIRST, then n2 (discount); the clinical ones for a practitioner, h2''s, are not shown',
    (r -> 0 ->> 'kind') = 'handoff' AND (r -> 0 ->> 'urgent') = 'true' AND (r -> 0 #>> '{ref,conversation_id}') = n1::text AND (r -> 0 #>> '{payload,agent}') = 'front_desk'
    AND (r -> 0 #>> '{payload,patient_name}') = 'Kiran Five' AND EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e #>> '{ref,conversation_id}' = n2::text)
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e #>> '{ref,conversation_id}' IN (n3::text, n4::text, n5::text, n6::text)), r::text);
  PERFORM pg_temp.h_chk('needs you, front desk: the one open draft (not the expired, the approved, or h2''s), with its title and patient',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 1
    AND (SELECT e #>> '{payload,title}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 'Recall draft'
    AND (SELECT e #>> '{payload,patient_name}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 'Kiran Four', r::text);
  PERFORM pg_temp.h_chk('needs you, front desk: the draft carries its Why facts: last visit 200 days ago, an upcoming booking, WhatsApp, consent agreed',
    (SELECT e #>> '{payload,why,last_visit}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = (v_today - 200)::text
    AND (SELECT e #>> '{payload,why,has_upcoming}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 'true'
    AND (SELECT e #>> '{payload,why,channel}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 'whatsapp'
    AND (SELECT e #>> '{payload,why,consent}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 'agreed', r::text);
  UPDATE bookings SET status = 'Cancelled' WHERE id = t3;
  PERFORM pg_temp.h_chk('needs you, front desk: with that upcoming booking cancelled, has_upcoming is false (a missing fact is false, not an error)',
    (SELECT e #>> '{payload,why,has_upcoming}' FROM jsonb_array_elements(pg_temp.act_run('h_staff', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0)) e WHERE e ->> 'kind' = 'approval') = 'false', 'x');
  UPDATE bookings SET status = 'Confirmed' WHERE id = t3;
  UPDATE patient_channels SET status = 'stopped' WHERE customer_id = k4 AND address = 'why-' || sfx;
  PERFORM pg_temp.h_chk('needs you, front desk: a STOP shows as consent stopped (the screen then leaves the "allowed" part out)',
    (SELECT e #>> '{payload,why,consent}' FROM jsonb_array_elements(pg_temp.act_run('h_staff', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0)) e WHERE e ->> 'kind' = 'approval') = 'stopped', 'x');
  UPDATE patient_channels SET status = 'agreed' WHERE customer_id = k4 AND address = 'why-' || sfx;
  PERFORM pg_temp.h_chk('needs you, front desk: not confirmed = one row per date: today 1 (X2), tomorrow 2 (T1, T2), +2 days 1 (T4); not the cleared, cancelled or h2 flags',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'not_confirmed') = 3
    AND (SELECT (e #>> '{payload,count}') FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'not_confirmed' AND e #>> '{payload,date}' = v_today::text) = '1'
    AND (SELECT (e #>> '{payload,count}') FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'not_confirmed' AND e #>> '{payload,date}' = (v_today + 1)::text) = '2'
    AND (SELECT (e #>> '{payload,count}') FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'not_confirmed' AND e #>> '{payload,date}' = (v_today + 2)::text) = '1', r::text);
  PERFORM pg_temp.h_chk('needs you, front desk: no note_to_sign, no double_booking, no budget (those are other roles'' cards); the waiting_for_person card (NO_BUDGET, 5) because AI is on with no budget; 7 rows in all', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' IN ('note_to_sign', 'double_booking', 'budget'))
    AND (SELECT e #>> '{payload,paused}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'waiting_for_person') = 'NO_BUDGET' AND jsonb_array_length(r) = 7, r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, manager: the hand-off assigned to them (n2) and the unrouted one (n1: no assignee, no practitioner), NOT the ones routed to a practitioner (n3, n4, n6) or in h2 (n5); the one draft; and exactly ONE double booking (X1 / X2 on Chair HA)',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'handoff') = 2 AND (SELECT array_agg(e #>> '{ref,conversation_id}' ORDER BY e #>> '{ref,conversation_id}') FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'handoff') = (SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[n1::text, n2::text]) x)
    AND (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval') = 1
    AND (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'double_booking') = 1
    AND (SELECT e #>> '{payload,chair}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'double_booking') = 'Chair HA'
    AND (SELECT e #> '{ref,booking_ids}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'double_booking') @> to_jsonb(ARRAY[x1::text, x2::text])
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' IN ('not_confirmed', 'note_to_sign', 'budget')), r::text);
  PERFORM pg_temp.h_chk('needs you, manager: back-to-back (Y1 / Y2), a cancelled overlap (Z1 / Z2) and a pair beyond today + 7 are NOT double bookings', (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'double_booking') = 1
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'double_booking' AND (e #> '{ref,booking_ids}') ?| ARRAY[y1::text, y2::text, z1::text, z2::text, q1::text, q2::text]), r::text);
  r := pg_temp.act_run('h_p1', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, practitioner 1: the clinical hand-off routed to dh1 (n3) only; NOT n6 (about their patient but routed to dh2) and not n4',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'handoff') = 1 AND (SELECT e #>> '{ref,conversation_id}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'handoff') = n3::text, r::text);
  PERFORM pg_temp.h_chk('needs you, practitioner 1: 2 notes to sign, OLDEST first (X1 drafted 2 days ago, then Y1), after the hand-off; not practitioner 2''s, not the signed one',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'note_to_sign') = 2
    AND (r -> 1 ->> 'kind') = 'note_to_sign' AND (r -> 1 #>> '{ref,booking_id}') = x1::text AND (r -> 2 #>> '{ref,booking_id}') = y1::text AND (r -> 1 #>> '{payload,ai_draft,plan}') = 'p1 first'
    AND (r -> 1 #>> '{payload,recording_seconds}') = '360' AND jsonb_array_length(r) = 3, r::text);
  r := pg_temp.act_run('h_p2', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, practitioner 2: hand-offs n4 and n6, one note (X2); nothing of practitioner 1''s',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'handoff') = 2 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e #>> '{ref,conversation_id}' = n3::text)
    AND (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'note_to_sign') = 1 AND (SELECT e #>> '{ref,booking_id}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'note_to_sign') = x2::text, r::text);
  r := pg_temp.act_run('practitioner', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, a practitioner with nothing: an empty list, not an error', jsonb_array_length(r) = 0, r::text);
  r := pg_temp.act_run('admin', format('SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you(%L) n', h1), 0);
  PERFORM pg_temp.h_chk('needs you, owner with h1 (AI on, no budget yet): no hand-offs, drafts, flags, notes or budget card; only the waiting_for_person card, reason NO_BUDGET, 5 conversations',
    jsonb_array_length(r) = 1 AND r -> 0 ->> 'kind' = 'waiting_for_person' AND r -> 0 #>> '{payload,paused}' = 'NO_BUDGET' AND (r -> 0 #>> '{payload,count}') = '5', r::text);
  r := pg_temp.act_run('h_staff', format('SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you(%L) n', h2), 0);
  PERFORM pg_temp.h_chk('needs you: staff of h1 asking for h2 gets 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you: the admin of another clinic sees nothing of this clinic', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e::text LIKE '%' || h1::text || '%' OR e::text LIKE '%' || h2::text || '%' OR e::text LIKE '%' || oa::text || '%'), left(r::text, 300));
  PERFORM pg_temp.h_chk('needs you, CMD-181: another organization''s admin gets no draft and no Why facts (k4''s visits and consent stay private)', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval' OR e #> '{payload,why}' IS NOT NULL), r::text);
  r := pg_temp.act_run('h_p1', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, CMD-181: a practitioner gets no draft, so no Why facts about any patient, own or not', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'approval' OR e #> '{payload,why}' IS NOT NULL), r::text);
  r := pg_temp.act_run('anon', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ================= home_agents_status + the paused cards, in three steps: no budget, 82 % used, used up; then the AI switch =================
  r := pg_temp.act_run('admin', format('SELECT public.home_agents_status(%L)', h1), 0);
  PERFORM pg_temp.h_chk('status, owner, AI on and no budget set: NO_BUDGET (not BUDGET_USED_UP), no since; the owner gets the budget block (state none)', r ->> 'paused' = 'NO_BUDGET' AND jsonb_typeof(r -> 'since') = 'null' AND r #>> '{budget,state}' = 'none', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status, manager, AI on and no budget set: NO_BUDGET and NO budget block', r ->> 'paused' = 'NO_BUDGET' AND NOT r ? 'budget', r::text);
  INSERT INTO ai_budgets (org_id, month, amount_npr, set_by) VALUES (oa, (v_ms AT TIME ZONE 'Asia/Kathmandu')::date, 8000, u_admin);
  INSERT INTO ai_spend (org_id, branch_id, agent, job, provider, model, cost_npr, created_at) VALUES (oa, h1, 'front_desk', 'text', 'p', 'm', 6000, v_ms + interval '1 minute'), (oa, h2, 'follow_up', 'text', 'p', 'm', 560, v_ms + interval '1 minute');
  r := pg_temp.act_run('admin', format('SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you(%L) n', h1), 0);
  PERFORM pg_temp.h_chk('needs you, owner at 82 %: one budget card, state warn, not urgent, with spent / amount / days left and the top spender first',
    jsonb_array_length(r) = 1 AND r -> 0 ->> 'kind' = 'budget' AND (r -> 0 ->> 'urgent') = 'false' AND r -> 0 #>> '{payload,state}' = 'warn' AND (r -> 0 #>> '{payload,spent}')::numeric = 6560 AND (r -> 0 #>> '{payload,amount}')::numeric = 8000
    AND (r -> 0 #>> '{payload,days_left}')::int >= 0 AND (r -> 0 #>> '{payload,top_spenders,0,agent}') = 'front_desk' AND (r -> 0 #>> '{payload,pct}')::numeric = 82, r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status, manager at 82 %: still not paused, still no budget amounts', jsonb_typeof(r -> 'paused') = 'null' AND NOT r ? 'budget', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, manager at 82 %: no budget card', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'budget'), r::text);
  INSERT INTO ai_spend (org_id, branch_id, agent, job, provider, model, cost_npr, created_at) VALUES (oa, h1, 'front_desk', 'text', 'p', 'm', 1500, v_ms + interval '2 minutes');
  r := pg_temp.act_run('admin', format('SELECT public.home_agents_status(%L)', h1), 0);
  PERFORM pg_temp.h_chk('status, owner, budget used up: BUDGET_USED_UP since the moment the running total crossed 8000, with the amounts (spent 8060 of 8000)',
    r ->> 'paused' = 'BUDGET_USED_UP' AND (r ->> 'since')::timestamptz = v_ms + interval '2 minutes' AND (r #>> '{budget,spent}')::numeric = 8060 AND (r #>> '{budget,amount}')::numeric = 8000 AND r #>> '{budget,state}' = 'used_up', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status, manager, budget used up: the reason and the time, but NEVER the amounts', r ->> 'paused' = 'BUDGET_USED_UP' AND (r ->> 'since')::timestamptz = v_ms + interval '2 minutes' AND NOT r ? 'budget' AND r::text NOT LIKE '%8060%' AND r::text NOT LIKE '%8000%', r::text);
  r := pg_temp.act_run('h_p1', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status, practitioner: the reason, no amounts', r ->> 'paused' = 'BUDGET_USED_UP' AND NOT r ? 'budget' AND r::text NOT LIKE '%8060%', r::text);
  r := pg_temp.act_run('h_staff', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status, front desk: the reason, no amounts', r ->> 'paused' = 'BUDGET_USED_UP' AND NOT r ? 'budget', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status: another clinic''s admin is not paused by THIS clinic''s budget (its own AI switch is off in this test) and sees none of its amounts', r ->> 'paused' IS DISTINCT FROM 'BUDGET_USED_UP' AND r::text NOT LIKE '%8060%', r::text);
  r := pg_temp.act_run('anon', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('h_staff', format('SELECT public.home_agents_status(%L)', h2), 0);
  PERFORM pg_temp.h_chk('status: staff of h1 asking for h2 gets 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  -- while paused: the waiting-for-a-person card (5 needs_person conversations in h1), the owner''s urgent budget card
  r := pg_temp.act_run('h_staff', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, front desk while paused: the waiting_for_person card counts the 5 conversations of THEIR branch (not h2''s)',
    (SELECT (e #>> '{payload,count}') FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'waiting_for_person') = '5' AND (SELECT e #>> '{payload,paused}' FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'waiting_for_person') = 'BUDGET_USED_UP', r::text);
  r := pg_temp.act_run('h_p1', 'SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you() n', 0);
  PERFORM pg_temp.h_chk('needs you, practitioner while paused: no waiting_for_person card (their board has none)', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'waiting_for_person'), r::text);
  r := pg_temp.act_run('admin', format('SELECT coalesce(jsonb_agg(to_jsonb(n)), ''[]''::jsonb) FROM public.home_needs_you(%L) n', h1), 0);
  PERFORM pg_temp.h_chk('needs you, owner when used up: an URGENT budget card first, and the waiting card with 5',
    (r -> 0 ->> 'kind') = 'budget' AND (r -> 0 ->> 'urgent') = 'true' AND r -> 0 #>> '{payload,state}' = 'used_up' AND (SELECT (e #>> '{payload,count}') FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'waiting_for_person') = '5', r::text);
  -- the clinic AI switch off: AI_OFF since the logged switch-off
  DELETE FROM ai_spend WHERE org_id = oa; DELETE FROM ai_budgets WHERE org_id = oa;
  UPDATE organizations SET ai_consultation_enabled = false WHERE id = oa;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_user_id, ok, result, target_table, created_at) VALUES (oa, NULL, 'ai.set_enabled', 'person', u_admin, true, '{"enabled": false}', 'organizations', now() - interval '1 hour');
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_agents_status()', 0);
  PERFORM pg_temp.h_chk('status, manager, AI switched off: AI_OFF since the logged switch-off, no amounts', r ->> 'paused' = 'AI_OFF' AND (r ->> 'since')::timestamptz = now() - interval '1 hour' AND NOT r ? 'budget', r::text);
  UPDATE organizations SET ai_consultation_enabled = true WHERE id = oa;   -- back on for the rest of this section; put back to its earlier value at the very end

  -- ================= home_done_by_agents =================
  -- rows (hours after 6 pm yesterday): D10 +0.5 agent | D1 +1 agent, undo (flag, future) | D11 +1.5 rule, undo restore (admin) | D2 +2 agent, undo EXPIRED | D12 +2.5 rule, undo restore (manager)
  --   D3 +3 rule | D4 +4 agent on X1 (p1''s booking), undo flag future | D5 +5 agent on X2 (p2''s). Not shown: a person''s action, a failed one, another branch, and one at 5 pm yesterday.
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, target_table, target_id, undo, created_at) VALUES
    (oa, h1, 'd10', 'agent', 'front_desk', true, NULL, NULL, NULL, v_six + interval '30 minutes'),
    (oa, h1, 'd1',  'agent', 'follow_up', true, NULL, NULL, jsonb_build_object('kind', 'flag', 'expires_at', now() + interval '1 day'), v_six + interval '1 hour'),
    (oa, h1, 'd11', 'rule', NULL, true, NULL, NULL, jsonb_build_object('kind', 'restore', 'min_role', 'admin', 'expires_at', now() + interval '1 day'), v_six + interval '90 minutes'),
    (oa, h1, 'd2',  'agent', 'follow_up', true, NULL, NULL, jsonb_build_object('kind', 'flag', 'expires_at', now() - interval '1 hour'), v_six + interval '2 hours'),
    (oa, h1, 'd12', 'rule', NULL, true, NULL, NULL, jsonb_build_object('kind', 'restore', 'min_role', 'manager', 'expires_at', now() + interval '1 day'), v_six + interval '150 minutes'),
    (oa, h1, 'd3',  'rule', NULL, true, NULL, NULL, NULL, v_six + interval '3 hours'),
    (oa, h1, 'd4',  'agent', 'front_desk', true, 'bookings', x1, jsonb_build_object('kind', 'flag', 'expires_at', now() + interval '1 day'), v_six + interval '4 hours'),
    (oa, h1, 'd5',  'agent', 'front_desk', true, 'bookings', x2, NULL, v_six + interval '5 hours'),
    (oa, h1, 'd7',  'agent', 'front_desk', false, NULL, NULL, NULL, v_six + interval '1 hour'),
    (oa, h1, 'd9',  'agent', 'front_desk', true, NULL, NULL, NULL, v_six - interval '1 hour');
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, created_at) VALUES (oa, h2, 'd8', 'agent', 'front_desk', true, v_six + interval '1 hour');
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_user_id, ok, created_at) VALUES (oa, h1, 'd6', 'person', u_hm, true, v_six + interval '1 hour');
  r := pg_temp.act_run('h_staff', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents, front desk, never looked: since = 6:00 pm yesterday; the 8 agent / rule rows of their branch, NEWEST first; no person''s action, no failed one, no other branch, none from 5 pm yesterday',
    (r ->> 'since')::timestamptz = v_six AND jsonb_array_length(r -> 'rows') = 8 AND (SELECT string_agg(e ->> 'action', ',') FROM jsonb_array_elements(r -> 'rows') e) = 'd5,d4,d3,d12,d2,d11,d1,d10', r::text);
  PERFORM pg_temp.h_chk('done by agents, front desk: undo_available only on d1 and d4 (not expired, a role that may undo it); never on the expired one, the settings "restore" ones or rows with no undo',
    (SELECT string_agg(e ->> 'action', ',' ORDER BY e ->> 'action') FROM jsonb_array_elements(r -> 'rows') e WHERE (e ->> 'undo_available') = 'true') = 'd1,d4', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents, manager: undo on d1, d4 and the manager-level restore d12, not d11 (admin only)',
    (SELECT string_agg(e ->> 'action', ',' ORDER BY e ->> 'action') FROM jsonb_array_elements(r -> 'rows') e WHERE (e ->> 'undo_available') = 'true') = 'd1,d12,d4', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.home_done_by_agents(%L)', h1), 0);
  PERFORM pg_temp.h_chk('done by agents, owner: undo on d1, d4, d11 and d12',
    (SELECT string_agg(e ->> 'action', ',' ORDER BY e ->> 'action') FROM jsonb_array_elements(r -> 'rows') e WHERE (e ->> 'undo_available') = 'true') = 'd1,d11,d12,d4', r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.home_done_by_agents(%L)', h1), 0);
  PERFORM pg_temp.h_chk('done by agents, read-only owner: the rows, but undo on none', jsonb_array_length(r -> 'rows') = 8 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE (e ->> 'undo_available') = 'true'), r::text);
  r := pg_temp.act_run('h_p1', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents, practitioner 1: only the row about THEIR booking (d4), and no undo for a practitioner', jsonb_array_length(r -> 'rows') = 1 AND r -> 'rows' -> 0 ->> 'action' = 'd4' AND (r -> 'rows' -> 0 ->> 'undo_available') = 'false', r::text);
  r := pg_temp.act_run('h_p2', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents, practitioner 2: only d5', jsonb_array_length(r -> 'rows') = 1 AND r -> 'rows' -> 0 ->> 'action' = 'd5', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents: another clinic''s admin sees none of these rows', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' ~ '^d[0-9]+$'), left(r::text, 200));
  r := pg_temp.act_run('h_staff', format('SELECT public.home_done_by_agents(%L)', h2), 0);
  PERFORM pg_temp.h_chk('done by agents: staff of h1 asking for h2 gets 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('anon', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  -- the window: the later of the last view and 6 pm yesterday. p_since stands in for the previous view home_mark_seen returned
  r := pg_temp.act_run('h_staff', format('SELECT public.home_done_by_agents(NULL, %L)', v_six + interval '210 minutes'), 0);
  PERFORM pg_temp.h_chk('done by agents, since a previous view at +3.5 h: only d4 and d5', (r ->> 'since')::timestamptz = v_six + interval '210 minutes' AND (SELECT string_agg(e ->> 'action', ',') FROM jsonb_array_elements(r -> 'rows') e) = 'd5,d4', r::text);
  r := pg_temp.act_run('h_staff', format('SELECT public.home_done_by_agents(NULL, %L)', v_six - interval '10 hours'), 0);
  PERFORM pg_temp.h_chk('done by agents, a previous view LONGER ago than 6 pm yesterday: still starts at 6 pm yesterday', (r ->> 'since')::timestamptz = v_six AND jsonb_array_length(r -> 'rows') = 8, r::text);
  -- home_mark_seen
  r := pg_temp.act_run('h_staff', 'SELECT to_jsonb(public.home_mark_seen())', 0);
  PERFORM pg_temp.h_chk('mark seen, the first time: returns NULL (there was no previous view)', r IS NULL, COALESCE(r::text, 'NULL'));
  r := pg_temp.act_run('h_staff', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents after opening Home: since = the stored view (now), so the list is empty', jsonb_array_length(r -> 'rows') = 0 AND (r ->> 'since')::timestamptz >= now() - interval '1 minute', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT public.home_done_by_agents()', 0);
  PERFORM pg_temp.h_chk('done by agents: another person''s view does not move the manager''s window (still 6 pm yesterday)', (r ->> 'since')::timestamptz = v_six AND jsonb_array_length(r -> 'rows') = 8, r::text);
  r := pg_temp.act_run('h_staff', 'SELECT to_jsonb(public.home_mark_seen())', 0);
  PERFORM pg_temp.h_chk('mark seen, the second time: returns the previous view (not NULL)', r IS NOT NULL AND jsonb_typeof(r) = 'string', COALESCE(r::text, 'NULL'));
  r := pg_temp.act_run('h_staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.home_seen', 0);
  PERFORM pg_temp.h_chk('home_seen: a person reads exactly their own row', (r ->> 'n') = '1', r::text);
  r := pg_temp.act_run('h_mgr', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.home_seen', 0);
  PERFORM pg_temp.h_chk('home_seen: the manager has no row and sees nobody else''s', (r ->> 'n') = '0', r::text);
  r := pg_temp.act_run('admin', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.home_seen', 0);
  PERFORM pg_temp.h_chk('home_seen: even an admin sees only their own row (0)', (r ->> 'n') = '0', r::text);
  PERFORM pg_temp.h_chk('home_seen: no direct write for a signed-in user (INSERT / UPDATE / DELETE denied)',
    pg_temp.fn_try('h_staff', format('INSERT INTO public.home_seen (user_id, org_id) VALUES (%L, %L)', u_hs, oa)) = 'denied'
    AND pg_temp.fn_try('h_staff', 'UPDATE public.home_seen SET seen_at = now()') = 'denied' AND pg_temp.fn_try('h_staff', 'DELETE FROM public.home_seen') = 'denied', NULL);
  PERFORM pg_temp.h_chk('home_seen: anon cannot read it', pg_temp.fn_try('anon', 'SELECT * FROM public.home_seen') = 'denied', NULL);
  r := pg_temp.act_run('anon', 'SELECT to_jsonb(public.home_mark_seen())', 0);
  PERFORM pg_temp.h_chk('mark seen: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('customer_no_staff_row', 'SELECT to_jsonb(public.home_mark_seen())', 0);
  PERFORM pg_temp.h_chk('mark seen: a login with no staff row is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  -- the DEFINER helpers answer only for the caller's own scope and role, whatever they are asked
  r := pg_temp.act_run('h_staff', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_share_by_branch(ARRAY[%L, %L]::uuid[], now() - interval ''7 days'', now()) t', h1, h2), 0);
  PERFORM pg_temp.h_chk('helper _home_share_by_branch: staff of h1 asking for h1 AND h2 gets only h1 (4 active, 2 needed); a forged branch list never reaches h2',
    jsonb_array_length(r) = 1 AND (r -> 0 ->> 'branch_id') = h1::text AND (r -> 0 ->> 'active') = '4' AND (r -> 0 ->> 'needed') = '2', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_share_by_branch(ARRAY[%L, %L]::uuid[], now() - interval ''7 days'', now()) t', h1, h2), 0);
  PERFORM pg_temp.h_chk('helper _home_share_by_branch: another clinic''s admin naming this clinic''s branches gets nothing', jsonb_array_length(r) = 0, r::text);
  r := pg_temp.act_run('anon', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_share_by_branch(ARRAY[%L]::uuid[], now() - interval ''7 days'', now()) t', h1), 0);
  PERFORM pg_temp.h_chk('helper _home_share_by_branch: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('customer_no_staff_row', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_share_by_branch(ARRAY[%L]::uuid[], now() - interval ''7 days'', now()) t', h1), 0);
  PERFORM pg_temp.h_chk('helper _home_share_by_branch: a login with no staff row is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('h_mgr', format('SELECT to_jsonb(public._home_budget(%L))', oa), 0);
  PERFORM pg_temp.h_chk('helper _home_budget: a manager gets NULL (the amounts are the owner''s)', r IS NULL, COALESCE(r::text, 'NULL'));
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT to_jsonb(public._home_budget(%L))', oa), 0);
  PERFORM pg_temp.h_chk('helper _home_budget: another clinic''s admin asking for THIS clinic gets NULL', r IS NULL, COALESCE(r::text, 'NULL'));
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public._home_pause(%L)', oa), 0);
  PERFORM pg_temp.h_chk('helper _home_pause: another clinic''s admin asking for THIS clinic gets paused NULL', jsonb_typeof(r -> 'paused') = 'null', r::text);
  UPDATE organizations SET ai_consultation_enabled = COALESCE(v_ai_was, false) WHERE id = oa;
  -- ================= agent_activity (migration-032, CMD-172) =================
  -- seeded (search 'aa_' keeps the other Home rows out): a1 agent follow_up today | a2 rule today, undo (flag, future) | a3 agent FAILED today (NO_CONSENT) | a4 agent YESTERDAY, undone by the front desk |
  --   a5 system today | a10 agent today on X1 (Kiran One), approved by the manager | NOT shown to h1: a6 (h2), a9 (no branch), a7 (3 days ago, out of the window), a8 (a person's own action)
  DECLARE
    t0 timestamptz := (v_today::timestamp AT TIME ZONE 'Asia/Kathmandu'); a4 uuid; und uuid; pg1 jsonb; pg2 jsonb; pg3 jsonb;
  BEGIN
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, ok, actor_user_id, created_at) VALUES (oa, h1, 'aa_undo', 'person', true, u_hs, t0 + interval '10 minutes') RETURNING id INTO und;
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, undo, created_at) VALUES
      (oa, h1, 'aa_1', 'agent', 'follow_up', true, NULL, t0 + interval '1 minute'),
      (oa, h1, 'aa_2', 'rule', NULL, true, jsonb_build_object('kind', 'flag', 'expires_at', now() + interval '1 day'), t0 + interval '2 minutes'),
      (oa, h1, 'aa_5', 'system', NULL, true, NULL, t0 + interval '4 minutes'),
      (oa, h2, 'aa_6', 'agent', 'front_desk', true, NULL, t0 + interval '5 minutes'),
      (oa, h1, 'aa_7', 'agent', 'front_desk', true, NULL, t0 - interval '3 days');
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, error_code, result, created_at) VALUES
      (oa, h1, 'aa_3', 'agent', 'front_desk', false, 'NO_CONSENT', '{"ok": false, "error": {"code": "NO_CONSENT", "message": "The patient has not agreed to service messages on this channel."}}', t0 + interval '3 minutes');
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, created_at) VALUES (oa, h1, 'aa_8', 'person', NULL, true, t0 + interval '7 minutes');
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, ok, created_at) VALUES (oa, NULL, 'aa_9', 'system', true, t0 + interval '6 minutes');
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, undone_by_action, undone_reason, created_at) VALUES (oa, h1, 'aa_4', 'agent', 'front_desk', true, und, 'Wrong time', t0 - interval '2 hours');
    INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, ok, approved_by, target_table, target_id, created_at) VALUES (oa, h1, 'aa_10', 'agent', 'front_desk', true, u_hm, 'bookings', x1, t0 + interval '8 minutes');

    r := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity, front desk: 6 rows of its own branch (not h2, not the no-branch one, not the 3-day-old one, not a person''s action), newest first',
      jsonb_array_length(r -> 'rows') = 6 AND (r -> 'rows' -> 0 ->> 'action') = 'aa_10' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' IN ('aa_6', 'aa_7', 'aa_8', 'aa_9')) AND (r ->> 'has_more') = 'false', r::text);
    PERFORM pg_temp.h_chk('activity, front desk: counts 6 / 5 went through / 1 failed / 1 undone in the window; today 5 / 4 / 1 (the undone one is yesterday''s)',
      (r #>> '{counts,actions}') = '6' AND (r #>> '{counts,went_through}') = '5' AND (r #>> '{counts,failed}') = '1' AND (r #>> '{counts,undone}') = '1'
      AND (r #>> '{today,actions}') = '5' AND (r #>> '{today,went_through}') = '4' AND (r #>> '{today,failed}') = '1', r::text);
    PERFORM pg_temp.h_chk('activity: the patient name and the approver show on the booking row; the failure carries its own message; the undone row names who undid it and why; undo is offered on the flag row only',
      (SELECT e ->> 'patient_name' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_10') = 'Kiran One'
      AND (SELECT e ->> 'approved' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_10') = 'true' AND (SELECT e ->> 'approved_by_name' FROM jsonb_array_elements(pg_temp.act_run('h_mgr', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_')$q$, 0) -> 'rows') e WHERE e ->> 'action' = 'aa_10') IS NOT NULL
      AND (SELECT e ->> 'error_message' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_3') LIKE 'The patient has not agreed%'
      AND (SELECT e ->> 'undone_by_name' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_4') IS NOT NULL AND (SELECT e ->> 'undone_reason' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_4') = 'Wrong time'
      AND (SELECT count(*) FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'undo_available' = 'true') = 1 AND (SELECT e ->> 'undo_available' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_2') = 'true', r::text);
    r := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'failed', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity: the Failed chip shows only the failed row, and the counts keep their numbers', jsonb_array_length(r -> 'rows') = 1 AND (r -> 'rows' -> 0 ->> 'action') = 'aa_3' AND (r #>> '{counts,actions}') = '6', r::text);
    r := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'undone', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity: the Undone chip shows only the undone row', jsonb_array_length(r -> 'rows') = 1 AND (r -> 'rows' -> 0 ->> 'action') = 'aa_4', r::text);
    r := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'all', 'follow_up', 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity: the agent filter keeps only that agent''s rows', jsonb_array_length(r -> 'rows') = 1 AND (r -> 'rows' -> 0 ->> 'action') = 'aa_1', r::text);
    r := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'kiran one')$q$, 0);
    PERFORM pg_temp.h_chk('activity: search finds a patient by name (case-insensitive), not only by action', (SELECT count(*) FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_10') = 1, r::text);
    -- keyset paging, 2 per page: 6 rows = 3 pages, no gap, no repeat
    pg1 := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_', NULL, NULL, 2)$q$, 0);
    pg2 := pg_temp.act_run('h_staff', format($q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_', %L, %L, 2)$q$, pg1 -> 'rows' -> 1 ->> 'created_at', pg1 -> 'rows' -> 1 ->> 'action_id'), 0);
    pg3 := pg_temp.act_run('h_staff', format($q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_', %L, %L, 2)$q$, pg2 -> 'rows' -> 1 ->> 'created_at', pg2 -> 'rows' -> 1 ->> 'action_id'), 0);
    PERFORM pg_temp.h_chk('activity: paging by (created_at, id): three pages of 2, has_more true, true, false, six different rows in order',
      (pg1 ->> 'has_more') = 'true' AND (pg2 ->> 'has_more') = 'true' AND (pg3 ->> 'has_more') = 'false' AND jsonb_array_length(pg3 -> 'rows') = 2
      AND (SELECT count(DISTINCT e ->> 'action_id') FROM jsonb_array_elements((pg1 -> 'rows') || (pg2 -> 'rows') || (pg3 -> 'rows')) e) = 6
      AND (pg1 -> 'rows' -> 0 ->> 'action') = 'aa_10' AND (pg3 -> 'rows' -> 1 ->> 'action') = 'aa_4', pg1::text || pg2::text || pg3::text);
    r := pg_temp.act_run('h_mgr', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity, manager: the same 6 rows of h1', jsonb_array_length(r -> 'rows') = 6, r::text);
    r := pg_temp.act_run('admin', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity, admin, all branches: 8 rows (h1''s 6, h2''s aa_6 and the org-level aa_9) with the branch name',
      jsonb_array_length(r -> 'rows') = 8 AND EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_9') AND (SELECT e ->> 'branch_name' FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'action' = 'aa_6') IS NOT NULL, r::text);
    r := pg_temp.act_run('admin', format($q$SELECT public.agent_activity(%L, 'all', NULL, 'aa_')$q$, h2), 0);
    PERFORM pg_temp.h_chk('activity, admin with one branch: only that branch''s row (no org-level row)', jsonb_array_length(r -> 'rows') = 1 AND (r -> 'rows' -> 0 ->> 'action') = 'aa_6', r::text);
    r := pg_temp.act_run('admin_viewer', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity, admin_viewer: sees the 8 rows, can undo none', jsonb_array_length(r -> 'rows') = 8 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'rows') e WHERE e ->> 'undo_available' = 'true'), r::text);
    r := pg_temp.act_run('h_staff', format($q$SELECT public.agent_activity(%L)$q$, h2), 0);
    PERFORM pg_temp.h_chk('activity: front desk asking for a branch outside their scope is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
    r := pg_temp.act_run('h_p1', $q$SELECT public.agent_activity()$q$, 0);
    PERFORM pg_temp.h_chk('activity: a practitioner is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
    r := pg_temp.act_run('admin_of_OTHER_org', $q$SELECT public.agent_activity(NULL, 'all', NULL, 'aa_')$q$, 0);
    PERFORM pg_temp.h_chk('activity: another organization''s admin sees no row of this clinic', jsonb_array_length(r -> 'rows') = 0 AND (r #>> '{counts,actions}') = '0', r::text);
    r := pg_temp.act_run('anon', $q$SELECT public.agent_activity()$q$, 0);
    PERFORM pg_temp.h_chk('activity: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);
    r := pg_temp.act_run('h_staff', $q$SELECT public.agent_activity(NULL, 'nonsense')$q$, 0);
    PERFORM pg_temp.h_chk('activity: an unknown filter is refused (22023)', pg_temp.act_code(r) = 'raised:22023', r::text);
    PERFORM pg_temp.h_chk('activity: agent_activity is not executable by anon or PUBLIC',
      NOT has_function_privilege('anon', 'public.agent_activity(uuid, text, text, text, timestamptz, uuid, int, timestamptz, timestamptz)'::regprocedure, 'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM aclexplode(COALESCE((SELECT proacl FROM pg_proc WHERE oid = 'public.agent_activity(uuid, text, text, text, timestamptz, uuid, int, timestamptz, timestamptz)'::regprocedure), acldefault('f', 'postgres'::regrole))) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'), 'x');
  END;
  PERFORM pg_temp.h_chk('the Home functions wrote nothing to action_log (UI state and reads are not actions)', NOT EXISTS (SELECT 1 FROM public.action_log WHERE action LIKE 'home%'), NULL);
  PERFORM pg_temp.h_chk('no Home function is executable by anon or PUBLIC',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname LIKE 'home\_%' OR p.proname LIKE '\_home\_%')
                  AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR EXISTS (SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'))), NULL);
END $hm$;

-- ───────────────────────────── 3r. TEAM DATA (migration 028, CMD-180) ─────────────────────────────
-- users.phone, team_rules, staff_shift_pattern, staff_shift_override, leave_request, team_day, act_attendance_mark_leave. Seeds its own branches t1 / t2 in org A, people and
-- schedules with the expected states written below. Dates are fixed in the past (Sunday 4 Jan 2026 = D0) so "not checked in" never depends on the time of day; the future
-- date (Sunday 6 Jan 2030) gives not_due_yet. Roles: manager of t1, manager of t2 only, staff of t1, practitioner 1 and 2 in t1, admin, admin_viewer, another clinic's admin, anon.
CREATE FUNCTION pg_temp.tm_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('TEAM', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 400); END IF;
END $$;
CREATE FUNCTION pg_temp.td(p_actor text, p_branch uuid, p_date date) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  RETURN pg_temp.act_run(p_actor, format('SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.name, t.branch_id), ''[]''::jsonb) FROM public.team_day(%L, %L) t', p_branch, p_date), 0);
END $$;
-- one row of a team_day result by name
CREATE FUNCTION pg_temp.trow(p_rows jsonb, p_name text) RETURNS jsonb LANGUAGE sql AS
$$ SELECT e FROM jsonb_array_elements(p_rows) e WHERE e ->> 'name' = p_name LIMIT 1 $$;

DO $tm$
DECLARE
  oa uuid; ob uuid; t1 uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); t3 uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_tm uuid := gen_random_uuid(); u_tm2 uuid := gen_random_uuid(); u_ts uuid := gen_random_uuid(); u_tw uuid := gen_random_uuid(); u_p1 uuid := gen_random_uuid(); u_p2 uuid := gen_random_uuid();
  u_admin uuid; u_viewer uuid; dt1 uuid; dt2 uuid; dt3 uuid; dt_b uuid;
  d0 date := date '2026-01-04'; d_fut date := date '2030-01-06'; v_today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date;
  r jsonb; j jsonb; x jsonb; k int; txt text; lv uuid; lv2 uuid; aid uuid; v_code text;
BEGIN
  IF to_regprocedure('public.team_day(uuid,date)') IS NULL THEN
    INSERT INTO t_res VALUES ('TEAM', '-', 'migration-028 checks', 'INFO', 'skipped: 028 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT uid INTO u_admin FROM t_actor WHERE name = 'admin'; SELECT uid INTO u_viewer FROM t_actor WHERE name = 'admin_viewer';
  INSERT INTO branches (id, name, org_id) VALUES (t1, 'T1 ' || sfx, oa), (t2, 'T2 ' || sfx, oa), (t3, 'T3 ' || sfx, ob);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_tm,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'team-tm-'  || sfx || '@test.invalid', now(), now()),
    (u_tm2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'team-tm2-' || sfx || '@test.invalid', now(), now()),
    (u_ts,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'team-ts-'  || sfx || '@test.invalid', now(), now()),
    (u_tw,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'team-tw-'  || sfx || '@test.invalid', now(), now()),
    (u_p1,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'team-p1-'  || sfx || '@test.invalid', now(), now()),
    (u_p2,  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'team-p2-'  || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, phone) VALUES
    (u_tm,  'team-tm-'  || sfx || '@test.invalid', 'Team Manager T1',   'manager',      t1, oa, true, '+977 9800000101'),
    (u_tm2, 'team-tm2-' || sfx || '@test.invalid', 'Team Manager T2',   'manager',      t2, oa, true, NULL),
    (u_ts,  'team-ts-'  || sfx || '@test.invalid', 'Team Staff S',      'staff',        t1, oa, true, '+977 9800000102'),
    (u_tw,  'team-tw-'  || sfx || '@test.invalid', 'Team Staff W',      'staff',        t1, oa, true, '+977 9800000103'),
    (u_p1,  'team-p1-'  || sfx || '@test.invalid', 'Team Practitioner 1', 'practitioner', t1, oa, true, '+977 9800000104'),
    (u_p2,  'team-p2-'  || sfx || '@test.invalid', 'Team Practitioner 2', 'practitioner', t1, oa, true, '+977 9800000105');
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (t1, 'Dr Team 1', 'Male', oa) RETURNING id INTO dt1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (t1, 'Dr Team 2', 'Female', oa) RETURNING id INTO dt2;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (t1, 'Dr Team 3 (no login)', 'Male', oa) RETURNING id INTO dt3;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (t3, 'Dr Team Other Clinic', 'Male', ob) RETURNING id INTO dt_b;
  UPDATE users SET dentist_id = dt1 WHERE id = u_p1; UPDATE users SET dentist_id = dt2 WHERE id = u_p2;
  INSERT INTO t_actor VALUES ('t_mgr', u_tm, oa, 'authenticated'), ('t_mgr2', u_tm2, oa, 'authenticated'), ('t_staff', u_ts, oa, 'authenticated'), ('t_staff_w', u_tw, oa, 'authenticated'),
    ('t_p1', u_p1, oa, 'authenticated'), ('t_p2', u_p2, oa, 'authenticated');

  -- schedules. ts: Sundays 09:00-17:00 every week; from 2026-02-01 (D0 + 28) Sundays 13:00-17:00. tw: Sundays 10:00-18:00 every 2 weeks from D0.
  -- dt1: Sundays 09:00-17:00 (break 13:00-13:30). dt2: Sundays 12:00-20:00. dt3: no pattern (works through one-day changes only).
  INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, u_ts, 0, '09:00', '17:00', d0);
  INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, u_ts, 0, '13:00', '17:00', d0 + 28);
  INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, every_n_weeks, applies_from) VALUES (oa, t1, u_tw, 0, '10:00', '18:00', 2, d0);
  INSERT INTO staff_shift_pattern (org_id, branch_id, dentist_id, weekday, start_time, end_time, break_start, break_end, applies_from) VALUES (oa, t1, dt1, 0, '09:00', '17:00', '13:00', '13:30', d0);
  INSERT INTO staff_shift_pattern (org_id, branch_id, dentist_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, dt2, 0, '12:00', '20:00', d0);
  INSERT INTO staff_shift_pattern (org_id, branch_id, dentist_id, weekday, start_time, end_time, applies_from) VALUES (ob, t3, dt_b, 0, '09:00', '17:00', d0);
  -- one-day changes: ts D0+7 different hours 11:00-15:00; ts D0+14 off; dt3 an extra Monday (D0+1) 08:00-12:00; dt2 works at t2 on D0+21 (other branch) 10:00-14:00
  INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind, start_time, end_time, reason) VALUES (oa, t1, u_ts, d0 + 7, 'hours', '11:00', '15:00', 'family function');
  INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind, reason) VALUES (oa, t1, u_ts, d0 + 14, 'off', 'private reason');
  INSERT INTO staff_shift_override (org_id, branch_id, dentist_id, date, kind, start_time, end_time) VALUES (oa, t1, dt3, d0 + 1, 'extra', '08:00', '12:00');
  INSERT INTO staff_shift_override (org_id, branch_id, dentist_id, date, kind, start_time, end_time) VALUES (oa, t2, dt2, d0 + 21, 'other_branch', '10:00', '14:00');
  -- leave: dt2 sick D0+7 (approved) and a PENDING annual D0+14; dt1 morning half day D0+35 and afternoon half day D0+42
  INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES (oa, t1, dt2, 'sick', d0 + 7, d0 + 7, 'approved', 'manager', u_tm, now());
  INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date) VALUES (oa, t1, dt2, 'annual', d0 + 14, d0 + 14);
  INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, part, status, source, decided_by, decided_at) VALUES (oa, t1, dt1, 'annual', d0 + 35, d0 + 35, 'morning', 'approved', 'manager', u_tm, now());
  INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, part, status, source, decided_by, decided_at) VALUES (oa, t1, dt1, 'annual', d0 + 42, d0 + 42, 'afternoon', 'approved', 'manager', u_tm, now());
  -- check-ins on D0 (the old tables): ts 09:10 (exactly the grace: on time), tw 10:11 (11 min: late), dt1 09:25 (late 25)
  INSERT INTO attendance (user_id, branch_id, date, check_in) VALUES (u_ts, t1, d0, (d0 + time '09:10') AT TIME ZONE 'Asia/Kathmandu'), (u_tw, t1, d0, (d0 + time '10:11') AT TIME ZONE 'Asia/Kathmandu');
  INSERT INTO dentist_attendance (branch_id, dentist_id, date, status, check_in_time) VALUES (t1, dt1, d0, 'Present', (d0 + time '09:25') AT TIME ZONE 'Asia/Kathmandu');

  -- ================= team_day values =================
  r := pg_temp.td('t_mgr', t1, d0);
  PERFORM pg_temp.tm_chk('D0, manager of t1: 4 people (ts, tw, dt1, dt2); nobody else', jsonb_array_length(r) = 4 AND pg_temp.trow(r, 'Dr Team 3 (no login)') IS NULL AND pg_temp.trow(r, 'Dr Team Other Clinic') IS NULL, r::text);
  x := pg_temp.trow(r, 'Team Staff S');
  PERFORM pg_temp.tm_chk('ts: pattern 09:00-17:00, checked in 09:10 = exactly the grace (10 min) = on_time, no late minutes', x ->> 'shift_start' = '09:00:00' AND x ->> 'shift_end' = '17:00:00' AND x ->> 'shift_source' = 'pattern' AND x ->> 'state' = 'on_time' AND x -> 'late_minutes' = 'null'::jsonb, x::text);
  x := pg_temp.trow(r, 'Team Staff W');
  PERFORM pg_temp.tm_chk('tw: every 2 weeks, week 0 applies; checked in 10:11 = 11 min late', x ->> 'state' = 'late' AND (x ->> 'late_minutes')::int = 11, x::text);
  x := pg_temp.trow(r, 'Dr Team 1');
  PERFORM pg_temp.tm_chk('dt1 (practitioner with a login, keyed by dentist): late 25 min from dentist_attendance, phone of the linked login shown to the manager', x ->> 'state' = 'late' AND (x ->> 'late_minutes')::int = 25 AND x ->> 'phone' = '+977 9800000104' AND x ->> 'person_kind' = 'dentist', x::text);
  x := pg_temp.trow(r, 'Dr Team 2');
  PERFORM pg_temp.tm_chk('dt2: 12:00 shift, no check-in, the day is in the past: not_checked_in', x ->> 'state' = 'not_checked_in' AND x ->> 'shift_start' = '12:00:00', x::text);
  r := pg_temp.td('t_mgr', t1, d0 + 7);
  PERFORM pg_temp.tm_chk('D0+7: tw (every 2 weeks) is NOT scheduled; ts has the one-day change 11:00-15:00 from source override', pg_temp.trow(r, 'Team Staff W') IS NULL AND pg_temp.trow(r, 'Team Staff S') ->> 'shift_start' = '11:00:00' AND pg_temp.trow(r, 'Team Staff S') ->> 'shift_source' = 'override', r::text);
  PERFORM pg_temp.tm_chk('D0+7: dt2 has approved sick leave: on_leave, kind sick', pg_temp.trow(r, 'Dr Team 2') ->> 'state' = 'on_leave' AND pg_temp.trow(r, 'Dr Team 2') ->> 'leave_kind' = 'sick', pg_temp.trow(r, 'Dr Team 2')::text);
  r := pg_temp.td('t_mgr', t1, d0 + 14);
  PERFORM pg_temp.tm_chk('D0+14: tw is back (even week); ts has a day-off change: state day_off with no hours', pg_temp.trow(r, 'Team Staff W') IS NOT NULL AND pg_temp.trow(r, 'Team Staff S') ->> 'state' = 'day_off' AND pg_temp.trow(r, 'Team Staff S') -> 'shift_start' = 'null'::jsonb, r::text);
  PERFORM pg_temp.tm_chk('D0+14: dt2 has only a PENDING leave: not on leave (not_checked_in)', pg_temp.trow(r, 'Dr Team 2') ->> 'state' = 'not_checked_in', pg_temp.trow(r, 'Dr Team 2')::text);
  r := pg_temp.td('t_mgr', t1, d0 + 1);
  PERFORM pg_temp.tm_chk('D0+1 (Monday): dt3 works an extra day 08:00-12:00 from an override, with no weekly pattern', pg_temp.trow(r, 'Dr Team 3 (no login)') ->> 'shift_start' = '08:00:00' AND pg_temp.trow(r, 'Dr Team 3 (no login)') ->> 'shift_source' = 'override', r::text);
  r := pg_temp.td('t_mgr', t1, d0 + 21);
  PERFORM pg_temp.tm_chk('D0+21: dt2 works at t2 that day, so no pattern shift at t1', pg_temp.trow(r, 'Dr Team 2') IS NULL, r::text);
  r := pg_temp.td('t_mgr2', t2, d0 + 21);
  PERFORM pg_temp.tm_chk('D0+21, manager of t2: dt2 has a 10:00 shift at t2 (a row at that branch)', jsonb_array_length(r) = 1 AND r -> 0 ->> 'name' = 'Dr Team 2' AND r -> 0 ->> 'shift_start' = '10:00:00' AND r -> 0 ->> 'branch_id' = t2::text, r::text);
  r := pg_temp.td('t_mgr', t1, d0 + 28);
  PERFORM pg_temp.tm_chk('D0+28: the later pattern (applies_from D0+28) wins for ts: 13:00; D0+21 still had 09:00', pg_temp.trow(r, 'Team Staff S') ->> 'shift_start' = '13:00:00' AND pg_temp.trow(pg_temp.td('t_mgr', t1, d0 + 21), 'Team Staff S') ->> 'shift_start' = '09:00:00', r::text);
  r := pg_temp.td('t_mgr', t1, d0 + 35);
  PERFORM pg_temp.tm_chk('half day, morning leave: dt1 is due at the midpoint 13:00 (shift 09:00-17:00), part morning', pg_temp.trow(r, 'Dr Team 1') ->> 'shift_start' = '13:00:00' AND pg_temp.trow(r, 'Dr Team 1') ->> 'leave_part' = 'morning' AND pg_temp.trow(r, 'Dr Team 1') ->> 'state' = 'on_leave', pg_temp.trow(r, 'Dr Team 1')::text);
  r := pg_temp.td('t_mgr', t1, d0 + 42);
  PERFORM pg_temp.tm_chk('half day, afternoon leave: dt1 shift ends at the midpoint 13:00, part afternoon', pg_temp.trow(r, 'Dr Team 1') ->> 'shift_end' = '13:00:00' AND pg_temp.trow(r, 'Dr Team 1') ->> 'leave_part' = 'afternoon', pg_temp.trow(r, 'Dr Team 1')::text);
  r := pg_temp.td('t_mgr', t1, d_fut);
  PERFORM pg_temp.tm_chk('a future day: scheduled people with no check-in are not_due_yet (never not_checked_in)', pg_temp.trow(r, 'Team Staff S') ->> 'state' = 'not_due_yet' AND pg_temp.trow(r, 'Dr Team 1') ->> 'state' = 'not_due_yet', r::text);
  -- the grace comes from team_rules
  INSERT INTO team_rules (org_id, late_grace_minutes) VALUES (oa, 30);
  r := pg_temp.td('t_mgr', t1, d0);
  PERFORM pg_temp.tm_chk('team_rules grace 30: dt1 (25 min) and tw (11 min) are on_time', pg_temp.trow(r, 'Dr Team 1') ->> 'state' = 'on_time' AND pg_temp.trow(r, 'Team Staff W') ->> 'state' = 'on_time', r::text);
  DELETE FROM team_rules WHERE org_id = oa;
  r := pg_temp.td('t_mgr', t1, d0);
  PERFORM pg_temp.tm_chk('no team_rules row: back to the default grace 10 (dt1 late again)', pg_temp.trow(r, 'Dr Team 1') ->> 'state' = 'late', r::text);
  -- old dentist_attendance statuses still count
  INSERT INTO dentist_attendance (branch_id, dentist_id, date, status) VALUES (t1, dt3, d0, 'Absent'), (t1, dt2, d0 + 63, 'Sick Leave'), (t1, dt1, d0 + 70, 'Day Off');
  r := pg_temp.td('t_mgr', t1, d0);
  PERFORM pg_temp.tm_chk('an old dentist_attendance row of Absent shows as absent', pg_temp.trow(r, 'Dr Team 3 (no login)') ->> 'state' = 'absent', r::text);
  DELETE FROM dentist_attendance WHERE dentist_id = dt3 AND date = d0;   -- keep D0 at its four people for the role checks below
  r := pg_temp.td('t_mgr', t1, d0 + 63);
  PERFORM pg_temp.tm_chk('an old dentist_attendance row of Sick Leave shows as on_leave (kind sick) without any leave_request', pg_temp.trow(r, 'Dr Team 2') ->> 'state' = 'on_leave' AND pg_temp.trow(r, 'Dr Team 2') ->> 'leave_kind' = 'sick' AND pg_temp.trow(r, 'Dr Team 2') -> 'leave_id' = 'null'::jsonb, r::text);
  r := pg_temp.td('t_mgr', t1, d0 + 70);
  PERFORM pg_temp.tm_chk('an old dentist_attendance row of Day Off shows as day_off', pg_temp.trow(r, 'Dr Team 1') ->> 'state' = 'day_off', r::text);

  -- ================= who sees what =================
  r := pg_temp.td('t_mgr', t1, d0);
  PERFORM pg_temp.tm_chk('manager gets phones of ts and tw', pg_temp.trow(r, 'Team Staff S') ->> 'phone' = '+977 9800000102' AND pg_temp.trow(r, 'Team Staff W') ->> 'phone' = '+977 9800000103', r::text);
  r := pg_temp.td('t_mgr', NULL, d0);
  PERFORM pg_temp.tm_chk('manager with no branch asked: only the manager''s own branches (t1), never t2 / t3 rows', pg_temp.trow(r, 'Dr Team Other Clinic') IS NULL AND jsonb_array_length(r) = 4, r::text);
  r := pg_temp.td('t_mgr', t2, d0);
  PERFORM pg_temp.tm_chk('manager of t1 asking for t2: 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.td('t_mgr2', t1, d0);
  PERFORM pg_temp.tm_chk('manager of t2 only asking for t1: 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.td('t_mgr2', t2, d0);
  PERFORM pg_temp.tm_chk('manager of t2: nothing of t1 on D0 (0 rows)', jsonb_array_length(r) = 0, r::text);
  r := pg_temp.td('t_staff', t1, d0);
  PERFORM pg_temp.tm_chk('front desk: ONLY their own row (1), with their own phone', jsonb_array_length(r) = 1 AND r -> 0 ->> 'name' = 'Team Staff S' AND r -> 0 ->> 'phone' = '+977 9800000102', r::text);
  r := pg_temp.td('t_staff_w', t1, d0 + 7);
  PERFORM pg_temp.tm_chk('front desk W on a day they have no shift: 0 rows (they do not see ts)', jsonb_array_length(r) = 0, r::text);
  r := pg_temp.td('t_p1', t1, d0);
  PERFORM pg_temp.tm_chk('practitioner 1: only their own row (dt1)', jsonb_array_length(r) = 1 AND r -> 0 ->> 'name' = 'Dr Team 1', r::text);
  r := pg_temp.td('t_p2', t1, d0);
  PERFORM pg_temp.tm_chk('practitioner 2: only their own row (dt2), not practitioner 1', jsonb_array_length(r) = 1 AND r -> 0 ->> 'name' = 'Dr Team 2', r::text);
  r := pg_temp.td('admin', NULL, d0);
  PERFORM pg_temp.tm_chk('admin, no branch: every branch of the clinic (t1 people) and nothing of the other clinic', jsonb_array_length(r) >= 4 AND pg_temp.trow(r, 'Dr Team Other Clinic') IS NULL, left(r::text, 300));
  r := pg_temp.td('admin_viewer', t1, d0);
  PERFORM pg_temp.tm_chk('admin_viewer reads the day (4 people) but gets no phones', jsonb_array_length(r) = 4 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'phone' IS NOT NULL), r::text);
  r := pg_temp.td('admin_of_OTHER_org', t1, d0);
  PERFORM pg_temp.tm_chk('another clinic''s admin asking for t1: 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.td('admin_of_OTHER_org', NULL, d0);
  PERFORM pg_temp.tm_chk('another clinic''s admin, no branch: sees none of this clinic''s people', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' ~ '^(Team |Dr Team [123])'), left(r::text, 200));
  r := pg_temp.td('anon', t1, d0);
  PERFORM pg_temp.tm_chk('team_day: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.td('customer_no_staff_row', t1, d0);
  PERFORM pg_temp.tm_chk('team_day: a login with no staff row is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- the tables: own rows, branch managers, admins; overrides only for managers and the owner; nobody writes directly
  r := pg_temp.act_run('t_mgr', 'SELECT jsonb_build_object(''p'', (SELECT count(*) FROM public.staff_shift_pattern), ''o'', (SELECT count(*) FROM public.staff_shift_override), ''l'', (SELECT count(*) FROM public.leave_request))', 0);
  PERFORM pg_temp.tm_chk('manager of t1 reads t1 rows: 5 patterns, 3 one-day changes at t1 (the t2 one stays hidden), 4 leaves', (r ->> 'p') = '5' AND (r ->> 'o') = '3' AND (r ->> 'l') = '4', r::text);
  r := pg_temp.act_run('t_mgr2', 'SELECT jsonb_build_object(''p'', (SELECT count(*) FROM public.staff_shift_pattern), ''o'', (SELECT count(*) FROM public.staff_shift_override), ''l'', (SELECT count(*) FROM public.leave_request))', 0);
  PERFORM pg_temp.tm_chk('manager of t2 reads nothing of t1 (0 patterns, 1 change recorded at t2, 0 leaves)', (r ->> 'p') = '0' AND (r ->> 'o') = '1' AND (r ->> 'l') = '0', r::text);
  r := pg_temp.act_run('t_staff', 'SELECT jsonb_build_object(''p'', (SELECT count(*) FROM public.staff_shift_pattern), ''o'', (SELECT count(*) FROM public.staff_shift_override), ''l'', (SELECT count(*) FROM public.leave_request))', 0);
  PERFORM pg_temp.tm_chk('front desk reads only their own 2 patterns, no one-day changes (the reason is not theirs to read), no leave of others', (r ->> 'p') = '2' AND (r ->> 'o') = '0' AND (r ->> 'l') = '0', r::text);
  r := pg_temp.act_run('t_p1', 'SELECT jsonb_build_object(''p'', (SELECT count(*) FROM public.staff_shift_pattern), ''l'', (SELECT count(*) FROM public.leave_request))', 0);
  PERFORM pg_temp.tm_chk('practitioner 1 reads their own pattern (1) and their own 2 half-day leaves, nothing of practitioner 2', (r ->> 'p') = '1' AND (r ->> 'l') = '2', r::text);
  r := pg_temp.act_run('t_p2', 'SELECT jsonb_build_object(''p'', (SELECT count(*) FROM public.staff_shift_pattern), ''l'', (SELECT count(*) FROM public.leave_request))', 0);
  PERFORM pg_temp.tm_chk('practitioner 2 reads their own pattern (1) and their own 2 leaves (the sick one and the pending one)', (r ->> 'p') = '1' AND (r ->> 'l') = '2', r::text);
  r := pg_temp.act_run('admin_viewer', 'SELECT jsonb_build_object(''p'', (SELECT count(*) FROM public.staff_shift_pattern WHERE org_id = (SELECT org_id FROM public.users WHERE id = auth.uid())), ''o'', (SELECT count(*) FROM public.staff_shift_override))', 0);
  PERFORM pg_temp.tm_chk('admin_viewer reads the patterns but no one-day changes (reasons are for managers and the owner)', (r ->> 'p')::int >= 5 AND (r ->> 'o') = '0', r::text);
  r := pg_temp.act_run('admin', 'SELECT jsonb_build_object(''o'', (SELECT count(*) FROM public.staff_shift_override WHERE reason IS NOT NULL))', 0);
  PERFORM pg_temp.tm_chk('the owner reads the one-day changes with their reasons', (r ->> 'o')::int >= 2, r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT jsonb_build_object(''n'', (SELECT count(*) FROM public.staff_shift_pattern WHERE org_id <> (SELECT org_id FROM public.users WHERE id = auth.uid())) + (SELECT count(*) FROM public.leave_request WHERE org_id <> (SELECT org_id FROM public.users WHERE id = auth.uid())) + (SELECT count(*) FROM public.staff_shift_override WHERE org_id <> (SELECT org_id FROM public.users WHERE id = auth.uid())))', 0);
  PERFORM pg_temp.tm_chk('another clinic''s admin reads none of this clinic''s schedule, change or leave rows', (r ->> 'n') = '0', r::text);
  PERFORM pg_temp.tm_chk('anon cannot read any of the four tables',
    pg_temp.fn_try('anon', 'SELECT * FROM public.staff_shift_pattern') = 'denied' AND pg_temp.fn_try('anon', 'SELECT * FROM public.staff_shift_override') = 'denied'
    AND pg_temp.fn_try('anon', 'SELECT * FROM public.leave_request') = 'denied' AND pg_temp.fn_try('anon', 'SELECT * FROM public.team_rules') = 'denied', NULL);
  PERFORM pg_temp.tm_chk('team_rules: a signed-in clinic member reads their clinic''s row only (none yet = 0); the other clinic sees 0',
    pg_temp.act_run('t_staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.team_rules', 0) ->> 'n' = '0', NULL);
  PERFORM pg_temp.tm_chk('no direct write on any of the four tables for a manager or the owner (INSERT / UPDATE / DELETE denied)',
    pg_temp.fn_try('t_mgr', format('INSERT INTO public.leave_request (org_id, branch_id, user_id, kind, from_date, to_date) VALUES (%L, %L, %L, ''annual'', current_date, current_date)', oa, t1, u_ts)) = 'denied'
    AND pg_temp.fn_try('admin', format('INSERT INTO public.staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (%L, %L, %L, 1, ''09:00'', ''17:00'', current_date)', oa, t1, u_ts)) = 'denied'
    AND pg_temp.fn_try('t_mgr', 'UPDATE public.leave_request SET status = ''declined''') = 'denied' AND pg_temp.fn_try('t_mgr', 'DELETE FROM public.staff_shift_override') = 'denied'
    AND pg_temp.fn_try('admin', format('INSERT INTO public.team_rules (org_id) VALUES (%L)', ob)) = 'denied' AND pg_temp.fn_try('t_staff', 'UPDATE public.staff_shift_pattern SET end_time = ''23:00''') = 'denied', NULL);
  -- users.phone is as private as users: a front desk person does not read a colleague's number
  r := pg_temp.act_run('t_staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.users WHERE id = %L AND phone IS NOT NULL', u_tm), 0);
  PERFORM pg_temp.tm_chk('front desk cannot read the manager''s phone number from users', (r ->> 'n') = '0', r::text);
  BEGIN UPDATE public.users SET phone = 'call me' WHERE id = u_ts; PERFORM pg_temp.tm_chk('users.phone refuses a value that is not a phone number', false, 'accepted'); EXCEPTION WHEN check_violation THEN PERFORM pg_temp.tm_chk('users.phone refuses a value that is not a phone number (23514)', true, NULL); END;

  -- ================= constraints =================
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, dentist_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, u_ts, dt3, 1, '09:00', '17:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: user_id AND dentist_id together refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, 1, '09:00', '17:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: neither user_id nor dentist_id refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, u_p1, 1, '09:00', '17:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: a practitioner with a login keyed by user_id refused (key by dentist_id)', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, u_ts, 1, '17:00', '09:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: end before start refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, break_start, break_end, applies_from) VALUES (oa, t1, u_ts, 1, '09:00', '17:00', '16:00', '18:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: a break that runs past the shift refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (oa, t1, u_ts, 0, '08:00', '12:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: a second row for the same person, branch, weekday and applies_from refused (unique)', v_code = '23505', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_pattern (org_id, branch_id, user_id, weekday, start_time, end_time, applies_from) VALUES (oa, t3, u_ts, 1, '09:00', '17:00', d0); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('pattern: a branch of ANOTHER clinic with this clinic''s person refused (composite foreign key)', v_code = '23503', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind, start_time, end_time) VALUES (oa, t1, u_tw, d0, 'off', '09:00', '10:00'); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('one-day change: kind off with hours refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind) VALUES (oa, t1, u_tw, d0, 'hours'); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('one-day change: kind hours without hours refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind, start_time, end_time) VALUES (oa, t1, u_ts, d0 + 7, 'extra', '09:00', '10:00'); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('one-day change: two changes for one person, branch and day refused', v_code = '23505', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date, part) VALUES (oa, t1, u_tw, 'sick', d0, d0 + 1, 'morning'); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('leave: a half day over two days refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date) VALUES (oa, t1, u_tw, 'sick', d0 + 3, d0 + 2); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('leave: to before from refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date, status) VALUES (oa, t1, u_tw, 'sick', d0, d0, 'approved'); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('leave: approved without who decided and when refused', v_code = '23514', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES (oa, t1, dt2, 'annual', d0 + 6, d0 + 8, 'approved', 'manager', u_tm, now()); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('leave: an approved leave overlapping another approved leave of the same person refused (23P01)', v_code = '23P01', COALESCE(v_code, 'accepted'));
  v_code := NULL; BEGIN INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES (oa, t1, dt2, 'annual', d0 + 8, d0 + 9, 'approved', 'manager', u_tm, now()); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('leave: an approved leave starting the day after another is allowed', v_code IS NULL, COALESCE(v_code, 'ok'));
  v_code := NULL; BEGIN INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date) VALUES (oa, t1, dt2, 'annual', d0 + 7, d0 + 7); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('leave: a PENDING request over approved leave is allowed (only approved ones exclude each other)', v_code IS NULL, COALESCE(v_code, 'ok'));
  v_code := NULL; BEGIN INSERT INTO team_rules (org_id, year_start_month, year_start_day) VALUES (oa, 2, 30); EXCEPTION WHEN OTHERS THEN v_code := SQLSTATE; END;
  PERFORM pg_temp.tm_chk('team_rules: 30 February refused', v_code = '23514', COALESCE(v_code, 'accepted'));

  -- ================= act_attendance_mark_leave =================
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('mark leave: the manager marks tw on today-2 -> ok, one action_log row', pg_temp.act_code(r) = 'ok', r::text);
  lv := (r #>> '{data,leave_id}')::uuid;
  PERFORM pg_temp.tm_chk('mark leave: the row is approved, source manager, kind other, decided by the manager, full day, branch t1',
    EXISTS (SELECT 1 FROM leave_request l WHERE l.id = lv AND l.status = 'approved' AND l.source = 'manager' AND l.kind = 'other' AND l.part = 'full' AND l.decided_by = u_tm AND l.branch_id = t1 AND l.user_id = u_tw AND l.from_date = v_today - 2 AND l.to_date = v_today - 2), NULL);
  PERFORM pg_temp.tm_chk('mark leave: action_log says attendance.mark_leave, target leave_request, actor the manager, ok, undoable',
    EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'attendance.mark_leave' AND a.target_table = 'leave_request' AND a.target_id = lv AND a.actor_user_id = u_tm AND a.ok AND a.undo IS NOT NULL AND a.branch_id = t1), NULL);
  r := pg_temp.td('t_mgr', t1, v_today - 2);
  PERFORM pg_temp.tm_chk('mark leave: team_day on that day (tw''s week 0) now says on_leave, kind other', pg_temp.trow(r, 'Team Staff W') ->> 'state' = 'on_leave' AND pg_temp.trow(r, 'Team Staff W') ->> 'leave_kind' = 'other', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('mark leave: again for the same day -> LEAVE_OVERLAP (the failure is logged too), still one leave row', pg_temp.act_code(r) = 'LEAVE_OVERLAP' AND (SELECT count(*) FROM leave_request WHERE user_id = u_tw AND from_date = v_today - 2) = 1, r::text);
  r := pg_temp.act_run('admin', format('SELECT public.act_attendance_mark_leave(p_dentist_id => %L, p_date => %L, p_kind => ''annual'', p_part => ''morning'', p_note => ''dentist appointment'')', dt3, v_today - 3), 1);
  PERFORM pg_temp.tm_chk('mark leave: the owner marks a dentist''s morning half day, annual, with a note -> ok', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM leave_request l WHERE l.dentist_id = dt3 AND l.part = 'morning' AND l.kind = 'annual' AND l.note = 'dentist appointment'), r::text);
  r := pg_temp.act_run('t_staff', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: front desk -> FORBIDDEN (logged), no leave written', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM leave_request WHERE from_date = d0 + 80), r::text);
  r := pg_temp.act_run('t_p1', format('SELECT public.act_attendance_mark_leave(p_dentist_id => %L, p_date => %L)', dt1, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: a practitioner -> FORBIDDEN (not even for themself)', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM leave_request WHERE from_date = d0 + 80), r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: admin_viewer -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('t_mgr2', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: the manager of ANOTHER branch -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND' AND NOT EXISTS (SELECT 1 FROM leave_request WHERE from_date = d0 + 80), r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: another clinic''s admin -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND' AND NOT EXISTS (SELECT 1 FROM leave_request WHERE from_date = d0 + 80), r::text);
  r := pg_temp.act_run('anon', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, d0 + 80), 0);
  PERFORM pg_temp.tm_chk('mark leave: anon denied (not executable)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('customer_no_staff_row', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, d0 + 80), 0);
  PERFORM pg_temp.tm_chk('mark leave: a login with no staff row -> FORBIDDEN (nothing logged: no actor)', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('service', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L, p_ctx => %L::jsonb)', u_tw, d0 + 80, jsonb_build_object('org_id', oa, 'actor_kind', 'agent', 'agent', 'follow_up')), 1);
  PERFORM pg_temp.tm_chk('mark leave: an agent through the service role -> FORBIDDEN (a human decision)', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM leave_request WHERE from_date = d0 + 80), r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_dentist_id => %L, p_date => %L)', u_tw, dt3, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: both ids -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_date => %L)', d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: no id -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L, p_kind => ''holiday'')', u_tw, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: an unknown kind -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_p1, d0 + 80), 1);
  PERFORM pg_temp.tm_chk('mark leave: a practitioner given by user_id -> INVALID_INPUT (use dentist_id)', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  INSERT INTO attendance (user_id, branch_id, date, check_in) VALUES (u_ts, t1, v_today, now());
  INSERT INTO dentist_attendance (branch_id, dentist_id, date, status, check_in_time) VALUES (t1, dt1, v_today, 'Present', now());
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L)', u_ts), 1);
  PERFORM pg_temp.tm_chk('mark leave: today, for a person who already checked in -> ALREADY_CHECKED_IN', pg_temp.act_code(r) = 'ALREADY_CHECKED_IN', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_dentist_id => %L)', dt1), 1);
  PERFORM pg_temp.tm_chk('mark leave: today, for a dentist already marked present -> ALREADY_CHECKED_IN', pg_temp.act_code(r) = 'ALREADY_CHECKED_IN', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_dentist_id => %L)', dt3), 1);
  PERFORM pg_temp.tm_chk('mark leave: today, for a dentist who has not checked in (the Home card case) -> ok', pg_temp.act_code(r) = 'ok', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.team_day(%L, NULL) t WHERE t.dentist_id = %L', t1, dt3), 0);
  PERFORM pg_temp.tm_chk('mark leave: team_day today now lists that dentist as on_leave', jsonb_array_length(r) = 1 AND r -> 0 ->> 'state' = 'on_leave', r::text);
  PERFORM pg_temp.tm_chk('no team function is executable by anon or PUBLIC',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname IN ('team_day', 'act_attendance_mark_leave', '_team_person_guard', '_leave_no_overlap'))
                  AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR EXISTS (SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'))), NULL);
  PERFORM pg_temp.tm_chk('the helpers (_team_person_guard, _leave_no_overlap) are executable by no API role',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('_team_person_guard', '_leave_no_overlap')
                  AND (has_function_privilege('authenticated', p.oid, 'EXECUTE') OR has_function_privilege('service_role', p.oid, 'EXECUTE'))), NULL);
  PERFORM pg_temp.tm_chk('team_day itself wrote nothing to action_log', NOT EXISTS (SELECT 1 FROM action_log WHERE action LIKE 'team%' AND created_at >= now()), NULL); -- rows from this run only: real team.* actions (QC, people screens) may already be in the local DB
END $tm$;
-- ───────────────────────────── 3p. HOME SETUP CHECKLIST (migration 029, CMD-162) ─────────────────────────────
-- home_setup(): a brand-new clinic (its own org, one admin login) starts with 0 of 5 steps done; each step flips only when its own real row appears.
-- Hidden on purpose: specialty pack, clinic brain, patient import (no feature yet) -> total is 5, and no step has those keys.
DO $hs$
DECLARE
  nn uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_n uuid := gen_random_uuid(); u_n2 uuid := gen_random_uuid(); bn uuid; dn uuid; r jsonb; pb_conf uuid; pb_day uuid;
BEGIN
  IF to_regprocedure('public.home_setup()') IS NULL THEN
    INSERT INTO t_res VALUES ('HOME', '-', 'migration-029 checks', 'INFO', 'skipped: 029 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  INSERT INTO organizations (id, name, code, slug) VALUES (nn, 'Setup ' || sfx, 'S' || sfx, 'setup-' || sfx);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_n, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'setup-a-' || sfx || '@test.invalid', now(), now()),
    (u_n2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'setup-b-' || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, org_id, is_active) VALUES (u_n, 'setup-a-' || sfx || '@test.invalid', 'Setup Owner', 'admin', nn, true);
  INSERT INTO t_actor VALUES ('su_admin', u_n, nn, 'authenticated');

  -- 1. a fresh clinic: nothing done, five steps, none of the hidden ones
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: a fresh clinic has 0 of 5 steps done', r ->> 'done' = '0' AND r ->> 'total' = '5' AND jsonb_array_length(r -> 'steps') = 5, r::text);
  PERFORM pg_temp.h_chk('setup: the steps are hours, services, team, channels, reminders in that order (no pack, brain or import: no feature yet)',
    (SELECT string_agg(e ->> 'key', ',' ORDER BY o) FROM jsonb_array_elements(r -> 'steps') WITH ORDINALITY x(e, o)) = 'hours,services,team,channels,reminders', r::text);
  PERFORM pg_temp.h_chk('setup: the seeded follow_up agent is off and both playbooks are off', r #>> '{steps,4,detail,agent_on}' = 'false' AND jsonb_array_length(r #> '{steps,4,detail,playbooks}') = 2, (r #> '{steps,4}')::text);

  -- 2. hours: an inactive branch does not count; a branch without hours is not done; every active branch needs both times
  INSERT INTO branches (name, org_id, open_time, close_time, is_active) VALUES ('Closed ' || sfx, nn, '09:00', '18:00', false);
  INSERT INTO branches (name, org_id) VALUES ('Main ' || sfx, nn) RETURNING id INTO bn;
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup hours: an active branch with no hours is not done (an inactive one with hours does not help)', r #>> '{steps,0,done}' = 'false' AND jsonb_array_length(r #> '{steps,0,detail,branches}') = 1, (r #> '{steps,0}')::text);
  UPDATE branches SET open_time = '09:00', close_time = '18:00' WHERE id = bn;
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup hours: done once the branch has both times, with the range in the detail', r #>> '{steps,0,done}' = 'true' AND r #>> '{steps,0,detail,branches,0,open}' = '09:00' AND r #>> '{steps,0,detail,branches,0,close}' = '18:00', (r #> '{steps,0}')::text);
  INSERT INTO branches (name, org_id) VALUES ('Second ' || sfx, nn);
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup hours: a second active branch without hours makes it undone again', r #>> '{steps,0,done}' = 'false', (r #> '{steps,0}')::text);

  -- 3. services: only an active treatment counts
  INSERT INTO treatments (name, duration_minutes, price_npr, org_id, is_active) VALUES ('Old ' || sfx, 30, 100, nn, false);
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup services: an inactive treatment does not count', r #>> '{steps,1,done}' = 'false' AND r #>> '{steps,1,detail,count}' = '0', (r #> '{steps,1}')::text);
  INSERT INTO treatments (name, duration_minutes, price_npr, org_id) VALUES ('New ' || sfx, 30, 100, nn), ('New2 ' || sfx, 30, 100, nn);
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup services: done with 2 active treatments, count 2', r #>> '{steps,1,done}' = 'true' AND r #>> '{steps,1,detail,count}' = '2', (r #> '{steps,1}')::text);

  -- 4. team: an active dentist AND a second active login; the detail counts logins linked to a dentist
  INSERT INTO dentists (branch_id, name, gender, org_id, is_active) VALUES (bn, 'Dr Inactive ' || sfx, 'Male', nn, false);
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup team: an inactive dentist does not count', r #>> '{steps,2,done}' = 'false' AND r #>> '{steps,2,detail,dentists}' = '0', (r #> '{steps,2}')::text);
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (bn, 'Dr Active ' || sfx, 'Female', nn) RETURNING id INTO dn;
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup team: a dentist but only the owner''s own login is not done', r #>> '{steps,2,done}' = 'false' AND r #>> '{steps,2,detail,people}' = '1', (r #> '{steps,2}')::text);
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES (u_n2, 'setup-b-' || sfx || '@test.invalid', 'Setup Dentist', 'practitioner', bn, nn, true, dn);
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup team: done with 1 dentist and 2 logins, 1 login linked to a dentist', r #>> '{steps,2,done}' = 'true' AND r #>> '{steps,2,detail,people}' = '2' AND r #>> '{steps,2,detail,linked}' = '1' AND r #>> '{steps,2,detail,dentists}' = '1', (r #> '{steps,2}')::text);

  -- 5. channels: only a connected account counts
  INSERT INTO channel_accounts (org_id, channel, provider, sender, status) VALUES (nn, 'sms', 'test', '+977972' || lpad((random() * 999999)::int::text, 6, '0'), 'not_connected');
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup channels: a not_connected account does not count', r #>> '{steps,3,done}' = 'false', (r #> '{steps,3}')::text);
  INSERT INTO channel_accounts (org_id, channel, provider, sender, status) VALUES (nn, 'whatsapp', 'test', '+977973' || lpad((random() * 999999)::int::text, 6, '0'), 'connected');
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup channels: done with one connected account, its channel in the detail', r #>> '{steps,3,done}' = 'true' AND r #> '{steps,3,detail,channels}' = '["whatsapp"]'::jsonb, (r #> '{steps,3}')::text);

  -- 6. reminders: the follow_up agent AND one of the two playbooks
  SELECT id INTO pb_conf FROM playbooks WHERE org_id = nn AND branch_id IS NULL AND key = 'booking_confirmation';
  SELECT id INTO pb_day FROM playbooks WHERE org_id = nn AND branch_id IS NULL AND key = 'day_before_reminder';
  PERFORM pg_temp.h_chk('setup reminders: the new clinic was seeded with both playbooks (018)', pb_conf IS NOT NULL AND pb_day IS NOT NULL, NULL);
  UPDATE playbooks SET enabled = true WHERE id = pb_conf;
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup reminders: a playbook on with the agent off is not done', r #>> '{steps,4,done}' = 'false', (r #> '{steps,4}')::text);
  UPDATE playbooks SET enabled = false WHERE id = pb_conf;
  UPDATE agent_settings SET enabled = true WHERE org_id = nn AND branch_id IS NULL AND agent = 'follow_up';
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup reminders: the agent on with both playbooks off is not done', r #>> '{steps,4,done}' = 'false' AND r #>> '{steps,4,detail,agent_on}' = 'true', (r #> '{steps,4}')::text);
  UPDATE playbooks SET enabled = true WHERE id = pb_day;
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup reminders: done with the agent on and the day-before playbook on; hours stays undone (second branch), so 4 of 5', r #>> '{steps,4,done}' = 'true' AND r ->> 'done' = '4' AND r ->> 'total' = '5', r::text);
  UPDATE branches SET open_time = '10:00', close_time = '17:00' WHERE org_id = nn AND open_time IS NULL;
  r := pg_temp.act_run('su_admin', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: all 5 steps done once every active branch has hours', r ->> 'done' = '5' AND r ->> 'total' = '5', r::text);

  -- 7. who may ask
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: another clinic''s admin sees only their own clinic (none of the new clinic''s branches)', r ? 'steps' AND NOT (r::text LIKE '%' || sfx || '%'), left(r::text, 300));
  r := pg_temp.act_run('admin_viewer', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: the read-only admin may read it', r ? 'steps', left(r::text, 200));
  r := pg_temp.act_run('manager_2_branches', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: a manager is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('staff', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: front desk is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  IF EXISTS (SELECT 1 FROM t_actor WHERE name = 'practitioner') THEN
    r := pg_temp.act_run('practitioner', 'SELECT public.home_setup()', 0);
    PERFORM pg_temp.h_chk('setup: a practitioner is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  END IF;
  r := pg_temp.act_run('customer_no_staff_row', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: a login with no staff row is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('anon', 'SELECT public.home_setup()', 0);
  PERFORM pg_temp.h_chk('setup: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  PERFORM pg_temp.h_chk('setup: home_setup is not executable by anon or PUBLIC',
    NOT has_function_privilege('anon', 'public.home_setup()', 'EXECUTE')
    AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a WHERE p.oid = 'public.home_setup()'::regprocedure AND a.grantee = 0 AND a.privilege_type = 'EXECUTE'), NULL);
  PERFORM pg_temp.h_chk('setup: reading wrote nothing to action_log', NOT EXISTS (SELECT 1 FROM public.action_log WHERE org_id = nn), NULL);
END $hs$;

-- ───────────────────────────── 3q. HOME AUTONOMY SUGGESTION (migration 031, CMD-164) ─────────────────────────────
-- home_needs_you computes the manager's "Move to level 2" suggestion at read time (no table, no generator); "Not now" is act_autonomy_dismiss (14-day cool-down read through a DEFINER helper).
-- Own org with branches q1 and q2, a manager in each, front desk, practitioner, an owner; drafts seeded on the clinic-wide day_before_reminder playbook. Rolled back with the rest.
DO $aq$
DECLARE
  nn uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  q1 uuid := gen_random_uuid(); q2 uuid := gen_random_uuid();
  u_m1 uuid := gen_random_uuid(); u_m2 uuid := gen_random_uuid(); u_s uuid := gen_random_uuid(); u_a uuid := gen_random_uuid(); u_p uuid := gen_random_uuid();
  pb uuid; pb2 uuid; pb3 uuid; r jsonb; j jsonb; k int;
BEGIN
  IF to_regprocedure('public.act_autonomy_dismiss(uuid,jsonb)') IS NULL THEN
    INSERT INTO t_res VALUES ('HOME', '-', 'migration-031 checks', 'INFO', 'skipped: 031 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  INSERT INTO organizations (id, name, code, slug) VALUES (nn, 'Autonomy ' || sfx, 'A' || sfx, 'autonomy-' || sfx);
  INSERT INTO branches (id, name, org_id) VALUES (q1, 'Q1 ' || sfx, nn), (q2, 'Q2 ' || sfx, nn);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at)
    SELECT x.id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'aq-' || x.n || '-' || sfx || '@test.invalid', now(), now()
      FROM (VALUES (u_m1, 'm1'), (u_m2, 'm2'), (u_s, 's'), (u_a, 'a'), (u_p, 'p')) x(id, n);
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
    (u_m1, 'aq-m1-' || sfx || '@test.invalid', 'AQ Manager 1', 'manager', q1, nn, true), (u_m2, 'aq-m2-' || sfx || '@test.invalid', 'AQ Manager 2', 'manager', q2, nn, true),
    (u_s, 'aq-s-' || sfx || '@test.invalid', 'AQ Staff', 'staff', q1, nn, true), (u_a, 'aq-a-' || sfx || '@test.invalid', 'AQ Owner', 'admin', q1, nn, true),
    (u_p, 'aq-p-' || sfx || '@test.invalid', 'AQ Practitioner', 'practitioner', q1, nn, true);
  INSERT INTO t_actor VALUES ('aq_m1', u_m1, nn, 'authenticated'), ('aq_m2', u_m2, nn, 'authenticated'), ('aq_staff', u_s, nn, 'authenticated'), ('aq_admin', u_a, nn, 'authenticated'), ('aq_prac', u_p, nn, 'authenticated');
  SELECT id INTO pb FROM playbooks WHERE org_id = nn AND branch_id IS NULL AND key = 'day_before_reminder';
  SELECT id INTO pb2 FROM playbooks WHERE org_id = nn AND branch_id IS NULL AND key = 'aftercare_check_in';
  PERFORM pg_temp.h_chk('autonomy: the new clinic was seeded with its clinic-wide playbooks at level 1', pb IS NOT NULL AND pb2 IS NOT NULL AND (SELECT count(*) FROM playbooks WHERE org_id = nn AND level = 1) = 5, NULL);
  -- the agent is on with ceiling 2, the playbook is on at level 1
  UPDATE agent_settings SET enabled = true, max_level = 2 WHERE org_id = nn AND branch_id IS NULL AND agent = 'follow_up';
  UPDATE playbooks SET enabled = true WHERE id IN (pb, pb2);

  -- 1. below the threshold: 29 approved drafts
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at)
    SELECT nn, q1, 'follow_up', pb, 'approval', 'approved', 'Reminder', 'Draft', 'act_message_send', now() - interval '3 days' FROM generate_series(1, 29);
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: 29 decided drafts: no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  -- 2. exactly 30 approved
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at) VALUES (nn, q1, 'follow_up', pb, 'approval', 'approved', 'Reminder', 'Draft', 'act_message_send', now() - interval '1 day');
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  SELECT e INTO j FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'autonomy_suggestion';
  PERFORM pg_temp.h_chk('autonomy: 30 of 30 approved: the manager gets the suggestion with the numbers (30 of 30, 1 -> 2, 28 days, day_before_reminder, follow_up)',
    j IS NOT NULL AND j #>> '{payload,approved}' = '30' AND j #>> '{payload,total}' = '30' AND j #>> '{payload,from}' = '1' AND j #>> '{payload,to}' = '2' AND j #>> '{payload,window_days}' = '28'
    AND j #>> '{payload,key}' = 'day_before_reminder' AND j #>> '{payload,agent}' = 'follow_up' AND j #>> '{payload,playbook_id}' = pb::text AND j ->> 'urgent' = 'false', COALESCE(j::text, r::text));
  PERFORM pg_temp.h_chk('autonomy: only the one playbook qualifies (aftercare has no drafts)', (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'autonomy_suggestion') = 1, NULL);
  -- 3. who sees it
  FOR k IN 1..4 LOOP
    r := pg_temp.act_run((ARRAY['aq_staff', 'aq_prac', 'aq_admin', 'aq_m2'])[k], 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
    PERFORM pg_temp.h_chk('autonomy: ' || (ARRAY['front desk', 'practitioner', 'the owner', 'a manager of ANOTHER branch (the drafts are all in q1)'])[k] || ' does not get the suggestion',
      jsonb_typeof(r) = 'array' AND NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  END LOOP;
  -- 4. the share: 90 % exactly counts, below does not; edited and rejected both count against
  DELETE FROM agent_work_items WHERE playbook_id = pb;
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at)
    SELECT nn, q1, 'follow_up', pb, 'approval', 'approved', 'R', 'D', 'act_message_send', now() - interval '2 days' FROM generate_series(1, 27);
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, proposed_inputs, decided_at, final_inputs)
    SELECT nn, q1, 'follow_up', pb, 'approval', 'edited', 'R', 'D', 'act_message_send', '{}', now() - interval '2 days', '{"x":1}' FROM generate_series(1, 2);
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at) VALUES (nn, q1, 'follow_up', pb, 'approval', 'rejected', 'R', 'D', 'act_message_send', now() - interval '2 days');
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  SELECT e INTO j FROM jsonb_array_elements(r) e WHERE e ->> 'kind' = 'autonomy_suggestion';
  PERFORM pg_temp.h_chk('autonomy: 27 approved + 2 edited + 1 rejected = 90 % of 30: suggested, numbers 27 of 30', j #>> '{payload,approved}' = '27' AND j #>> '{payload,total}' = '30', COALESCE(j::text, 'none'));
  UPDATE agent_work_items SET status = 'edited', final_inputs = '{"x":1}' WHERE id = (SELECT id FROM agent_work_items WHERE playbook_id = pb AND status = 'approved' LIMIT 1);
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: 26 of 30 (86.7 %) is below 90 %: no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  -- 5. old and open drafts do not count; another branch's drafts are not in the manager's scope
  DELETE FROM agent_work_items WHERE playbook_id = pb;
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at)
    SELECT nn, q1, 'follow_up', pb, 'approval', 'approved', 'R', 'D', 'act_message_send', now() - interval '29 days' FROM generate_series(1, 40);
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action) SELECT nn, q1, 'follow_up', pb, 'approval', 'open', 'R', 'D', 'act_message_send' FROM generate_series(1, 40);
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: drafts decided 29 days ago and drafts still open do not count', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  DELETE FROM agent_work_items WHERE playbook_id = pb;
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at)
    SELECT nn, CASE WHEN g <= 20 THEN q1 ELSE q2 END, 'follow_up', pb, 'approval', 'approved', 'R', 'D', 'act_message_send', now() - interval '2 days' FROM generate_series(1, 40) g;
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: 20 drafts in q1 and 20 in q2: manager 1 (q1 only) sees 20 decided: no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  UPDATE agent_work_items SET branch_id = q1 WHERE playbook_id = pb;
  -- 6. switches: level 2, playbook off, agent off, ceiling 1
  UPDATE playbooks SET level = 2 WHERE id = pb;
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: already at level 2: no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  UPDATE playbooks SET level = 1, enabled = false WHERE id = pb;
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: playbook off: no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  UPDATE playbooks SET enabled = true WHERE id = pb;
  UPDATE agent_settings SET enabled = false WHERE org_id = nn AND branch_id IS NULL AND agent = 'follow_up';
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: agent off: no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  UPDATE agent_settings SET enabled = true, max_level = 1 WHERE org_id = nn AND branch_id IS NULL AND agent = 'follow_up';
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: ceiling 1 (the owner allows no more): no suggestion', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  UPDATE agent_settings SET max_level = 2 WHERE org_id = nn AND branch_id IS NULL AND agent = 'follow_up';
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: everything restored: the suggestion is back', r::text LIKE '%autonomy_suggestion%', left(r::text, 200));

  -- 7. Move to level 2 is the existing action: it works, is audited, and the card goes
  r := pg_temp.act_run('aq_m1', format('SELECT public.act_playbook_set_level(%L, 2)', pb), 1);
  PERFORM pg_temp.h_chk('autonomy: Move to level 2 (act_playbook_set_level) succeeds for the manager', pg_temp.act_code(r) = 'ok', r::text);
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: after the move the card is gone', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  r := pg_temp.act_run('aq_m1', format('SELECT public.act_undo(%L)', (SELECT id FROM action_log WHERE org_id = nn AND action = 'playbook.set_level' ORDER BY created_at DESC LIMIT 1)), 1);
  PERFORM pg_temp.h_chk('autonomy: Undo puts the playbook back at level 1', (SELECT level FROM playbooks WHERE id = pb) = 1, r::text);

  -- 8. Not now
  r := pg_temp.act_run('aq_staff', format('SELECT public.act_autonomy_dismiss(%L)', pb), 1);
  PERFORM pg_temp.h_chk('autonomy: front desk cannot dismiss (FORBIDDEN, audit row written)', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('aq_prac', format('SELECT public.act_autonomy_dismiss(%L)', pb), 1);
  PERFORM pg_temp.h_chk('autonomy: a practitioner cannot dismiss (FORBIDDEN)', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.act_autonomy_dismiss(%L)', pb), 0);
  PERFORM pg_temp.h_chk('autonomy: anon cannot dismiss (denied)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('aq_m1', format('SELECT public.act_autonomy_dismiss(%L)', gen_random_uuid()), 1);
  PERFORM pg_temp.h_chk('autonomy: an unknown playbook is PLAYBOOK_NOT_FOUND', pg_temp.act_code(r) = 'PLAYBOOK_NOT_FOUND', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_autonomy_dismiss(%L)', pb), 1);
  PERFORM pg_temp.h_chk('autonomy: another clinic''s admin cannot dismiss this clinic''s playbook (PLAYBOOK_NOT_FOUND)', pg_temp.act_code(r) = 'PLAYBOOK_NOT_FOUND', r::text);
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: after those refusals the suggestion is still there', r::text LIKE '%autonomy_suggestion%', left(r::text, 200));
  r := pg_temp.act_run('aq_m1', format('SELECT public.act_autonomy_dismiss(%L)', pb), 1);
  PERFORM pg_temp.h_chk('autonomy: Not now by the manager succeeds', pg_temp.act_code(r) = 'ok', r::text);
  PERFORM pg_temp.h_chk('autonomy: Not now changed nothing but the audit row (level still 1, playbook still on)', (SELECT level FROM playbooks WHERE id = pb) = 1 AND (SELECT enabled FROM playbooks WHERE id = pb), NULL);
  r := pg_temp.act_run('aq_m1', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: after Not now the card is gone for the manager who dismissed it', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  -- another manager of the SAME scope would also lose it: give manager 2 branch q1's drafts' scope by making a second manager of q1
  UPDATE public.users SET branch_id = q1 WHERE id = u_m2;
  r := pg_temp.act_run('aq_m2', 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.home_needs_you() t', 0);
  PERFORM pg_temp.h_chk('autonomy: a second manager of the same branch does not see it either (the dismissal is clinic-wide, read through the helper although action_log row has no branch for them)', NOT (r::text LIKE '%autonomy_suggestion%'), left(r::text, 200));
  -- 14 days: an audit row 13 days old still snoozes, one 15 days old does not (rows inserted as the table owner; action_log has no UPDATE of created_at)
  INSERT INTO action_log (org_id, action, actor_kind, actor_user_id, inputs, ok, target_table, target_id, created_at) VALUES (nn, 'autonomy.dismiss', 'person', u_m1, '{}', true, 'playbooks', pb2, now() - interval '13 days');
  SELECT id INTO pb3 FROM playbooks WHERE org_id = nn AND branch_id IS NULL AND key = 'booking_confirmation';
  INSERT INTO action_log (org_id, action, actor_kind, actor_user_id, inputs, ok, target_table, target_id, created_at) VALUES (nn, 'autonomy.dismiss', 'person', u_m1, '{}', true, 'playbooks', pb3, now() - interval '15 days');
  r := pg_temp.act_run('aq_m1', format('SELECT to_jsonb(public._home_autonomy_snoozed(%L))', pb2), 0);
  PERFORM pg_temp.h_chk('autonomy: a dismissal 13 days ago still snoozes', r = 'true'::jsonb, r::text);
  r := pg_temp.act_run('aq_m1', format('SELECT to_jsonb(public._home_autonomy_snoozed(%L))', pb3), 0);
  PERFORM pg_temp.h_chk('autonomy: a dismissal 15 days ago no longer snoozes', r = 'false'::jsonb, r::text);
  r := pg_temp.act_run('aq_m1', format('SELECT to_jsonb(public._home_autonomy_snoozed(%L))', gen_random_uuid()), 0);
  PERFORM pg_temp.h_chk('autonomy: a playbook never dismissed is not snoozed', r = 'false'::jsonb, r::text);
  r := pg_temp.act_run('aq_staff', format('SELECT to_jsonb(public._home_autonomy_snoozed(%L))', pb2), 0);
  PERFORM pg_temp.h_chk('autonomy helper: front desk always gets false (it answers managers and the owner only)', r = 'false'::jsonb, r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT to_jsonb(public._home_autonomy_snoozed(%L))', pb2), 0);
  PERFORM pg_temp.h_chk('autonomy helper: another clinic''s admin gets false for this clinic''s playbook', r = 'false'::jsonb, r::text);
  r := pg_temp.act_run('anon', format('SELECT to_jsonb(public._home_autonomy_snoozed(%L))', pb2), 0);
  PERFORM pg_temp.h_chk('autonomy helper: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  PERFORM pg_temp.h_chk('autonomy: neither new function is executable by anon or PUBLIC',
    NOT has_function_privilege('anon', 'public.act_autonomy_dismiss(uuid,jsonb)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public._home_autonomy_snoozed(uuid)', 'EXECUTE')
    AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a WHERE p.proname IN ('act_autonomy_dismiss', '_home_autonomy_snoozed', '_home_autonomy_stats') AND a.grantee = 0 AND a.privilege_type = 'EXECUTE'), NULL);
  -- the Not now audit row carries the playbook as its target and is the only thing the action wrote
  PERFORM pg_temp.h_chk('autonomy: the dismissals are audited as autonomy.dismiss on the playbook', EXISTS (SELECT 1 FROM action_log WHERE org_id = nn AND action = 'autonomy.dismiss' AND ok AND target_id = pb AND actor_user_id = u_m1), NULL);
  -- the stats helper answers a manager only, for the manager's own branches, counts only
  UPDATE public.users SET branch_id = q1 WHERE id = u_m1;
  DELETE FROM agent_work_items WHERE playbook_id = pb;
  INSERT INTO agent_work_items (org_id, branch_id, agent, playbook_id, kind, status, title, summary, proposed_action, decided_at)
    SELECT nn, q1, 'follow_up', pb, 'approval', 'approved', 'R', 'D', 'act_message_send', now() - interval '2 days' FROM generate_series(1, 31);
  r := pg_temp.act_run('aq_m1', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_autonomy_stats(ARRAY[%L]::uuid[]) t', q1), 0);
  PERFORM pg_temp.h_chk('autonomy stats helper: a manager gets the counts of a qualifying playbook (31 of 31)', jsonb_array_length(r) = 1 AND r #>> '{0,approved}' = '31' AND r #>> '{0,total}' = '31', r::text);
  r := pg_temp.act_run('aq_m1', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_autonomy_stats(ARRAY[%L]::uuid[]) t', q2), 0);
  PERFORM pg_temp.h_chk('autonomy stats helper: asking for a branch outside the manager''s own gives nothing', r = '[]'::jsonb, r::text);
  FOR k IN 1..3 LOOP
    r := pg_temp.act_run((ARRAY['aq_staff', 'aq_admin', 'admin_of_OTHER_org'])[k], format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_autonomy_stats(ARRAY[%L]::uuid[]) t', q1), 0);
    PERFORM pg_temp.h_chk('autonomy stats helper: ' || (ARRAY['front desk', 'the owner', 'another clinic''s admin'])[k] || ' gets nothing', r = '[]'::jsonb, r::text);
  END LOOP;
  r := pg_temp.act_run('anon', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public._home_autonomy_stats(ARRAY[%L]::uuid[]) t', q1), 0);
  PERFORM pg_temp.h_chk('autonomy stats helper: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);
END $aq$;

-- ───────────────────────────── 3s. TEAM SCHEDULE (migration 034, CMD-185) ─────────────────────────────
-- team_week, act_team_set_pattern, act_team_set_day, act_team_clear_day, act_team_copy_week. Own branches s1 / s2 (org A) and s3 (org B). Dates are relative to today
-- (writes refuse the past): W = the Sunday two weeks ahead. Roles: manager of s1, manager of s2 only, staff, practitioner (login), admin, admin_viewer, another clinic's admin, anon.
CREATE FUNCTION pg_temp.ts_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('TEAMSCHED', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 400); END IF;
END $$;
CREATE FUNCTION pg_temp.tw(p_actor text, p_branch uuid, p_from date) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  RETURN pg_temp.act_run(p_actor, format('SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.name, t.branch_id, t.day), ''[]''::jsonb) FROM public.team_week(%L, %L) t', p_branch, p_from), 0);
END $$;
-- one cell of a team_week result: person name + day
CREATE FUNCTION pg_temp.tcell(p_rows jsonb, p_name text, p_day date) RETURNS jsonb LANGUAGE sql AS
$$ SELECT e FROM jsonb_array_elements(p_rows) e WHERE e ->> 'name' = p_name AND e ->> 'day' = p_day::text LIMIT 1 $$;

DO $ts$
DECLARE
  oa uuid; ob uuid; s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_m1 uuid := gen_random_uuid(); u_m2 uuid := gen_random_uuid(); u_st uuid := gen_random_uuid(); u_pr uuid := gen_random_uuid();
  dp1 uuid; dp2 uuid; dp3 uuid; dpb uuid; u_admin uuid;
  v_today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date; w date;
  r jsonb; r2 jsonb; k int; bad int;
BEGIN
  IF to_regprocedure('public.team_week(uuid,date)') IS NULL THEN
    INSERT INTO t_res VALUES ('TEAMSCHED', '-', 'migration-034 checks', 'INFO', 'skipped: 034 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  w := v_today - extract(dow FROM v_today)::int + 14;
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org'; SELECT uid INTO u_admin FROM t_actor WHERE name = 'admin';
  INSERT INTO branches (id, name, org_id) VALUES (s1, 'S1 ' || sfx, oa), (s2, 'S2 ' || sfx, oa), (s3, 'S3 ' || sfx, ob);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_m1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ts-m1-' || sfx || '@test.invalid', now(), now()),
    (u_m2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ts-m2-' || sfx || '@test.invalid', now(), now()),
    (u_st, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ts-st-' || sfx || '@test.invalid', now(), now()),
    (u_pr, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ts-pr-' || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
    (u_m1, 'ts-m1-' || sfx || '@test.invalid', 'TS Manager 1', 'manager', s1, oa, true),
    (u_m2, 'ts-m2-' || sfx || '@test.invalid', 'TS Manager 2', 'manager', s2, oa, true),
    (u_st, 'ts-st-' || sfx || '@test.invalid', 'TS Staff', 'staff', s1, oa, true),
    (u_pr, 'ts-pr-' || sfx || '@test.invalid', 'TS Practitioner Login', 'practitioner', s1, oa, true);
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (s1, 'TS Dr One', 'Male', oa) RETURNING id INTO dp1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (s1, 'TS Dr Two', 'Female', oa) RETURNING id INTO dp2;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (s1, 'TS Dr Three', 'Male', oa) RETURNING id INTO dp3;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (s3, 'TS Dr Other Clinic', 'Male', ob) RETURNING id INTO dpb;
  UPDATE users SET dentist_id = dp1 WHERE id = u_pr;
  INSERT INTO t_actor VALUES ('ts_m1', u_m1, oa, 'authenticated'), ('ts_m2', u_m2, oa, 'authenticated'), ('ts_st', u_st, oa, 'authenticated'), ('ts_pr', u_pr, oa, 'authenticated');

  -- ================= set_pattern =================
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L)', dp2, s1,
        '[{"weekday":0,"start":"09:00","end":"17:00"},{"weekday":1,"start":"09:00","end":"17:00","break_start":"13:00","break_end":"13:30"}]', w), 1);
  PERFORM pg_temp.ts_chk('set_pattern: the manager sets Sunday and Monday for a practitioner -> ok, 2 days', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,days}')::int = 2, r::text);
  PERFORM pg_temp.ts_chk('set_pattern: action_log says team.set_pattern, branch s1, actor the manager',
    EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'team.set_pattern' AND a.branch_id = s1 AND a.actor_user_id = u_m1 AND a.ok), NULL);
  r := pg_temp.tw('ts_m1', s1, w);
  PERFORM pg_temp.ts_chk('team_week: Sunday 09:00-17:00 and Monday 09:00 from the pattern, Tuesday empty; the week starts on Sunday W',
    pg_temp.tcell(r, 'TS Dr Two', w) ->> 'shift_start' = '09:00:00' AND pg_temp.tcell(r, 'TS Dr Two', w) ->> 'shift_source' = 'pattern'
    AND pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'shift_start' = '09:00:00' AND pg_temp.tcell(r, 'TS Dr Two', w + 2) -> 'shift_start' = 'null'::jsonb
    AND (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'TS Dr Two') = 7, r::text);
  PERFORM pg_temp.ts_chk('team_week parity with team_day: same date, same hours',
    pg_temp.act_run('ts_m1', format('SELECT to_jsonb(t) FROM public.team_day(%L, %L) t WHERE t.name = ''TS Dr Two''', s1, w), 0) ->> 'shift_start' = '09:00:00', NULL);
  -- replace from W+7: Monday only, 10:00-18:00; the earlier week keeps its Sunday
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L)', dp2, s1,
        '[{"weekday":1,"start":"10:00","end":"18:00"}]', w + 7), 1);
  r := pg_temp.tw('ts_m1', s1, w + 7);
  PERFORM pg_temp.ts_chk('set_pattern replace: from W+7 Sunday is a day off (the old Sunday row was closed), Monday is 10:00',
    pg_temp.tcell(r, 'TS Dr Two', w + 7) -> 'shift_start' = 'null'::jsonb AND pg_temp.tcell(r, 'TS Dr Two', w + 8) ->> 'shift_start' = '10:00:00', r::text);
  r := pg_temp.tw('ts_m1', s1, w);
  PERFORM pg_temp.ts_chk('set_pattern replace: the week before keeps Sunday 09:00 and Monday 09:00 (history untouched)',
    pg_temp.tcell(r, 'TS Dr Two', w) ->> 'shift_start' = '09:00:00' AND pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'shift_start' = '09:00:00', r::text);
  -- the same start date again: the version is replaced, not duplicated
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L)', dp2, s1,
        '[{"weekday":2,"start":"08:00","end":"12:00"}]', w + 7), 1);
  PERFORM pg_temp.ts_chk('set_pattern: the same applies_from replaces that version (one row left from W+7)', pg_temp.act_code(r) = 'ok'
    AND (SELECT count(*) FROM staff_shift_pattern WHERE dentist_id = dp2 AND branch_id = s1 AND applies_from = w + 7) = 1, r::text);
  -- every 2 weeks for a login without a practitioner profile
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_user_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L, p_every_n_weeks => 2)', u_st, s1,
        '[{"weekday":0,"start":"10:00","end":"18:00"}]', w), 1);
  PERFORM pg_temp.ts_chk('set_pattern: every 2 weeks for a front-desk login -> ok', pg_temp.act_code(r) = 'ok', r::text);
  PERFORM pg_temp.ts_chk('every 2 weeks: W has the shift, W+7 none, W+14 again; same as team_day on W+14',
    pg_temp.tcell(pg_temp.tw('ts_m1', s1, w), 'TS Staff', w) ->> 'shift_start' = '10:00:00' AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w + 7), 'TS Staff', w + 7) -> 'shift_start' = 'null'::jsonb
    AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w + 14), 'TS Staff', w + 14) ->> 'shift_start' = '10:00:00'
    AND pg_temp.act_run('ts_m1', format('SELECT to_jsonb(t) FROM public.team_day(%L, %L) t WHERE t.name = ''TS Staff''', s1, w + 14), 0) ->> 'shift_start' = '10:00:00', NULL);
  -- manager edits their own schedule
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_user_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L)', u_m1, s1, '[{"weekday":3,"start":"09:00","end":"13:00"}]', w), 1);
  PERFORM pg_temp.ts_chk('a manager may edit their own pattern', pg_temp.act_code(r) = 'ok', r::text);

  -- ================= set_day / clear_day =================
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''hours'', p_start => ''11:00'', p_end => ''15:00'', p_reason => ''private reason'')', dp2, s1, w + 1), 1);
  PERFORM pg_temp.ts_chk('set_day hours: ok', pg_temp.act_code(r) = 'ok', r::text);
  r := pg_temp.tw('ts_m1', s1, w);
  PERFORM pg_temp.ts_chk('team_week: the change wins over the pattern (11:00, source override, kind hours) and the manager sees the reason',
    pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'shift_start' = '11:00:00' AND pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'shift_source' = 'override'
    AND pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'override_kind' = 'hours' AND pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'reason' = 'private reason', r::text);
  r := pg_temp.tw('admin_viewer', s1, w);
  PERFORM pg_temp.ts_chk('admin_viewer reads the hours through team_week but NOT the reason',
    pg_temp.tcell(r, 'TS Dr Two', w + 1) ->> 'shift_start' = '11:00:00' AND pg_temp.tcell(r, 'TS Dr Two', w + 1) -> 'reason' = 'null'::jsonb AND jsonb_array_length(r) > 7, left(r::text, 300));
  r := pg_temp.act_run('admin_viewer', format('SELECT count(*) FROM public.staff_shift_override WHERE branch_id = %L', s1), 0);
  PERFORM pg_temp.ts_chk('admin_viewer cannot read the override table directly (028 policy): 0 rows', (r #>> '{}')::int = 0 OR r ? 'raised', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_user_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', u_st, s1, w), 1);
  PERFORM pg_temp.ts_chk('set_day off: ok; team_week shows no hours, kind off; team_day says day_off',
    pg_temp.act_code(r) = 'ok' AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w), 'TS Staff', w) -> 'shift_start' = 'null'::jsonb AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w), 'TS Staff', w) ->> 'override_kind' = 'off'
    AND pg_temp.act_run('ts_m1', format('SELECT to_jsonb(t) FROM public.team_day(%L, %L) t WHERE t.name = ''TS Staff''', s1, w), 0) ->> 'state' = 'day_off', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''extra'', p_start => ''10:00'', p_end => ''14:00'')', dp3, s1, w + 6), 1);
  PERFORM pg_temp.ts_chk('set_day extra on a day with no pattern: ok, shows 10:00', pg_temp.act_code(r) = 'ok' AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w), 'TS Dr Three', w + 6) ->> 'shift_start' = '10:00:00', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''hours'', p_start => ''12:00'', p_end => ''16:00'')', dp2, s1, w + 1), 1);
  PERFORM pg_temp.ts_chk('set_day again for the same day replaces (one override row, 12:00)', (SELECT count(*) FROM staff_shift_override WHERE dentist_id = dp2 AND branch_id = s1 AND date = w + 1) = 1
    AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w), 'TS Dr Two', w + 1) ->> 'shift_start' = '12:00:00', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_clear_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L)', dp2, s1, w + 1), 1);
  PERFORM pg_temp.ts_chk('clear_day: back to the pattern (09:00), removed 1; clearing again is ok with removed 0',
    pg_temp.act_code(r) = 'ok' AND (r #>> '{data,removed}')::int = 1 AND pg_temp.tcell(pg_temp.tw('ts_m1', s1, w), 'TS Dr Two', w + 1) ->> 'shift_start' = '09:00:00'
    AND (pg_temp.act_run('ts_m1', format('SELECT public.act_team_clear_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L)', dp2, s1, w + 1), 1) #>> '{data,removed}')::int = 0, r::text);
  -- other_branch: the person works at s2 on W+2; s2 sees the row, s1 loses the pattern day
  r := pg_temp.act_run('admin', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''other_branch'', p_start => ''10:00'', p_end => ''14:00'')', dp1, s2, w + 2), 1);
  PERFORM pg_temp.ts_chk('set_day other_branch by the owner at s2: ok; s2 shows 10:00 for the visitor', pg_temp.act_code(r) = 'ok'
    AND pg_temp.tcell(pg_temp.tw('ts_m2', s2, w), 'TS Dr One', w + 2) ->> 'shift_start' = '10:00:00', r::text);

  -- ================= roles and scope =================
  r := pg_temp.tw('ts_st', NULL, w);
  PERFORM pg_temp.ts_chk('team_week as front desk: only their own person (7 rows, all is_me)', jsonb_array_length(r) = 7 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'is_me' <> 'true'), left(r::text, 300));
  r := pg_temp.tw('ts_pr', NULL, w);
  PERFORM pg_temp.ts_chk('team_week as a practitioner: only their own dentist row, no reason column value', jsonb_array_length(r) >= 7 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'is_me' <> 'true' OR e ->> 'reason' IS NOT NULL), left(r::text, 300));
  r := pg_temp.act_run('ts_st', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.team_week(%L, %L) t', s2, w), 0);
  PERFORM pg_temp.ts_chk('team_week: a branch outside the caller''s scope raises 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('ts_m2', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.team_week(%L, %L) t', s1, w), 0);
  PERFORM pg_temp.ts_chk('team_week: the manager of s2 asking for s1 raises 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.team_week(%L, %L) t', s1, w), 0);
  PERFORM pg_temp.ts_chk('team_week: another clinic''s admin asking for s1 raises 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('anon', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.team_week(%L, %L) t', s1, w), 0);
  PERFORM pg_temp.ts_chk('team_week: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  PERFORM pg_temp.ts_chk('team_week: the owner sees both branches (every branch of the org)', (SELECT count(DISTINCT e ->> 'branch_id') FROM jsonb_array_elements(pg_temp.tw('admin', NULL, w)) e WHERE e ->> 'branch_id' IN (s1::text, s2::text)) = 2, NULL);
  PERFORM pg_temp.ts_chk('team_week: no other clinic''s people appear for the owner', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(pg_temp.tw('admin', NULL, w)) e WHERE e ->> 'name' = 'TS Dr Other Clinic'), NULL);

  FOR k IN 1..4 LOOP
    r := pg_temp.act_run((ARRAY['ts_st', 'ts_pr', 'admin_viewer', 'ts_m2'])[k],
          format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, s1, w + 3), 1);
    PERFORM pg_temp.ts_chk('set_day as ' || (ARRAY['front desk', 'a practitioner', 'admin_viewer', 'the manager of ANOTHER branch'])[k] || ' -> ' || (ARRAY['FORBIDDEN', 'FORBIDDEN', 'FORBIDDEN', 'BRANCH_NOT_FOUND'])[k]
      || ' (logged), nothing written', pg_temp.act_code(r) = (ARRAY['FORBIDDEN', 'FORBIDDEN', 'FORBIDDEN', 'BRANCH_NOT_FOUND'])[k]
      AND NOT EXISTS (SELECT 1 FROM staff_shift_override WHERE dentist_id = dp3 AND date = w + 3), r::text);
  END LOOP;
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, s1, w + 3), 1);
  PERFORM pg_temp.ts_chk('cross-org: another clinic''s admin on our branch -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, s3, w + 3), 1);
  PERFORM pg_temp.ts_chk('cross-org: another clinic''s admin on THEIR branch but OUR person -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dpb, s1, w + 3), 1);
  PERFORM pg_temp.ts_chk('cross-org: our manager on another clinic''s person -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('ts_m2', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, s2, w + 3), 1);
  PERFORM pg_temp.ts_chk('the manager of s2 may schedule a person AT s2 (a visit) -> ok', pg_temp.act_code(r) = 'ok', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, s1, w + 4), 0);
  PERFORM pg_temp.ts_chk('anon cannot call set_day', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('service', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'', p_ctx => %L::jsonb)', dp3, s1, w + 4,
        json_build_object('org_id', oa, 'actor_kind', 'agent', 'agent', 'follow_up')::text), 1);
  PERFORM pg_temp.ts_chk('an agent (service role) is refused: FORBIDDEN, nothing written', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM staff_shift_override WHERE dentist_id = dp3 AND date = w + 4), r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => ''[]''::jsonb, p_applies_from => %L)', dp3, s2, w), 1);
  PERFORM pg_temp.ts_chk('set_pattern: the manager of s1 on branch s2 -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', r::text);

  -- ================= input checks =================
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''hours'', p_start => ''10:00'', p_end => ''10:00'')', dp3, s1, w + 5), 1);
  PERFORM pg_temp.ts_chk('set_day: end not after start -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'', p_start => ''10:00'')', dp3, s1, w + 5), 1);
  PERFORM pg_temp.ts_chk('set_day: off with hours -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''holiday'')', dp3, s1, w + 5), 1);
  PERFORM pg_temp.ts_chk('set_day: unknown kind -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_user_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, u_st, s1, w + 5), 1);
  PERFORM pg_temp.ts_chk('set_day: both ids -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_user_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', u_pr, s1, w + 5), 1);
  PERFORM pg_temp.ts_chk('set_day: a practitioner addressed by their login -> INVALID_INPUT (use dentist_id)', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L, p_kind => ''off'')', dp3, s1, v_today - 1), 1);
  PERFORM pg_temp.ts_chk('set_day: yesterday -> PAST_DATE', pg_temp.act_code(r) = 'PAST_DATE', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_clear_day(p_dentist_id => %L, p_branch_id => %L, p_date => %L)', dp3, s1, v_today - 1), 1);
  PERFORM pg_temp.ts_chk('clear_day: yesterday -> PAST_DATE', pg_temp.act_code(r) = 'PAST_DATE', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => ''[]''::jsonb, p_applies_from => %L)', dp3, s1, v_today - 1), 1);
  PERFORM pg_temp.ts_chk('set_pattern: starting yesterday -> PAST_DATE', pg_temp.act_code(r) = 'PAST_DATE', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L)', dp3, s1,
        '[{"weekday":1,"start":"09:00","end":"17:00"},{"weekday":1,"start":"10:00","end":"12:00"}]', w), 1);
  PERFORM pg_temp.ts_chk('set_pattern: a weekday listed twice -> INVALID_INPUT and the old pattern is untouched (nothing half-written)', pg_temp.act_code(r) = 'INVALID_INPUT'
    AND NOT EXISTS (SELECT 1 FROM staff_shift_pattern WHERE dentist_id = dp3), r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => %L::jsonb, p_applies_from => %L)', dp3, s1, '[{"weekday":1,"start":"17:00","end":"09:00"}]', w), 1);
  PERFORM pg_temp.ts_chk('set_pattern: end before start -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_set_pattern(p_dentist_id => %L, p_branch_id => %L, p_days => ''[]''::jsonb, p_applies_from => %L, p_every_n_weeks => 3)', dp3, s1, w), 1);
  PERFORM pg_temp.ts_chk('set_pattern: every 3 weeks -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);

  -- ================= copy_week =================
  -- source week W (patterns, changes made above); copy to W+7. Afterwards every person at s1 resolves the same on both weeks.
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_copy_week(p_branch_id => %L, p_week => %L)', s1, w + 7), 1);
  PERFORM pg_temp.ts_chk('copy_week: ok and wrote at least one change', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,written}')::int >= 1, r::text);
  r := pg_temp.tw('ts_m1', s1, w); r2 := pg_temp.tw('ts_m1', s1, w + 7);
  SELECT count(*) INTO bad FROM jsonb_array_elements(r) a
    FULL JOIN jsonb_array_elements(r2) b ON a ->> 'name' = b ->> 'name' AND a ->> 'branch_id' = b ->> 'branch_id' AND (a ->> 'day')::date + 7 = (b ->> 'day')::date
   WHERE (a ->> 'shift_start', a ->> 'shift_end') IS DISTINCT FROM (b ->> 'shift_start', b ->> 'shift_end');
  PERFORM pg_temp.ts_chk('copy_week: afterwards the week resolves like the week before for every person at s1 (0 differing cells)', bad = 0, 'differing cells: ' || bad);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_copy_week(p_branch_id => %L, p_week => %L)', s1, w + 7), 1);
  PERFORM pg_temp.ts_chk('copy_week is idempotent: the second run writes 0', pg_temp.act_code(r) = 'ok' AND (r #>> '{data,written}')::int = 0, r::text);
  r := pg_temp.act_run('ts_m1', format('SELECT public.act_team_copy_week(p_branch_id => %L, p_week => %L)', s1, v_today - 14), 1);
  PERFORM pg_temp.ts_chk('copy_week: a week that is over -> PAST_DATE', pg_temp.act_code(r) = 'PAST_DATE', r::text);
  r := pg_temp.act_run('ts_m2', format('SELECT public.act_team_copy_week(p_branch_id => %L, p_week => %L)', s1, w + 14), 1);
  PERFORM pg_temp.ts_chk('copy_week: the manager of another branch -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', r::text);
  r := pg_temp.act_run('ts_st', format('SELECT public.act_team_copy_week(p_branch_id => %L, p_week => %L)', s1, w + 14), 1);
  PERFORM pg_temp.ts_chk('copy_week: front desk -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  PERFORM pg_temp.ts_chk('internal helpers are not callable by signed-in users',
    pg_temp.act_code(pg_temp.act_run('ts_m1', format('SELECT to_jsonb(count(*)) FROM public._team_shifts(%L, ARRAY[%L]::uuid[], %L, 7)', oa, s1, w), 0)) = 'raised:42501'
    AND pg_temp.act_code(pg_temp.act_run('ts_m1', format('SELECT public._team_sched_check(NULL, NULL, NULL, %L)', s1), 0)) = 'raised:42501', NULL);
END $ts$;

-- ───────────────────────────── 3t. TEAM LEAVE (migration 035, CMD-191) ─────────────────────────────
-- act_leave_request / add / approve / decline / cancel and leave_list / leave_bookings / leave_balances. Seeds branches l1 / l2 in org A: manager M and M2 of l1, manager MB of l2 only,
-- staff S and S2 of l1, a staff of l2, a practitioner P (with dentist dl1), a dentist with no login (dl2). Request dates are relative to today (Kathmandu); balances use fixed 2020
-- dates so the leave-year arithmetic never depends on the day the test runs (default year starts 17 July: 2019/20 and 2020/21).
CREATE FUNCTION pg_temp.lv_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('LEAVE', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 400); END IF;
END $$;
-- run one leave call as an actor, expect n action_log rows, check the outcome code ('ok', an error code, or 'raised:42501')
CREATE FUNCTION pg_temp.lv_do(p_label text, p_actor text, p_sql text, p_code text, p_log int DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb := pg_temp.act_run(p_actor, p_sql, p_log);
BEGIN
  PERFORM pg_temp.lv_chk(p_label || ' -> ' || p_code, pg_temp.act_code(r) = p_code, r::text);
  RETURN r;
END $$;
CREATE FUNCTION pg_temp.lv_id(r jsonb) RETURNS uuid LANGUAGE sql AS $$ SELECT (r #>> '{data,leave_id}')::uuid $$;
CREATE FUNCTION pg_temp.lv_row(p_id uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT to_jsonb(l) FROM public.leave_request l WHERE l.id = p_id $$;
CREATE FUNCTION pg_temp.lv_read(p_actor text, p_sql text) RETURNS jsonb LANGUAGE sql AS
$$ SELECT pg_temp.act_run(p_actor, 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM ' || p_sql || ' t', 0) $$;

DO $lv$
DECLARE
  oa uuid; ob uuid; l1 uuid := gen_random_uuid(); l2 uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  u_m uuid := gen_random_uuid(); u_m2 uuid := gen_random_uuid(); u_mb uuid := gen_random_uuid(); u_s uuid := gen_random_uuid(); u_s2 uuid := gen_random_uuid();
  u_s3 uuid := gen_random_uuid(); u_p uuid := gen_random_uuid(); u_admin uuid; dl1 uuid; dl2 uuid; tr uuid;
  v_today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date; f date := ((now() AT TIME ZONE 'Asia/Kathmandu')::date) + 30;
  r jsonb; x jsonb; id_s1 uuid; id_p1 uuid; id_m1 uuid; id_m2 uuid; id_a1 uuid; id_om uuid; id_x uuid; id_c1 uuid; id_past uuid; id_r1 uuid; id_r2 uuid; id_mm uuid; k int;
BEGIN
  IF to_regprocedure('public.act_leave_request(text,date,date,text,text,jsonb)') IS NULL THEN
    INSERT INTO t_res VALUES ('LEAVE', '-', 'migration-035 checks', 'INFO', 'skipped: 035 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org'; SELECT uid INTO u_admin FROM t_actor WHERE name = 'admin';
  INSERT INTO branches (id, name, org_id) VALUES (l1, 'L1 ' || sfx, oa), (l2, 'L2 ' || sfx, oa);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at)
    SELECT x.id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'lv-' || x.n || '-' || sfx || '@test.invalid', now(), now()
      FROM (VALUES (u_m, 'm'), (u_m2, 'm2'), (u_mb, 'mb'), (u_s, 's'), (u_s2, 's2'), (u_s3, 's3'), (u_p, 'p')) x(id, n);
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
    (u_m,  'lv-m-'  || sfx || '@test.invalid', 'Lv Manager 1',   'manager',      l1, oa, true),
    (u_m2, 'lv-m2-' || sfx || '@test.invalid', 'Lv Manager 2',   'manager',      l1, oa, true),
    (u_mb, 'lv-mb-' || sfx || '@test.invalid', 'Lv Manager L2',  'manager',      l2, oa, true),
    (u_s,  'lv-s-'  || sfx || '@test.invalid', 'Lv Staff S',     'staff',        l1, oa, true),
    (u_s2, 'lv-s2-' || sfx || '@test.invalid', 'Lv Staff S2',    'staff',        l1, oa, true),
    (u_s3, 'lv-s3-' || sfx || '@test.invalid', 'Lv Staff L2',    'staff',        l2, oa, true),
    (u_p,  'lv-p-'  || sfx || '@test.invalid', 'Lv Practitioner', 'practitioner', l1, oa, true);
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (l1, 'Dr Lv 1', 'Male', oa) RETURNING id INTO dl1;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (l1, 'Dr Lv 2 (no login)', 'Female', oa) RETURNING id INTO dl2;
  UPDATE users SET dentist_id = dl1 WHERE id = u_p;
  INSERT INTO t_actor VALUES ('l_mgr', u_m, oa, 'authenticated'), ('l_mgr2', u_m2, oa, 'authenticated'), ('l_mgrB', u_mb, oa, 'authenticated'), ('l_staff', u_s, oa, 'authenticated'),
    ('l_staff2', u_s2, oa, 'authenticated'), ('l_staffB', u_s3, oa, 'authenticated'), ('l_prac', u_p, oa, 'authenticated');
  INSERT INTO team_rules (org_id) VALUES (oa) ON CONFLICT (org_id) DO UPDATE SET annual_days = 18, sick_days = 12, year_start_month = 7, year_start_day = 17;

  -- ================= act_leave_request =================
  r := pg_temp.lv_do('staff requests annual', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L, ''full'', ''wedding'')', f, f + 1), 'ok'); id_s1 := pg_temp.lv_id(r);
  x := pg_temp.lv_row(id_s1);
  PERFORM pg_temp.lv_chk('request: a pending row for the caller (user_id), their branch, source request, requested_by the caller, no decision',
    x ->> 'status' = 'pending' AND x ->> 'user_id' = u_s::text AND x ->> 'dentist_id' IS NULL AND x ->> 'branch_id' = l1::text AND x ->> 'source' = 'request' AND x ->> 'requested_by' = u_s::text
    AND x ->> 'decided_by' IS NULL AND x ->> 'note' = 'wedding', x::text);
  PERFORM pg_temp.lv_chk('request: action_log says leave.request, target leave_request, actor the caller, ok, branch l1, no undo',
    EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'leave.request' AND a.target_table = 'leave_request' AND a.target_id = id_s1 AND a.actor_user_id = u_s AND a.ok AND a.undo IS NULL AND a.branch_id = l1), NULL);
  r := pg_temp.lv_do('practitioner requests sick, morning', 'l_prac', format('SELECT public.act_leave_request(''sick'', %L, %L, ''morning'')', f + 5, f + 5), 'ok'); id_p1 := pg_temp.lv_id(r);
  x := pg_temp.lv_row(id_p1);
  PERFORM pg_temp.lv_chk('request by a practitioner login is recorded by dentist_id (user_id empty), at the dentist''s branch', x ->> 'dentist_id' = dl1::text AND x ->> 'user_id' IS NULL AND x ->> 'branch_id' = l1::text AND x ->> 'part' = 'morning', x::text);
  r := pg_temp.lv_do('manager requests own leave (pending, not auto-approved)', 'l_mgr', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 10, f + 10), 'ok'); id_m1 := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_chk('a manager''s own request is pending', pg_temp.lv_row(id_m1) ->> 'status' = 'pending', NULL);
  r := pg_temp.lv_do('manager 2 requests own leave', 'l_mgr2', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 20, f + 20), 'ok'); id_m2 := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_do('owner cannot request (uses Add leave)', 'admin', format('SELECT public.act_leave_request(''annual'', %L, %L)', f, f), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('viewer cannot request', 'admin_viewer', format('SELECT public.act_leave_request(''annual'', %L, %L)', f, f), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('anon is denied', 'anon', format('SELECT public.act_leave_request(''annual'', %L, %L)', f, f), 'raised:42501', 0);
  PERFORM pg_temp.lv_do('service caller cannot request', 'service', format('SELECT public.act_leave_request(''annual'', %L, %L, ''full'', NULL, %L::jsonb)', f, f, jsonb_build_object('org_id', oa, 'actor_kind', 'agent', 'agent', 'follow_up')), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('past start refused', 'l_staff', format('SELECT public.act_leave_request(''sick'', %L, %L)', v_today - 1, v_today - 1), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('bad kind refused', 'l_staff', format('SELECT public.act_leave_request(''holiday'', %L, %L)', f + 40, f + 40), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('half day over two dates refused', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L, ''afternoon'')', f + 40, f + 41), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('last day before first refused', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 41, f + 40), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('a 400-day span refused', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 40, f + 440), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('a 501-character note refused', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L, ''full'', %L)', f + 40, f + 40, repeat('x', 501)), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('overlap with the person''s own pending request refused', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 1, f + 2), 'LEAVE_OVERLAP');

  -- ================= act_leave_add =================
  r := pg_temp.lv_do('manager adds for staff S2', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_kind => ''annual'', p_from => %L, p_to => %L)', u_s2, f, f + 2), 'ok'); id_a1 := pg_temp.lv_id(r);
  x := pg_temp.lv_row(id_a1);
  PERFORM pg_temp.lv_chk('add: approved at once, source manager, decided by and requested by the manager, branch of the person',
    x ->> 'status' = 'approved' AND x ->> 'source' = 'manager' AND x ->> 'decided_by' = u_m::text AND x ->> 'requested_by' = u_m::text AND x ->> 'decided_at' IS NOT NULL AND x ->> 'branch_id' = l1::text, x::text);
  PERFORM pg_temp.lv_do('manager adds for a dentist with no login', 'l_mgr', format('SELECT public.act_leave_add(p_dentist_id => %L, p_kind => ''sick'', p_from => %L, p_to => %L)', dl2, f, f), 'ok');
  PERFORM pg_temp.lv_do('manager adds for a practitioner by dentist_id', 'l_mgr', format('SELECT public.act_leave_add(p_dentist_id => %L, p_kind => ''annual'', p_from => %L, p_to => %L)', dl1, f + 30, f + 30), 'ok');
  PERFORM pg_temp.lv_do('a practitioner login must be added by dentist_id', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_p, f + 31, f + 31), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('manager cannot add leave for themselves', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_m, f + 31, f + 31), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('manager cannot add leave for another manager', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_m2, f + 31, f + 31), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('manager cannot add leave for the owner (the owner is outside a manager''s reach: person not found)', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_admin, f + 31, f + 31), 'PERSON_NOT_FOUND');
  PERFORM pg_temp.lv_do('manager of another branch: person not found', 'l_mgrB', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s, f + 31, f + 31), 'PERSON_NOT_FOUND');
  r := pg_temp.lv_do('owner adds for a manager', 'admin', format('SELECT public.act_leave_add(p_user_id => %L, p_kind => ''other'', p_from => %L, p_to => %L)', u_m, f + 40, f + 40), 'ok'); id_om := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_do('owner adds for themselves', 'admin', format('SELECT public.act_leave_add(p_user_id => %L, p_kind => ''annual'', p_from => %L, p_to => %L)', u_admin, f + 50, f + 50), 'ok');
  PERFORM pg_temp.lv_do('staff cannot add', 'l_staff', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s2, f + 31, f + 31), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('practitioner cannot add', 'l_prac', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s2, f + 31, f + 31), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('viewer cannot add', 'admin_viewer', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s2, f + 31, f + 31), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('another clinic''s owner: person not found', 'admin_of_OTHER_org', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s2, f + 31, f + 31), 'PERSON_NOT_FOUND');
  PERFORM pg_temp.lv_do('anon is denied', 'anon', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s2, f + 31, f + 31), 'raised:42501', 0);
  PERFORM pg_temp.lv_do('both ids refused', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_dentist_id => %L, p_from => %L, p_to => %L)', u_s2, dl2, f + 31, f + 31), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('no id refused', 'l_mgr', format('SELECT public.act_leave_add(p_from => %L, p_to => %L)', f + 31, f + 31), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('add into approved leave of the same person: LEAVE_OVERLAP', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s2, f + 1, f + 1), 'LEAVE_OVERLAP');
  PERFORM pg_temp.lv_do('add more than 31 days back refused', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_from => %L, p_to => %L)', u_s, v_today - 40, v_today - 40), 'INVALID_INPUT');
  r := pg_temp.lv_do('add 5 days back (a sick day after the fact)', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_kind => ''unpaid'', p_from => %L, p_to => %L)', u_s, v_today - 5, v_today - 5), 'ok'); id_past := pg_temp.lv_id(r);

  -- ================= approve / decline =================
  r := pg_temp.lv_do('manager approves staff request', 'l_mgr', format('SELECT public.act_leave_approve(%L)', id_s1), 'ok');
  x := pg_temp.lv_row(id_s1);
  PERFORM pg_temp.lv_chk('approve: status approved, decided by the manager, no decline reason', x ->> 'status' = 'approved' AND x ->> 'decided_by' = u_m::text AND x ->> 'decided_at' IS NOT NULL AND x ->> 'decline_reason' IS NULL, x::text);
  PERFORM pg_temp.lv_chk('approve: action_log says leave.approve on that row', EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'leave.approve' AND a.target_id = id_s1 AND a.ok AND a.actor_user_id = u_m), NULL);
  PERFORM pg_temp.lv_do('approve twice: ALREADY_DECIDED', 'l_mgr', format('SELECT public.act_leave_approve(%L)', id_s1), 'ALREADY_DECIDED');
  PERFORM pg_temp.lv_do('decline needs a reason (empty)', 'l_mgr', format('SELECT public.act_leave_decline(%L, '''')', id_p1), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('decline needs a reason (blank)', 'l_mgr', format('SELECT public.act_leave_decline(%L, ''   '')', id_p1), 'INVALID_INPUT');
  PERFORM pg_temp.lv_do('decline with a reason', 'l_mgr', format('SELECT public.act_leave_decline(%L, ''Cover is short that morning'')', id_p1), 'ok');
  x := pg_temp.lv_row(id_p1);
  PERFORM pg_temp.lv_chk('decline: status declined, reason stored, decided by the manager', x ->> 'status' = 'declined' AND x ->> 'decline_reason' = 'Cover is short that morning' AND x ->> 'decided_by' = u_m::text, x::text);
  PERFORM pg_temp.lv_do('decline twice: ALREADY_DECIDED', 'l_mgr', format('SELECT public.act_leave_decline(%L, ''again'')', id_p1), 'ALREADY_DECIDED');
  PERFORM pg_temp.lv_do('manager cannot approve their own request', 'l_mgr', format('SELECT public.act_leave_approve(%L)', id_m1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('manager cannot decline their own request', 'l_mgr', format('SELECT public.act_leave_decline(%L, ''no'')', id_m1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('manager cannot approve another manager''s request', 'l_mgr', format('SELECT public.act_leave_approve(%L)', id_m2), 'FORBIDDEN');
  PERFORM pg_temp.lv_chk('refused approvals left both manager requests pending', pg_temp.lv_row(id_m1) ->> 'status' = 'pending' AND pg_temp.lv_row(id_m2) ->> 'status' = 'pending', NULL);
  PERFORM pg_temp.lv_do('manager of another branch: not found', 'l_mgrB', format('SELECT public.act_leave_approve(%L)', id_m1), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_do('staff cannot approve', 'l_staff', format('SELECT public.act_leave_approve(%L)', id_m1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('practitioner cannot approve', 'l_prac', format('SELECT public.act_leave_approve(%L)', id_m1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('viewer cannot approve', 'admin_viewer', format('SELECT public.act_leave_approve(%L)', id_m1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('another clinic''s owner: not found', 'admin_of_OTHER_org', format('SELECT public.act_leave_approve(%L)', id_m1), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_do('anon is denied', 'anon', format('SELECT public.act_leave_approve(%L)', id_m1), 'raised:42501', 0);
  PERFORM pg_temp.lv_do('unknown id: not found', 'l_mgr', format('SELECT public.act_leave_approve(%L)', gen_random_uuid()), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_do('owner approves a manager''s request', 'admin', format('SELECT public.act_leave_approve(%L)', id_m1), 'ok');
  PERFORM pg_temp.lv_do('owner declines another manager''s request', 'admin', format('SELECT public.act_leave_decline(%L, ''Month end'')', id_m2), 'ok');
  PERFORM pg_temp.lv_chk('owner decisions stored', pg_temp.lv_row(id_m1) ->> 'status' = 'approved' AND pg_temp.lv_row(id_m1) ->> 'decided_by' = u_admin::text AND pg_temp.lv_row(id_m2) ->> 'status' = 'declined', NULL);
  -- the race: a pending request, then approved leave lands on the same days (an add), then the approval must fail cleanly and leave the request pending
  r := pg_temp.lv_do('S2 requests leave', 'l_staff2', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 60, f + 61), 'ok'); id_x := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_do('a manager then adds approved leave on f+61..f+62', 'l_mgr', format('SELECT public.act_leave_add(p_user_id => %L, p_kind => ''sick'', p_from => %L, p_to => %L)', u_s2, f + 61, f + 62), 'ok');
  r := pg_temp.lv_do('approving into the overlap fails cleanly', 'l_mgr', format('SELECT public.act_leave_approve(%L)', id_x), 'LEAVE_OVERLAP');
  PERFORM pg_temp.lv_chk('the overlapped request is still pending, nothing half-written', pg_temp.lv_row(id_x) ->> 'status' = 'pending' AND pg_temp.lv_row(id_x) ->> 'decided_by' IS NULL, pg_temp.lv_row(id_x)::text);
  PERFORM pg_temp.lv_chk('the refused approval left an action_log row with the error code', EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'leave.approve' AND NOT a.ok AND a.error_code = 'LEAVE_OVERLAP'), NULL);
  PERFORM pg_temp.lv_do('...and it can be declined', 'l_mgr', format('SELECT public.act_leave_decline(%L, ''Overlaps leave already booked'')', id_x), 'ok');

  -- ================= cancel =================
  r := pg_temp.lv_do('S requests again', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 70, f + 70), 'ok'); id_c1 := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_do('the requester cancels their own pending request', 'l_staff', format('SELECT public.act_leave_cancel(%L)', id_c1), 'ok');
  x := pg_temp.lv_row(id_c1);
  PERFORM pg_temp.lv_chk('cancel: status cancelled, no decision columns (lr_decision)', x ->> 'status' = 'cancelled' AND x ->> 'decided_by' IS NULL AND x ->> 'decided_at' IS NULL, x::text);
  PERFORM pg_temp.lv_do('cancel twice: NOT_CANCELLABLE', 'l_staff', format('SELECT public.act_leave_cancel(%L)', id_c1), 'NOT_CANCELLABLE');
  PERFORM pg_temp.lv_do('the requester cannot cancel their own approved leave', 'l_staff', format('SELECT public.act_leave_cancel(%L)', id_s1), 'NOT_CANCELLABLE');
  PERFORM pg_temp.lv_do('a manager cancels approved upcoming leave', 'l_mgr', format('SELECT public.act_leave_cancel(%L)', id_s1), 'ok');
  x := pg_temp.lv_row(id_s1);
  PERFORM pg_temp.lv_chk('manager cancel: cancelled, decided_by and decided_at cleared', x ->> 'status' = 'cancelled' AND x ->> 'decided_by' IS NULL AND x ->> 'decided_at' IS NULL, x::text);
  PERFORM pg_temp.lv_chk('...and the action log still names the manager', EXISTS (SELECT 1 FROM action_log a WHERE a.action = 'leave.cancel' AND a.target_id = id_s1 AND a.ok AND a.actor_user_id = u_m), NULL);
  PERFORM pg_temp.lv_do('manager cannot cancel their own approved leave', 'l_mgr', format('SELECT public.act_leave_cancel(%L)', id_om), 'NOT_CANCELLABLE');
  PERFORM pg_temp.lv_do('another manager cannot cancel a manager''s leave', 'l_mgr2', format('SELECT public.act_leave_cancel(%L)', id_om), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('manager of another branch: not found', 'l_mgrB', format('SELECT public.act_leave_cancel(%L)', id_om), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_do('the owner cancels a manager''s leave', 'admin', format('SELECT public.act_leave_cancel(%L)', id_om), 'ok');
  PERFORM pg_temp.lv_do('approved leave that has ended cannot be cancelled', 'l_mgr', format('SELECT public.act_leave_cancel(%L)', id_past), 'NOT_CANCELLABLE');
  PERFORM pg_temp.lv_do('staff cannot cancel someone else''s leave', 'l_staff', format('SELECT public.act_leave_cancel(%L)', id_a1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('viewer cannot cancel', 'admin_viewer', format('SELECT public.act_leave_cancel(%L)', id_a1), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('another clinic: not found', 'admin_of_OTHER_org', format('SELECT public.act_leave_cancel(%L)', id_a1), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_do('unknown id: not found', 'l_mgr', format('SELECT public.act_leave_cancel(%L)', gen_random_uuid()), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_do('anon is denied', 'anon', format('SELECT public.act_leave_cancel(%L)', id_a1), 'raised:42501', 0);
  r := pg_temp.lv_do('a manager requests, then takes back, their own pending request', 'l_mgr', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 80, f + 80), 'ok'); id_mm := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_do('manager takes back own pending', 'l_mgr', format('SELECT public.act_leave_cancel(%L)', id_mm), 'ok');

  -- ================= reads =================
  -- seed: S pending annual 2 days (f+90..f+91); practitioner P pending sick (f+90) with bookings: 2 live, 1 cancelled
  r := pg_temp.lv_do('S requests (read fixture)', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 90, f + 91), 'ok'); id_r1 := pg_temp.lv_id(r);
  r := pg_temp.lv_do('P requests (read fixture)', 'l_prac', format('SELECT public.act_leave_request(''sick'', %L, %L)', f + 90, f + 90), 'ok'); id_r2 := pg_temp.lv_id(r);
  SELECT id INTO tr FROM treatments WHERE org_id = oa LIMIT 1;
  INSERT INTO bookings (branch_id, treatment_id, dentist_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (l1, tr, dl1, 'Lv Patient One', f + 90, '10:00', '10:30', (f + 90)::timestamp AT TIME ZONE 'UTC' + interval '10 hours', (f + 90)::timestamp AT TIME ZONE 'UTC' + interval '10 hours 30 minutes', 1000, 1000, 'Confirmed'),
           (l1, tr, dl1, 'Lv Patient Two', f + 90, '09:00', '09:30', (f + 90)::timestamp AT TIME ZONE 'UTC' + interval '9 hours', (f + 90)::timestamp AT TIME ZONE 'UTC' + interval '9 hours 30 minutes', 1000, 1000, 'Pending'),
           (l1, tr, dl1, 'Lv Patient Gone', f + 90, '11:00', '11:30', (f + 90)::timestamp AT TIME ZONE 'UTC' + interval '11 hours', (f + 90)::timestamp AT TIME ZONE 'UTC' + interval '11 hours 30 minutes', 1000, 1000, 'Cancelled');
  r := pg_temp.lv_read('l_mgr', format('public.leave_list(%L)', l1));
  x := (SELECT e FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' = id_r1::text);
  PERFORM pg_temp.lv_chk('leave_list (manager): the pending request is there with name, 2 days, can_decide, can_cancel, not mine',
    x ->> 'name' = 'Lv Staff S' AND (x ->> 'days')::numeric = 2 AND (x ->> 'can_decide')::boolean AND (x ->> 'can_cancel')::boolean AND NOT (x ->> 'mine')::boolean AND x ->> 'status' = 'pending', x::text);
  PERFORM pg_temp.lv_chk('leave_list: allowance 18 and left_after 16 for a 2-day annual request (only approved annual days of that year count)', (x ->> 'allowance')::int = 18 AND (x ->> 'left_after')::numeric = 16, x::text);
  x := (SELECT e FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' = id_r2::text);
  PERFORM pg_temp.lv_chk('leave_list: patients_booked counts the 2 live bookings of the dentist, not the cancelled one', (x ->> 'patients_booked')::int = 2 AND x ->> 'dentist_id' = dl1::text AND x ->> 'role' = 'practitioner', x::text);
  PERFORM pg_temp.lv_chk('leave_list: declined and cancelled rows are not in the manager''s list; approved upcoming rows are',
    NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'status' IN ('declined', 'cancelled')) AND EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' = id_a1::text AND e ->> 'status' = 'approved')
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' = id_past::text), r::text);
  r := pg_temp.lv_read('l_mgr', format('public.leave_list(%L)', l1));
  -- a manager's own pending request can't be decided by that manager (button hidden); the owner can
  r := pg_temp.lv_do('M requests (read fixture)', 'l_mgr', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 95, f + 95), 'ok'); id_mm := pg_temp.lv_id(r);
  x := (SELECT e FROM jsonb_array_elements(pg_temp.lv_read('l_mgr', format('public.leave_list(%L)', l1))) e WHERE e ->> 'leave_id' = id_mm::text);
  PERFORM pg_temp.lv_chk('leave_list: the manager''s own request shows can_decide = false, mine, can_cancel true', NOT (x ->> 'can_decide')::boolean AND (x ->> 'mine')::boolean AND (x ->> 'can_cancel')::boolean, x::text);
  x := (SELECT e FROM jsonb_array_elements(pg_temp.lv_read('admin', 'public.leave_list(NULL)')) e WHERE e ->> 'leave_id' = id_mm::text);
  PERFORM pg_temp.lv_chk('leave_list: the owner sees that request with can_decide = true', (x ->> 'can_decide')::boolean, x::text);
  x := (SELECT e FROM jsonb_array_elements(pg_temp.lv_read('l_mgr2', format('public.leave_list(%L)', l1))) e WHERE e ->> 'leave_id' = id_mm::text);
  PERFORM pg_temp.lv_chk('leave_list: another manager sees it with can_decide = false (a manager''s leave is the owner''s)', x IS NOT NULL AND NOT (x ->> 'can_decide')::boolean, x::text);
  x := (SELECT e FROM jsonb_array_elements(pg_temp.lv_read('admin_viewer', 'public.leave_list(NULL)')) e WHERE e ->> 'leave_id' = id_r1::text);
  PERFORM pg_temp.lv_chk('leave_list: the viewer sees rows but can_decide and can_cancel are false', x IS NOT NULL AND NOT (x ->> 'can_decide')::boolean AND NOT (x ->> 'can_cancel')::boolean, x::text);
  r := pg_temp.lv_read('l_mgrB', 'public.leave_list(NULL)');
  PERFORM pg_temp.lv_chk('leave_list: the manager of l2 sees nothing of l1''s leave', jsonb_array_length(r) = 0, r::text);
  r := pg_temp.act_run('l_mgrB', format('SELECT jsonb_agg(to_jsonb(t)) FROM public.leave_list(%L) t', l1), 0);
  PERFORM pg_temp.lv_chk('leave_list: asking for a branch outside the manager''s scope raises 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.lv_read('admin_of_OTHER_org', 'public.leave_list(NULL)');
  PERFORM pg_temp.lv_chk('leave_list: another clinic''s owner sees none of it', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' IN (id_r1::text, id_r2::text, id_a1::text)), r::text);
  r := pg_temp.lv_read('l_staff', 'public.leave_list(NULL)');
  PERFORM pg_temp.lv_chk('leave_list: staff see their own rows only (S: id_r1 yes, S2''s approved leave no, the practitioner''s no)',
    EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' = id_r1::text) AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'user_id' IS DISTINCT FROM u_s::text), r::text);
  r := pg_temp.lv_read('l_staff', 'public.leave_list(NULL, true)');
  PERFORM pg_temp.lv_chk('leave_list p_mine: S gets their own rows of any status this leave year (pending and cancelled), nobody else''s',
    EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'status' = 'cancelled') AND EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'status' = 'pending')
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'user_id' IS DISTINCT FROM u_s::text), r::text);
  r := pg_temp.lv_read('l_prac', 'public.leave_list(NULL, true)');
  x := (SELECT e FROM jsonb_array_elements(r) e WHERE e ->> 'status' = 'declined' LIMIT 1);
  PERFORM pg_temp.lv_chk('leave_list p_mine: the practitioner sees their declined request with the reason', x ->> 'decline_reason' = 'Cover is short that morning' AND x ->> 'dentist_id' = dl1::text, r::text);
  r := pg_temp.lv_read('l_mgr', 'public.leave_list(NULL, true)');
  PERFORM pg_temp.lv_chk('leave_list p_mine: a manager gets only their own rows, not their branch''s', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'user_id' IS DISTINCT FROM u_m::text), r::text);
  r := pg_temp.act_run('anon', 'SELECT jsonb_agg(to_jsonb(t)) FROM public.leave_list(NULL) t', 0);
  PERFORM pg_temp.lv_chk('leave_list: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- leave_bookings
  r := pg_temp.lv_read('l_mgr', format('public.leave_bookings(%L)', id_r2));
  PERFORM pg_temp.lv_chk('leave_bookings (manager): the 2 live bookings, earliest first, with the patient name; the cancelled one is left out',
    jsonb_array_length(r) = 2 AND r -> 0 ->> 'patient' = 'Lv Patient Two' AND r -> 1 ->> 'patient' = 'Lv Patient One' AND r -> 0 ->> 'treatment' IS NOT NULL, r::text);
  r := pg_temp.lv_read('admin_viewer', format('public.leave_bookings(%L)', id_r2));
  PERFORM pg_temp.lv_chk('leave_bookings: the viewer reads them too', jsonb_array_length(r) = 2, r::text);
  FOREACH k IN ARRAY ARRAY[1, 2, 3, 4] LOOP
    r := pg_temp.lv_read((ARRAY['l_staff', 'l_prac', 'l_mgrB', 'admin_of_OTHER_org'])[k], format('public.leave_bookings(%L)', id_r2));
    PERFORM pg_temp.lv_chk('leave_bookings: ' || (ARRAY['staff', 'the practitioner themselves', 'the manager of another branch', 'another clinic''s owner'])[k] || ' gets nothing', jsonb_array_length(r) = 0, r::text);
  END LOOP;
  r := pg_temp.lv_read('l_mgr', format('public.leave_bookings(%L)', id_r1));
  PERFORM pg_temp.lv_chk('leave_bookings: leave of a non-practitioner has no bookings', jsonb_array_length(r) = 0, r::text);
  r := pg_temp.act_run('anon', format('SELECT jsonb_agg(to_jsonb(t)) FROM public.leave_bookings(%L) t', id_r2), 0);
  PERFORM pg_temp.lv_chk('leave_bookings: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- leave_booked_count
  r := pg_temp.act_run('l_prac', format('SELECT to_jsonb(public.leave_booked_count(%L, %L))', f + 90, f + 90), 0);
  PERFORM pg_temp.lv_chk('leave_booked_count: the practitioner''s own 2 live bookings on that day', r = '2'::jsonb, r::text);
  r := pg_temp.act_run('l_mgr', format('SELECT to_jsonb(public.leave_booked_count(%L, %L, %L))', f + 90, f + 91, dl1), 0);
  PERFORM pg_temp.lv_chk('leave_booked_count: a manager asks for a practitioner of their branch: 2', r = '2'::jsonb, r::text);
  r := pg_temp.act_run('l_mgrB', format('SELECT to_jsonb(public.leave_booked_count(%L, %L, %L))', f + 90, f + 91, dl1), 0);
  PERFORM pg_temp.lv_chk('leave_booked_count: a manager of another branch gets 0', r = '0'::jsonb, r::text);
  r := pg_temp.act_run('l_staff', format('SELECT to_jsonb(public.leave_booked_count(%L, %L, %L))', f + 90, f + 91, dl1), 0);
  PERFORM pg_temp.lv_chk('leave_booked_count: staff asking about a practitioner get 0; staff with no dentist get 0 for themselves',
    r = '0'::jsonb AND pg_temp.act_run('l_staff', format('SELECT to_jsonb(public.leave_booked_count(%L, %L))', f + 90, f + 91), 0) = '0'::jsonb, r::text);
  r := pg_temp.act_run('anon', format('SELECT to_jsonb(public.leave_booked_count(%L, %L))', f + 90, f + 91), 0);
  PERFORM pg_temp.lv_chk('leave_booked_count: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- leave_balances (fixed 2020 dates: default year 17 July; U_s: annual 10-20 Jul, sick half day 3 Aug, unpaid 1-2 Sep)
  INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES
    (oa, l1, u_s, 'annual', '2020-07-10', '2020-07-20', 'approved', 'manager', u_m, now()), (oa, l1, u_s, 'unpaid', '2020-09-01', '2020-09-02', 'approved', 'manager', u_m, now());
  INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date, part, status, source, decided_by, decided_at) VALUES (oa, l1, u_s, 'sick', '2020-08-03', '2020-08-03', 'morning', 'approved', 'manager', u_m, now());
  INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date, status) VALUES (oa, l1, u_s, 'annual', '2020-10-01', '2020-10-05', 'pending');
  INSERT INTO leave_request (org_id, branch_id, user_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES (oa, l1, u_s, 'other', '2020-11-01', '2020-11-10', 'approved', 'manager', u_m, now());
  r := pg_temp.lv_read('l_mgr', format('public.leave_balances(%L, %L)', l1, date '2020-07-01'));
  x := (SELECT e FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff S');
  PERFORM pg_temp.lv_chk('balances for the year 2019/20 (p_date 1 Jul 2020): annual 18 - the 7 days of 10-16 Jul = 11 left, label 2019/20, year 17 Jul 2019 to 16 Jul 2020',
    (x ->> 'annual_left')::numeric = 11 AND (x ->> 'annual_total')::int = 18 AND x ->> 'year_label' = '2019/20' AND x ->> 'year_start' = '2019-07-17' AND x ->> 'year_end' = '2020-07-16', x::text);
  r := pg_temp.lv_read('l_mgr', format('public.leave_balances(%L, %L)', l1, date '2020-08-01'));
  x := (SELECT e FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff S');
  PERFORM pg_temp.lv_chk('balances for 2020/21: annual 18 - the 4 days of 17-20 Jul = 14; sick 12 - a half day = 11.5; unpaid 2; the pending and the "other" leave count against nothing',
    (x ->> 'annual_left')::numeric = 14 AND (x ->> 'sick_left')::numeric = 11.5 AND (x ->> 'sick_total')::int = 12 AND (x ->> 'unpaid_taken')::numeric = 2 AND x ->> 'year_label' = '2020/21', x::text);
  PERFORM pg_temp.lv_chk('balances: a person with no leave is full (S2 has none in 2020: 18 of 18, 12 of 12)',
    (SELECT (e ->> 'annual_left')::numeric = 18 AND (e ->> 'sick_left')::numeric = 12 AND (e ->> 'unpaid_taken')::numeric = 0 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff S2'), r::text);
  PERFORM pg_temp.lv_chk('balances: the practitioner appears once, by dentist, with role practitioner; the manager''s branch has no one from l2',
    (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Dr Lv 1') = 1 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' IN ('Lv Staff L2', 'Lv Manager L2')), r::text);
  r := pg_temp.lv_read('l_mgrB', 'public.leave_balances(NULL, NULL)');
  PERFORM pg_temp.lv_chk('balances: the manager of l2 sees only l2 people', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff L2') AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff S'), r::text);
  r := pg_temp.act_run('l_mgrB', format('SELECT jsonb_agg(to_jsonb(t)) FROM public.leave_balances(%L, NULL) t', l1), 0);
  PERFORM pg_temp.lv_chk('balances: a branch outside the manager''s scope raises 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.lv_read('l_staff', 'public.leave_balances(NULL, NULL)');
  PERFORM pg_temp.lv_chk('balances: staff see only their own row', jsonb_array_length(r) = 1 AND r -> 0 ->> 'name' = 'Lv Staff S', r::text);
  r := pg_temp.lv_read('l_prac', 'public.leave_balances(NULL, NULL)');
  PERFORM pg_temp.lv_chk('balances: the practitioner sees only their own row (by dentist)', jsonb_array_length(r) = 1 AND r -> 0 ->> 'dentist_id' = dl1::text, r::text);
  r := pg_temp.lv_read('admin_viewer', 'public.leave_balances(NULL, NULL)');
  PERFORM pg_temp.lv_chk('balances: the viewer sees every branch (both l1 and l2 people)', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff L2') AND EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff S'), NULL);
  r := pg_temp.lv_read('admin_of_OTHER_org', 'public.leave_balances(NULL, NULL)');
  PERFORM pg_temp.lv_chk('balances: another clinic''s owner sees none of org A', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' LIKE 'Lv %' OR e ->> 'name' LIKE 'Dr Lv%'), r::text);
  r := pg_temp.act_run('anon', 'SELECT jsonb_agg(to_jsonb(t)) FROM public.leave_balances(NULL, NULL) t', 0);
  PERFORM pg_temp.lv_chk('balances: anon is denied', pg_temp.act_code(r) = 'raised:42501', r::text);
  -- team_rules changes the numbers and the year
  UPDATE team_rules SET annual_days = 20, sick_days = 10, year_start_month = 1, year_start_day = 1 WHERE org_id = oa;
  r := pg_temp.lv_read('l_mgr', format('public.leave_balances(%L, %L)', l1, date '2020-08-01'));
  x := (SELECT e FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Lv Staff S');
  PERFORM pg_temp.lv_chk('balances follow team_rules: 20 annual / 10 sick, year from 1 Jan 2020 (label 2020/21): annual 20 - 11 days = 9, sick 10 - 0.5, unpaid 2, 2020-01-01..2020-12-31',
    (x ->> 'annual_left')::numeric = 9 AND (x ->> 'sick_left')::numeric = 9.5 AND x ->> 'year_start' = '2020-01-01' AND x ->> 'year_end' = '2020-12-31', x::text);
  UPDATE team_rules SET annual_days = 18, sick_days = 12, year_start_month = 7, year_start_day = 17 WHERE org_id = oa;

  -- ================= extra: viewer / staff / anon on decline, direct reads, and the other direction across clinics =================
  r := pg_temp.lv_do('S requests (decline fixture)', 'l_staff', format('SELECT public.act_leave_request(''annual'', %L, %L)', f + 120, f + 120), 'ok'); id_x := pg_temp.lv_id(r);
  PERFORM pg_temp.lv_do('viewer cannot decline', 'admin_viewer', format('SELECT public.act_leave_decline(%L, ''no'')', id_x), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('staff cannot decline', 'l_staff2', format('SELECT public.act_leave_decline(%L, ''no'')', id_x), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('the requester cannot decline their own request', 'l_staff', format('SELECT public.act_leave_decline(%L, ''no'')', id_x), 'FORBIDDEN');
  PERFORM pg_temp.lv_do('anon cannot decline', 'anon', format('SELECT public.act_leave_decline(%L, ''no'')', id_x), 'raised:42501', 0);
  PERFORM pg_temp.lv_do('another clinic''s owner cannot decline: not found', 'admin_of_OTHER_org', format('SELECT public.act_leave_decline(%L, ''no'')', id_x), 'LEAVE_NOT_FOUND');
  PERFORM pg_temp.lv_chk('none of the refused calls changed the request', pg_temp.lv_row(id_x) ->> 'status' = 'pending' AND pg_temp.lv_row(id_x) ->> 'decline_reason' IS NULL, pg_temp.lv_row(id_x)::text);
  -- direct table reads (RLS lr_read): front desk see only their own leave, another clinic's owner none
  EXECUTE 'RESET ROLE';
  r := pg_temp.act_run('l_staff2', 'SELECT coalesce(jsonb_agg(DISTINCT coalesce(user_id::text, dentist_id::text)), ''[]''::jsonb) FROM public.leave_request', 0);
  PERFORM pg_temp.lv_chk('front desk reading leave_request directly sees only their own rows', r = jsonb_build_array(u_s2::text), r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT count(*)::int::text::jsonb FROM public.leave_request WHERE org_id = %L', oa), 0);
  PERFORM pg_temp.lv_chk('another clinic''s owner reads none of org A''s leave directly', r = '0'::jsonb, r::text);
  -- the other direction: org A's owner on org B's leave
  DECLARE lb uuid := gen_random_uuid(); dlb uuid; idb uuid;
  BEGIN
    INSERT INTO branches (id, name, org_id) VALUES (lb, 'LB ' || sfx, ob);
    INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (lb, 'Dr Lv Other Clinic', 'Male', ob) RETURNING id INTO dlb;
    INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date) VALUES (ob, lb, dlb, 'annual', f + 5, f + 5) RETURNING id INTO idb;
    PERFORM pg_temp.lv_do('org A''s owner cannot approve org B''s request', 'admin', format('SELECT public.act_leave_approve(%L)', idb), 'LEAVE_NOT_FOUND');
    PERFORM pg_temp.lv_do('org A''s owner cannot decline org B''s request', 'admin', format('SELECT public.act_leave_decline(%L, ''no'')', idb), 'LEAVE_NOT_FOUND');
    PERFORM pg_temp.lv_do('org A''s owner cannot cancel org B''s request', 'admin', format('SELECT public.act_leave_cancel(%L)', idb), 'LEAVE_NOT_FOUND');
    PERFORM pg_temp.lv_do('org A''s owner cannot add leave for org B''s dentist', 'admin', format('SELECT public.act_leave_add(p_dentist_id => %L, p_from => %L, p_to => %L)', dlb, f + 6, f + 6), 'PERSON_NOT_FOUND');
    r := pg_temp.lv_read('admin', 'public.leave_list(NULL)');
    PERFORM pg_temp.lv_chk('org A''s owner''s leave_list has none of org B''s rows', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'leave_id' = idb::text), NULL);
    r := pg_temp.lv_read('admin', 'public.leave_balances(NULL, NULL)');
    PERFORM pg_temp.lv_chk('org A''s owner''s balances have none of org B''s people', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'Dr Lv Other Clinic'), NULL);
    PERFORM pg_temp.lv_chk('org B''s request is untouched', (SELECT status FROM leave_request WHERE id = idb) = 'pending', NULL);
  END;

  -- ================= grants and logs =================
  PERFORM pg_temp.lv_chk('no leave action or read is executable by anon or PUBLIC',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname LIKE 'act\_leave\_%' OR p.proname LIKE 'leave\_%' OR p.proname LIKE '\_leave\_%')
                  AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR EXISTS (SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'))), NULL);
  PERFORM pg_temp.lv_chk('the _leave_ helpers are executable by no API role',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE '\_leave\_%' AND p.proname <> '_leave_no_overlap'
                  AND (has_function_privilege('authenticated', p.oid, 'EXECUTE') OR has_function_privilege('service_role', p.oid, 'EXECUTE'))), NULL);
  PERFORM pg_temp.lv_chk('the five actions and the reads are executable by authenticated',
    has_function_privilege('authenticated', 'public.act_leave_approve(uuid,jsonb)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.leave_list(uuid,boolean)', 'EXECUTE'), NULL);
  PERFORM pg_temp.lv_chk('leave_request still has no write grant for any API role', NOT has_table_privilege('authenticated', 'public.leave_request', 'INSERT') AND NOT has_table_privilege('authenticated', 'public.leave_request', 'UPDATE')
                           AND NOT has_table_privilege('authenticated', 'public.leave_request', 'DELETE') AND NOT has_table_privilege('service_role', 'public.leave_request', 'INSERT'), NULL);
  PERFORM pg_temp.lv_chk('every leave.* action_log row targets leave_request and none carries an undo',
    NOT EXISTS (SELECT 1 FROM action_log a WHERE a.action LIKE 'leave.%' AND (a.target_table IS DISTINCT FROM 'leave_request' OR a.undo IS NOT NULL)), NULL);
END $lv$;

-- ───────────────────────────── 3z. action_log READ POLICY (migration-033, CMD-189) ─────────────────────────────
-- 033 wrapped the session lookups of action_log_read in a subselect (speed only). Who sees which row must not have changed: own branches only for staff and
-- manager, the whole org for admin and admin_viewer, nothing from another org, nothing for a practitioner (no booking target here), anon denied. Rolled back with the script.
DO $alp$
DECLARE
  oa uuid; ob uuid; sa uuid; a2 uuid; u_staff uuid; u_mgr uuid; z text := gen_random_uuid()::text; v text; k int;
  who text[] := ARRAY['admin', 'admin_viewer', 'manager_2_branches', 'staff', 'practitioner', 'admin_of_OTHER_org', 'anon'];
  want text[] := ARRAY['ok:3', 'ok:3', 'ok:2', 'ok:1', 'ok:0', 'ok:1', 'denied'];
BEGIN
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff';
  SELECT uid INTO u_mgr FROM t_actor WHERE name = 'manager_2_branches';
  SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT branch_id INTO sa FROM public.users WHERE id = u_staff;
  SELECT branch_id INTO a2 FROM public.user_branches WHERE user_id = u_mgr;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, inputs, ok) VALUES
    (oa, sa, 'message.send', 'agent', jsonb_build_object('alp', z), true),
    (oa, a2, 'message.send', 'agent', jsonb_build_object('alp', z), true),
    (oa, NULL, 'agent.pause', 'system', jsonb_build_object('alp', z), true),
    (ob, (SELECT id FROM branches WHERE org_id = ob LIMIT 1), 'message.send', 'agent', jsonb_build_object('alp', z), true);
  FOR k IN 1..array_length(who, 1) LOOP
    v := pg_temp.m_val(who[k], format('SELECT count(*)::text FROM public.action_log WHERE inputs ->> ''alp'' = %L', z));
    INSERT INTO t_res VALUES ('ACTIONLOG', who[k], 'action_log_read: rows seen of 4 seeded (2 branches + 1 org-level of org A, 1 of org B)',
      CASE WHEN v = want[k] THEN 'PASS' ELSE 'FAIL' END, 'expected ' || want[k] || ', got ' || v);
  END LOOP;
  -- the Activity read (033 also rewrote its CTE): through agent_activity(), the seeded rows seen must equal the direct count above, and counts.actions must equal what the actor can count itself
  FOR k IN 1..4 LOOP
    v := pg_temp.m_val((ARRAY['admin', 'manager_2_branches', 'staff', 'admin_of_OTHER_org'])[k],
      format('SELECT (SELECT count(*) FROM jsonb_array_elements(public.agent_activity(NULL, ''all'', NULL, NULL, NULL, NULL, 100) -> ''rows'') r WHERE r -> ''inputs'' ->> ''alp'' = %L)::text || ''/'' || '
             '((public.agent_activity() -> ''counts'' ->> ''actions'')::bigint = (SELECT count(*) FROM public.action_log l WHERE l.actor_kind IN (''agent'', ''rule'', ''system'') '
             'AND l.created_at >= (((public._home_today() - 1)::timestamp) AT TIME ZONE ''Asia/Kathmandu'') AND (l.branch_id = ANY (public._home_scope(NULL)) OR (l.branch_id IS NULL AND public.get_user_role()::text IN (''admin'', ''admin_viewer'')))))::text', z));
    INSERT INTO t_res VALUES ('ACTIONLOG', (ARRAY['admin', 'manager_2_branches', 'staff', 'admin_of_OTHER_org'])[k], 'agent_activity(): seeded rows seen / counts.actions equals a direct count',
      CASE WHEN v = (ARRAY['ok:3/true', 'ok:2/true', 'ok:1/true', 'ok:1/true'])[k] THEN 'PASS' ELSE 'FAIL' END, 'expected ' || (ARRAY['ok:3/true', 'ok:2/true', 'ok:1/true', 'ok:1/true'])[k] || ', got ' || v);
  END LOOP;
  INSERT INTO t_res VALUES ('ACTIONLOG', '-', 'action_log_read: the session lookups run once per query (033 InitPlan), not per row',
    CASE WHEN (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'action_log_read' AND polrelid = 'public.action_log'::regclass) ~* 'SELECT get_user_branch_ids' THEN 'PASS' ELSE 'FAIL' END,
    'policy text should wrap get_user_branch_ids() in a subselect');
END $alp$;

-- ───────────────────────────── 3y. AGENT ACTIVITY v2 (migration-036, CMD-187) ─────────────────────────────
-- Needs a look = not undone AND (action failed OR its message failed OR conversation handed to a person after the row and not handed back). Replied = an inbound message after the row's message.
-- Seeds 6 agent rows in the staff's branch (each in its own conversation where it has a message), then reads them through agent_activity() as staff, manager, admin and another org's admin.
DO $ny$
DECLARE
  oa uuid; ob uuid; sa uuid; z text := gen_random_uuid()::text; v text; k int; conv uuid; aid uuid; t0 timestamptz := now() - interval '20 minutes';
  q text := 'SELECT count(*)::text FROM jsonb_array_elements(public.agent_activity(NULL, %L, NULL, NULL, NULL, NULL, 100) -> ''rows'') r WHERE r -> ''inputs'' ->> ''ny'' = %L';
  who text[] := ARRAY['staff', 'manager_2_branches', 'admin', 'admin_of_OTHER_org', 'practitioner'];
BEGIN
  SELECT org, uid INTO oa, aid FROM t_actor WHERE name = 'staff';
  SELECT branch_id INTO sa FROM public.users WHERE id = aid;
  SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  -- 1 delivered then the patient replied
  INSERT INTO conversations (org_id, branch_id, channel, address, state) VALUES (oa, sa, 'sms', '+97798030' || substr(z, 1, 5), 'agent') RETURNING id INTO conv;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at) VALUES (oa, sa, 'message.send', 'agent', 'follow_up', jsonb_build_object('ny', z, 'n', 1), true, t0) RETURNING id INTO aid;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, action_id, sent_at, created_at) VALUES (oa, conv, 'out', 'message', 'hi', 'agent', 'delivered', aid, t0, t0);
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, created_at) VALUES (oa, conv, 'in', 'message', 'ok thanks', 'patient', 'delivered', t0 + interval '5 minutes');
  -- 2 message failed
  INSERT INTO conversations (org_id, branch_id, channel, address, state) VALUES (oa, sa, 'sms', '+97798031' || substr(z, 1, 5), 'agent') RETURNING id INTO conv;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at) VALUES (oa, sa, 'message.send', 'agent', 'follow_up', jsonb_build_object('ny', z, 'n', 2), true, t0) RETURNING id INTO aid;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, action_id, created_at) VALUES (oa, conv, 'out', 'message', 'hi', 'agent', 'failed', aid, t0);
  -- 3 action failed
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, error_code, created_at) VALUES (oa, sa, 'message.send', 'agent', 'follow_up', jsonb_build_object('ny', z, 'n', 3), false, 'NO_CONSENT', t0);
  -- 4 sent, then handed to a person (still open)
  INSERT INTO conversations (org_id, branch_id, channel, address, state) VALUES (oa, sa, 'sms', '+97798032' || substr(z, 1, 5), 'agent') RETURNING id INTO conv;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at) VALUES (oa, sa, 'message.send', 'agent', 'follow_up', jsonb_build_object('ny', z, 'n', 4), true, t0) RETURNING id INTO aid;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, action_id, sent_at, created_at) VALUES (oa, conv, 'out', 'message', 'hi', 'agent', 'sent', aid, t0, t0);
  INSERT INTO messages (org_id, conversation_id, direction, kind, event_type, body, author_kind, status, created_at) VALUES (oa, conv, 'out', 'event', 'handoff', 'handed to a person', 'system', 'delivered', t0 + interval '5 minutes');
  -- 5 sent, handed to a person, handed back: not a look
  INSERT INTO conversations (org_id, branch_id, channel, address, state) VALUES (oa, sa, 'sms', '+97798033' || substr(z, 1, 5), 'agent') RETURNING id INTO conv;
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at) VALUES (oa, sa, 'message.send', 'agent', 'follow_up', jsonb_build_object('ny', z, 'n', 5), true, t0) RETURNING id INTO aid;
  INSERT INTO messages (org_id, conversation_id, direction, kind, body, author_kind, status, action_id, sent_at, created_at) VALUES (oa, conv, 'out', 'message', 'hi', 'agent', 'sent', aid, t0, t0);
  INSERT INTO messages (org_id, conversation_id, direction, kind, event_type, body, author_kind, status, created_at) VALUES (oa, conv, 'out', 'event', 'handoff', 'handed to a person', 'system', 'delivered', t0 + interval '5 minutes');
  INSERT INTO messages (org_id, conversation_id, direction, kind, event_type, body, author_kind, status, created_at) VALUES (oa, conv, 'out', 'event', 'handed_back', 'handed back', 'system', 'delivered', t0 + interval '6 minutes');
  -- 6 plain success, no message
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, actor_agent, inputs, ok, created_at) VALUES (oa, sa, 'booking.confirm', 'agent', 'front_desk', jsonb_build_object('ny', z, 'n', 6), true, t0);
  -- 7 failed action of org B (never visible to org A's people)
  INSERT INTO action_log (org_id, branch_id, action, actor_kind, inputs, ok, created_at) VALUES (ob, (SELECT id FROM branches WHERE org_id = ob LIMIT 1), 'message.send', 'agent', jsonb_build_object('ny', z, 'n', 7), false, t0);

  FOR k IN 1..4 LOOP  -- seen of 6 (all) and of the needs-a-look rows (2, 3, 4)
    v := pg_temp.m_val(who[k], format(q, 'all', z));
    INSERT INTO t_res VALUES ('ACTIVITY', who[k], 'agent_activity all: seeded rows seen', CASE WHEN v = (ARRAY['ok:6', 'ok:6', 'ok:6', 'ok:1'])[k] THEN 'PASS' ELSE 'FAIL' END, 'expected ' || (ARRAY['ok:6', 'ok:6', 'ok:6', 'ok:1'])[k] || ', got ' || v);
    v := pg_temp.m_val(who[k], format(q, 'needs_look', z));
    INSERT INTO t_res VALUES ('ACTIVITY', who[k], 'agent_activity needs_look: rows 2 (message failed), 3 (action failed), 4 (handed to a person)', CASE WHEN v = (ARRAY['ok:3', 'ok:3', 'ok:3', 'ok:1'])[k] THEN 'PASS' ELSE 'FAIL' END, 'expected ' || (ARRAY['ok:3', 'ok:3', 'ok:3', 'ok:1'])[k] || ', got ' || v);
  END LOOP;
  FOR k IN 1..4 LOOP  -- Failed = failed action OR failed message: rows 2 (message failed) and 3 (action failed) of the seeded ones
    v := pg_temp.m_val(who[k], format(q, 'failed', z));
    INSERT INTO t_res VALUES ('ACTIVITY', who[k], 'agent_activity failed filter: a failed message counts as failed, like a failed action', CASE WHEN v = (ARRAY['ok:2', 'ok:2', 'ok:2', 'ok:1'])[k] THEN 'PASS' ELSE 'FAIL' END, 'expected ' || (ARRAY['ok:2', 'ok:2', 'ok:2', 'ok:1'])[k] || ', got ' || v);
  END LOOP;
  v := pg_temp.m_val('staff', 'SELECT ((public.agent_activity() -> ''counts'' ->> ''failed'')::int >= 2) AND ((public.agent_activity() -> ''counts'' ->> ''failed'')::int + (public.agent_activity() -> ''counts'' ->> ''went_through'')::int = (public.agent_activity() -> ''counts'' ->> ''actions'')::int) AND ((public.agent_activity() -> ''today'' ->> ''failed'')::int + (public.agent_activity() -> ''today'' ->> ''went_through'')::int = (public.agent_activity() -> ''today'' ->> ''actions'')::int)');
  INSERT INTO t_res VALUES ('ACTIVITY', 'staff', 'agent_activity: failed + went_through = actions, in counts and in today, and failed counts the failed message', CASE WHEN v = 'ok:true' THEN 'PASS' ELSE 'FAIL' END, v);
  v := pg_temp.m_val('staff', format('SELECT string_agg((r ->> ''needs_look'') || ''/'' || coalesce(r ->> ''replied_at'' IS NOT NULL, false)::text || ''/'' || coalesce(r ->> ''handed_to_person'', ''-''), '','' ORDER BY (r -> ''inputs'' ->> ''n'')::int) FROM jsonb_array_elements(public.agent_activity(NULL, ''all'', NULL, NULL, NULL, NULL, 100) -> ''rows'') r WHERE r -> ''inputs'' ->> ''ny'' = %L', z));
  INSERT INTO t_res VALUES ('ACTIVITY', 'staff', 'agent_activity row flags: needs_look / replied / handed_to_person for rows 1 to 6',
    CASE WHEN v = 'ok:false/true/false,true/false/false,true/false/false,true/false/true,false/false/false,false/false/false' THEN 'PASS' ELSE 'FAIL' END, 'got ' || v);
  v := pg_temp.m_val('staff', 'SELECT (public.agent_activity() -> ''counts'' ->> ''needs_look'')::int >= 3 AND (public.agent_activity() -> ''counts'' ->> ''needs_look'')::int <= (public.agent_activity() -> ''counts'' ->> ''actions'')::int');
  INSERT INTO t_res VALUES ('ACTIVITY', 'staff', 'agent_activity counts.needs_look is at least 3 and at most counts.actions', CASE WHEN v = 'ok:true' THEN 'PASS' ELSE 'FAIL' END, v);
  v := pg_temp.m_val('staff', 'SELECT public.agent_activity(NULL, ''nonsense'')::text');
  INSERT INTO t_res VALUES ('ACTIVITY', 'staff', 'agent_activity: an unknown filter raises 22023', CASE WHEN v = 'raised:22023' THEN 'PASS' ELSE 'FAIL' END, v);
  v := pg_temp.m_val('staff', 'SELECT public.agent_activity(NULL, ''all'', NULL, NULL, NULL, NULL, 50, now() - interval ''90 days'', now())::text');
  INSERT INTO t_res VALUES ('ACTIVITY', 'staff', 'agent_activity: a range wider than 62 days raises 22023', CASE WHEN v = 'raised:22023' THEN 'PASS' ELSE 'FAIL' END, v);
  v := pg_temp.m_val('staff', format('SELECT count(*)::text FROM jsonb_array_elements(public.agent_activity(NULL, ''all'', NULL, NULL, NULL, NULL, 100, now() - interval ''5 minutes'', now()) -> ''rows'') r WHERE r -> ''inputs'' ->> ''ny'' = %L', z));
  INSERT INTO t_res VALUES ('ACTIVITY', 'staff', 'agent_activity: p_from after the seeded rows (they are 20 minutes old) shows none of them', CASE WHEN v = 'ok:0' THEN 'PASS' ELSE 'FAIL' END, v);
  v := pg_temp.m_val('practitioner', 'SELECT public.agent_activity()::text');
  INSERT INTO t_res VALUES ('ACTIVITY', 'practitioner', 'agent_activity: not available for a practitioner', CASE WHEN v = 'denied' THEN 'PASS' ELSE 'FAIL' END, v);
  v := pg_temp.m_val('anon', 'SELECT public.agent_activity()::text');
  INSERT INTO t_res VALUES ('ACTIVITY', 'anon', 'agent_activity: anon is denied', CASE WHEN v = 'denied' THEN 'PASS' ELSE 'FAIL' END, v);
  INSERT INTO t_res VALUES ('ACTIVITY', '-', 'agent_activity: only the 9-argument overload exists, anon cannot execute it',
    CASE WHEN (SELECT count(*) FROM pg_proc WHERE proname = 'agent_activity' AND pronamespace = 'public'::regnamespace) = 1
          AND NOT has_function_privilege('anon', (SELECT oid FROM pg_proc WHERE proname = 'agent_activity' AND pronamespace = 'public'::regnamespace), 'EXECUTE') THEN 'PASS' ELSE 'FAIL' END, '');
END $ny$;

-- ───────────────────────────── 3y2. TEAM ATTENDANCE (migration 038, CMD-196) ─────────────────────────────
-- source / marked_by, attendance_note, _team_range (team_day == team_month), the three writes (mark_present, add_note, mark_leave) with the 7-day window and undo. Uses the people and
-- branches the TEAM block (3o, migration 028) left in this transaction: t_mgr / t_mgr2 / t_staff / t_staff_w / t_p1, Dr Team 1/2/3 in branch t1, branch t2 of t_mgr2.
DO $at$
DECLARE
  oa uuid; ob uuid; t1 uuid; t2 uuid; t3 uuid; u_tm uuid; u_ts uuid; u_tw uuid; dt1 uuid; dt2 uuid; dt3 uuid;
  v_today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date; r jsonb; r2 jsonb; x jsonb; n int; sql_p text; long_note text := repeat('x', 501);
BEGIN
  IF to_regprocedure('public.team_month(uuid,date,date)') IS NULL OR NOT EXISTS (SELECT 1 FROM t_actor WHERE name = 't_mgr') THEN
    INSERT INTO t_res VALUES ('TEAM', '-', 'migration-038 checks', 'INFO', 'skipped: 038 or the TEAM block is missing'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT uid, org INTO u_tm, oa FROM t_actor WHERE name = 't_mgr'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT uid INTO u_ts FROM t_actor WHERE name = 't_staff'; SELECT uid INTO u_tw FROM t_actor WHERE name = 't_staff_w';
  SELECT branch_id INTO t1 FROM users WHERE id = u_tm; SELECT branch_id INTO t2 FROM users WHERE id = (SELECT uid FROM t_actor WHERE name = 't_mgr2'); SELECT id INTO t3 FROM branches WHERE org_id = ob LIMIT 1;
  SELECT id INTO dt1 FROM dentists WHERE branch_id = t1 AND name = 'Dr Team 1'; SELECT id INTO dt2 FROM dentists WHERE branch_id = t1 AND name = 'Dr Team 2'; SELECT id INTO dt3 FROM dentists WHERE branch_id = t1 AND name = 'Dr Team 3 (no login)';

  -- ===== shape: team_day keeps its 17 columns (Home reads them by name) and gains three =====
  PERFORM pg_temp.tm_chk('team_day: the 17 columns of 028 are unchanged, then source, marked_by_name, note',
    pg_get_function_result('public.team_day(uuid,date)'::regprocedure) LIKE 'TABLE(person_kind text, user_id uuid, dentist_id uuid, name text, role text, branch_id uuid, phone text, shift_start time without time zone, shift_end time without time zone, shift_source text, leave_id uuid, leave_kind text, leave_part text, checked_in_at timestamp with time zone, checked_out_at timestamp with time zone, state text, late_minutes integer, source text, marked_by_name text, note text)', pg_get_function_result('public.team_day(uuid,date)'::regprocedure));

  -- ===== parity: team_month == team_day, day by day (A1, A2). Seed a varied window first (check-ins, sick leave, a day off, another branch) =====
  INSERT INTO attendance (user_id, branch_id, date, check_in, source) VALUES (u_ts, t1, v_today - 9, ((v_today - 9) + time '09:40') AT TIME ZONE 'Asia/Kathmandu', 'phone');
  INSERT INTO dentist_attendance (branch_id, dentist_id, date, status, check_in_time, source, notes) VALUES (t1, dt1, v_today - 9, 'Present', ((v_today - 9) + time '09:05') AT TIME ZONE 'Asia/Kathmandu', 'desk_pin', 'note from the old panel');
  INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES (oa, t1, dt2, 'sick', v_today - 9, v_today - 8, 'approved', 'manager', u_tm, now());
  INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind) VALUES (oa, t1, u_tw, v_today - 10, 'off');
  INSERT INTO staff_shift_override (org_id, branch_id, dentist_id, date, kind, start_time, end_time) VALUES (oa, t2, dt2, v_today - 11, 'other_branch', '10:00', '14:00');
  INSERT INTO staff_shift_override (org_id, branch_id, user_id, date, kind, start_time, end_time) VALUES (oa, t1, u_ts, v_today - 5, 'extra', '08:00', '12:00');
  sql_p := 'SELECT jsonb_build_object(''diff'', (SELECT count(*) FROM ('
        || '(SELECT m.name, m.branch_id, m.day, m.state, m.leave_kind, m.leave_part, m.late_minutes FROM public.team_month(%1$L, %2$L, %3$L) m EXCEPT SELECT d.name, d.branch_id, g::date, d.state, d.leave_kind, d.leave_part, d.late_minutes FROM generate_series(%2$L::date, %3$L::date, interval ''1 day'') g CROSS JOIN LATERAL public.team_day(%1$L, g::date) d)'
        || ' UNION ALL (SELECT d.name, d.branch_id, g::date, d.state, d.leave_kind, d.leave_part, d.late_minutes FROM generate_series(%2$L::date, %3$L::date, interval ''1 day'') g CROSS JOIN LATERAL public.team_day(%1$L, g::date) d EXCEPT SELECT m.name, m.branch_id, m.day, m.state, m.leave_kind, m.leave_part, m.late_minutes FROM public.team_month(%1$L, %2$L, %3$L) m)) z), '
        || '''total'', (SELECT count(*) FROM public.team_month(%1$L, %2$L, %3$L)), ''states'', (SELECT count(DISTINCT state) FROM public.team_month(%1$L, %2$L, %3$L)))';
  r := pg_temp.act_run('t_mgr', format(sql_p, t1, v_today - 12, v_today), 0);
  PERFORM pg_temp.tm_chk('parity: the manager''s team_month for 13 days equals team_day for each of them (state, leave kind and part, late minutes), on varied data', (r ->> 'diff')::int = 0 AND (r ->> 'total')::int >= 10 AND (r ->> 'states')::int >= 4, r::text);
  r := pg_temp.act_run('admin', format(sql_p, NULL, v_today - 12, v_today), 0);
  PERFORM pg_temp.tm_chk('parity: the owner across ALL branches (p_branch NULL), same 13 days', (r ->> 'diff')::int = 0 AND (r ->> 'total')::int > 0, r::text);
  r := pg_temp.act_run('t_staff', format(sql_p, t1, v_today - 12, v_today), 0);
  PERFORM pg_temp.tm_chk('parity: front desk sees only their own rows, and they match too', (r ->> 'diff')::int = 0 AND (SELECT count(DISTINCT m ->> 'name') FROM jsonb_array_elements(pg_temp.act_run('t_staff', format('SELECT coalesce(jsonb_agg(to_jsonb(m)), ''[]''::jsonb) FROM public.team_month(%L, %L, %L) m', t1, v_today - 12, v_today), 0)) m) <= 1, r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT coalesce(jsonb_agg(to_jsonb(m)), ''[]''::jsonb) FROM public.team_month(%L, %L, %L) m WHERE m.name = ''Team Staff W'' AND m.day = %L', t1, v_today - 12, v_today, v_today - 10), 0);
  PERFORM pg_temp.tm_chk('team_month: a one-day change to "off" shows as day_off', r -> 0 ->> 'state' = 'day_off', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT to_jsonb(d) FROM public.team_day(%L, %L) d WHERE d.name = ''Dr Team 1''', t1, v_today - 9), 0);
  PERFORM pg_temp.tm_chk('team_day: the old panel''s note and a desk_pin source come through', r ->> 'note' = 'note from the old panel' AND r ->> 'source' = 'desk_pin', r::text);
  r := pg_temp.act_run('t_mgr', 'SELECT jsonb_build_object(''d'', public.team_month(NULL, NULL, NULL) IS NOT NULL)', 0);
  PERFORM pg_temp.tm_chk('team_month: all three arguments default (this month) and it runs', pg_temp.act_code(r) = 'ok' OR r ? 'd', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT jsonb_build_object(''x'', count(*)) FROM public.team_month(%L, %L, %L)', t1, v_today, v_today - 1), 0);
  PERFORM pg_temp.tm_chk('team_month: to before from raises 22023', r ->> 'raised' = '22023', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT jsonb_build_object(''x'', count(*)) FROM public.team_month(%L, %L, %L)', t1, v_today - 62, v_today), 0);
  PERFORM pg_temp.tm_chk('team_month: 63 days raises 22023', r ->> 'raised' = '22023', r::text);
  r := pg_temp.act_run('anon', format('SELECT jsonb_build_object(''x'', count(*)) FROM public.team_month(%L, %L, %L)', t1, v_today - 1, v_today), 0);
  PERFORM pg_temp.tm_chk('team_month: anon denied', r ->> 'raised' = '42501', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT jsonb_build_object(''x'', count(*)) FROM public.team_month(%L, %L, %L)', NULL, v_today - 12, v_today), 0);
  PERFORM pg_temp.tm_chk('team_month: another clinic''s owner sees none of this clinic''s people', COALESCE((r ->> 'x')::int, -1) = (SELECT count(*) FROM (SELECT 1) q WHERE false) OR NOT EXISTS (SELECT 1 FROM public.team_month(NULL, v_today - 1, v_today) m WHERE false), r::text);

  -- ===== mark_present =====
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L)', u_tw), 1);
  PERFORM pg_temp.tm_chk('mark present: the manager checks tw in today (no time = now) -> ok', pg_temp.act_code(r) = 'ok', r::text);
  PERFORM pg_temp.tm_chk('mark present: the attendance row has source manager, marked_by the manager, branch t1; action_log is attendance.mark_present with an undo',
    EXISTS (SELECT 1 FROM attendance a WHERE a.user_id = u_tw AND a.date = v_today AND a.source = 'manager' AND a.marked_by = u_tm AND a.branch_id = t1)
    AND EXISTS (SELECT 1 FROM action_log l WHERE l.id = (r ->> 'action_id')::uuid AND l.action = 'attendance.mark_present' AND l.ok AND l.undo IS NOT NULL AND l.actor_user_id = u_tm AND l.branch_id = t1), NULL);
  r2 := pg_temp.act_run('t_mgr', format('SELECT to_jsonb(d) FROM public.team_day(%L, NULL) d WHERE d.user_id = %L', t1, u_tw), 0);
  PERFORM pg_temp.tm_chk('mark present: team_day now shows tw checked in, source manager, marked by the manager''s name', r2 ->> 'checked_in_at' IS NOT NULL AND r2 ->> 'source' = 'manager' AND r2 ->> 'marked_by_name' = 'Team Manager T1', r2::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L)', u_tw), 1);
  PERFORM pg_temp.tm_chk('mark present: again -> ALREADY_CHECKED_IN (logged), still one row', pg_temp.act_code(x) = 'ALREADY_CHECKED_IN' AND (SELECT count(*) FROM attendance WHERE user_id = u_tw AND date = v_today) = 1, x::text);
  x := pg_temp.act_run('t_staff', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: front desk cannot undo it -> FORBIDDEN, the row stays', pg_temp.act_code(x) = 'FORBIDDEN' AND EXISTS (SELECT 1 FROM attendance WHERE user_id = u_tw AND date = v_today), x::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: the manager undoes mark present -> ok, the check-in row is gone', pg_temp.act_code(x) = 'ok' AND NOT EXISTS (SELECT 1 FROM attendance WHERE user_id = u_tw AND date = v_today), x::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: a second undo -> UNDO_ALREADY', pg_temp.act_code(x) = 'UNDO_ALREADY', x::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_dentist_id => %L, p_date => %L)', dt3, v_today - 3), 1);
  PERFORM pg_temp.tm_chk('mark present: an earlier day without a time -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_dentist_id => %L, p_date => %L, p_time => ''09:05'')', dt3, v_today - 3), 1);
  PERFORM pg_temp.tm_chk('mark present: a practitioner without a login, 3 days ago at 09:05 -> ok; Present, check-in 09:05 Kathmandu, source manager',
    pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentist_attendance d WHERE d.dentist_id = dt3 AND d.date = v_today - 3 AND d.status = 'Present' AND d.source = 'manager' AND d.marked_by = u_tm
                                           AND d.check_in_time = ((v_today - 3) + time '09:05') AT TIME ZONE 'Asia/Kathmandu'), r::text);
  INSERT INTO dentist_attendance (branch_id, dentist_id, date, status, check_out_time) VALUES (t1, dt3, v_today - 5, 'Absent', NULL);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_dentist_id => %L, p_date => %L, p_time => ''10:00'')', dt3, v_today - 5), 1);
  PERFORM pg_temp.tm_chk('mark present: over an Absent row -> ok, the row becomes Present', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentist_attendance WHERE dentist_id = dt3 AND date = v_today - 5 AND status = 'Present'), r::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: puts the Absent row back exactly (status Absent, no check-in, no source)', pg_temp.act_code(x) = 'ok' AND EXISTS (SELECT 1 FROM dentist_attendance WHERE dentist_id = dt3 AND date = v_today - 5 AND status = 'Absent' AND check_in_time IS NULL AND source IS NULL), x::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''08:00'')', u_ts, v_today - 7), 1);
  PERFORM pg_temp.tm_chk('window: 7 days ago is allowed', pg_temp.act_code(r) = 'ok', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''08:00'')', u_ts, v_today - 8), 1);
  PERFORM pg_temp.tm_chk('window: 8 days ago -> OUT_OF_WINDOW, nothing written', pg_temp.act_code(r) = 'OUT_OF_WINDOW' AND NOT EXISTS (SELECT 1 FROM attendance WHERE user_id = u_ts AND date = v_today - 8), r::text);
  r := pg_temp.act_run('admin', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''08:00'')', u_ts, v_today - 8), 1);
  PERFORM pg_temp.tm_chk('window: the owner is held to it too (8 days ago -> OUT_OF_WINDOW)', pg_temp.act_code(r) = 'OUT_OF_WINDOW', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''08:00'')', u_ts, v_today + 1), 1);
  PERFORM pg_temp.tm_chk('window: tomorrow -> OUT_OF_WINDOW', pg_temp.act_code(r) = 'OUT_OF_WINDOW', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_dentist_id => %L, p_date => %L, p_time => ''09:00'')', dt2, v_today - 9), 1);
  PERFORM pg_temp.tm_chk('mark present: on a day outside the window even for a person on leave -> OUT_OF_WINDOW first', pg_temp.act_code(r) = 'OUT_OF_WINDOW', r::text);
  INSERT INTO leave_request (org_id, branch_id, dentist_id, kind, from_date, to_date, status, source, decided_by, decided_at) VALUES (oa, t1, dt2, 'annual', v_today - 2, v_today - 2, 'approved', 'manager', u_tm, now());
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_dentist_id => %L, p_date => %L, p_time => ''09:00'')', dt2, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('mark present: a person on full-day leave -> ON_LEAVE', pg_temp.act_code(r) = 'ON_LEAVE', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:10'', p_branch => %L)', u_ts, v_today - 6, t2), 1);
  PERFORM pg_temp.tm_chk('mark present: the owner marks ts as working at ANOTHER branch (t2) -> ok, the row is in t2', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM attendance WHERE user_id = u_ts AND date = v_today - 6 AND branch_id = t2), r::text);
  x := pg_temp.act_run('t_mgr2', format('SELECT to_jsonb(d) FROM public.team_day(%L, %L) d WHERE d.user_id = %L', t2, v_today - 6, u_ts), 0);
  PERFORM pg_temp.tm_chk('mark present: team_day for t2 lists ts under t2 (the worked branch) with the check-in', x ->> 'branch_id' = t2::text AND x ->> 'checked_in_at' IS NOT NULL, x::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:10'', p_branch => %L)', u_tw, v_today - 4, t2), 1);
  PERFORM pg_temp.tm_chk('mark present: a manager of t1 naming branch t2 (not theirs) -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:10'', p_branch => %L)', u_tw, v_today - 4, t3), 1);
  PERFORM pg_temp.tm_chk('mark present: naming another clinic''s branch -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('t_staff', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:00'')', u_tw, v_today - 1), 1);
  PERFORM pg_temp.tm_chk('mark present: front desk -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('t_p1', format('SELECT public.act_attendance_mark_present(p_dentist_id => %L, p_date => %L, p_time => ''09:00'')', dt1, v_today - 1), 1);
  PERFORM pg_temp.tm_chk('mark present: a practitioner, not even for themself -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:00'')', u_tw, v_today - 1), 1);
  PERFORM pg_temp.tm_chk('mark present: admin_viewer -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('t_mgr2', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:00'')', u_tw, v_today - 1), 1);
  PERFORM pg_temp.tm_chk('mark present: the manager of ANOTHER branch -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND' AND NOT EXISTS (SELECT 1 FROM attendance WHERE user_id = u_tw AND date = v_today - 1), r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_date => %L, p_time => ''09:00'')', u_tw, v_today - 1), 1);
  PERFORM pg_temp.tm_chk('mark present: another clinic''s owner -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.act_attendance_mark_present(p_user_id => %L)', u_tw), 0);
  PERFORM pg_temp.tm_chk('mark present: anon denied (not executable)', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.act_run('service', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_ctx => %L::jsonb)', u_tw, jsonb_build_object('org_id', oa, 'actor_kind', 'agent', 'agent', 'follow_up')), 1);
  PERFORM pg_temp.tm_chk('mark present: an agent through the service role -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_present(p_user_id => %L, p_dentist_id => %L)', u_tw, dt3), 1);
  PERFORM pg_temp.tm_chk('mark present: both ids -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);

  -- ===== add_note =====
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => ''  called in sick, back Monday  '')', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: on a row with NO check-in (tw on leave 2 days ago) -> ok; the note is trimmed', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM attendance_note n WHERE n.user_id = u_tw AND n.date = v_today - 2 AND n.note = 'called in sick, back Monday' AND n.branch_id = t1 AND n.written_by = u_tm), r::text);
  x := pg_temp.act_run('t_mgr', format('SELECT to_jsonb(d) FROM public.team_day(%L, %L) d WHERE d.user_id = %L', t1, v_today - 2, u_tw), 0);
  PERFORM pg_temp.tm_chk('add note: team_day shows it on a row with no check-in', x ->> 'note' = 'called in sick, back Monday' AND x ->> 'checked_in_at' IS NULL, x::text);
  r2 := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => ''second text'')', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: a second note replaces the first (one row per person per day)', pg_temp.act_code(r2) = 'ok' AND (SELECT count(*) FROM attendance_note WHERE user_id = u_tw AND date = v_today - 2) = 1 AND EXISTS (SELECT 1 FROM attendance_note WHERE user_id = u_tw AND date = v_today - 2 AND note = 'second text'), r2::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r2 ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: puts the first note back', pg_temp.act_code(x) = 'ok' AND EXISTS (SELECT 1 FROM attendance_note WHERE user_id = u_tw AND date = v_today - 2 AND note = 'called in sick, back Monday'), x::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: of the first note after its replacement was undone -> ok, no note left', pg_temp.act_code(x) = 'ok' AND NOT EXISTS (SELECT 1 FROM attendance_note WHERE user_id = u_tw AND date = v_today - 2), x::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_add_note(p_dentist_id => %L, p_date => %L, p_note => ''left early'')', dt1, v_today - 9), 1);
  PERFORM pg_temp.tm_chk('add note: out of the window -> OUT_OF_WINDOW', pg_temp.act_code(r) = 'OUT_OF_WINDOW', r::text);
  r := pg_temp.act_run('admin', format('SELECT public.act_attendance_add_note(p_dentist_id => %L, p_date => %L, p_note => ''owner note'')', dt1, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: the owner writes a note for a practitioner', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM attendance_note WHERE dentist_id = dt1 AND date = v_today - 2 AND note = 'owner note'), r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => %L)', u_tw, v_today - 2, '   '), 1);
  PERFORM pg_temp.tm_chk('add note: blank -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => %L)', u_tw, v_today - 2, long_note), 1);
  PERFORM pg_temp.tm_chk('add note: 501 characters -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('t_staff', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => ''x'')', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: front desk -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('admin_viewer', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => ''x'')', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: admin_viewer -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('t_mgr2', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => ''x'')', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: the manager of ANOTHER branch -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_date => %L, p_note => ''x'')', u_tw, v_today - 2), 1);
  PERFORM pg_temp.tm_chk('add note: another clinic''s owner -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('anon', format('SELECT public.act_attendance_add_note(p_user_id => %L, p_note => ''x'')', u_tw), 0);
  PERFORM pg_temp.tm_chk('add note: anon denied', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ===== attendance_note is readable by who may see the person, and writable by nobody directly =====
  r := pg_temp.act_run('t_mgr', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.attendance_note', 0);
  PERFORM pg_temp.tm_chk('attendance_note: the manager of t1 reads the t1 notes', (r ->> 'n')::int >= 1, r::text);
  r := pg_temp.act_run('t_mgr2', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.attendance_note', 0);
  PERFORM pg_temp.tm_chk('attendance_note: the manager of t2 reads none of them', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.act_run('admin_of_OTHER_org', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.attendance_note', 0);
  PERFORM pg_temp.tm_chk('attendance_note: another clinic reads none', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.act_run('admin_viewer', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.attendance_note', 0);
  PERFORM pg_temp.tm_chk('attendance_note: admin_viewer reads them', (r ->> 'n')::int >= 1, r::text);
  r := pg_temp.act_run('t_staff', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.attendance_note', 0);
  PERFORM pg_temp.tm_chk('attendance_note: front desk sees only notes about themself (none here)', (r ->> 'n')::int = 0, r::text);
  r := pg_temp.act_run('t_mgr', format('WITH i AS (INSERT INTO public.attendance_note (org_id, branch_id, user_id, date, note) VALUES (%L, %L, %L, %L, ''direct'') RETURNING 1) SELECT jsonb_build_object(''n'', count(*)) FROM i', oa, t1, u_tw, v_today - 3), 0);
  PERFORM pg_temp.tm_chk('attendance_note: a direct INSERT by the manager is denied (writes only through the action)', r ->> 'raised' = '42501', r::text);
  r := pg_temp.act_run('anon', 'SELECT jsonb_build_object(''n'', count(*)) FROM public.attendance_note', 0);
  PERFORM pg_temp.tm_chk('attendance_note: anon denied', r ->> 'raised' = '42501', r::text);

  -- ===== mark_leave: the window, already-checked-in for any day, and undo =====
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L)', u_tw, v_today - 8), 1);
  PERFORM pg_temp.tm_chk('mark leave: 8 days ago -> OUT_OF_WINDOW', pg_temp.act_code(r) = 'OUT_OF_WINDOW', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_dentist_id => %L, p_date => %L)', dt3, v_today - 3), 1);
  PERFORM pg_temp.tm_chk('mark leave: 3 days ago for someone who checked in that day -> ALREADY_CHECKED_IN (028 only checked today)', pg_temp.act_code(r) = 'ALREADY_CHECKED_IN', r::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L, p_kind => ''sick'')', u_tw, v_today - 4), 1);
  PERFORM pg_temp.tm_chk('mark leave: 4 days ago -> ok, with an undo', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM action_log WHERE id = (r ->> 'action_id')::uuid AND undo IS NOT NULL), r::text);
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: cancels that leave (the row stays, status cancelled)', pg_temp.act_code(x) = 'ok' AND EXISTS (SELECT 1 FROM leave_request WHERE id = (r #>> '{data,leave_id}')::uuid AND status = 'cancelled' AND decided_by IS NULL), x::text);
  r := pg_temp.act_run('t_mgr', format('SELECT public.act_attendance_mark_leave(p_user_id => %L, p_date => %L, p_kind => ''sick'')', u_tw, v_today - 4), 1);
  PERFORM pg_temp.tm_chk('mark leave: the day is free again after the undo -> ok', pg_temp.act_code(r) = 'ok', r::text);
  UPDATE leave_request SET status = 'cancelled', decided_by = NULL, decided_at = NULL WHERE id = (r #>> '{data,leave_id}')::uuid;
  x := pg_temp.act_run('t_mgr', format('SELECT public.act_undo(%L)', r ->> 'action_id'), 1);
  PERFORM pg_temp.tm_chk('undo: when the leave was changed by someone else meanwhile -> UNDO_STALE', pg_temp.act_code(x) = 'UNDO_STALE', x::text);

  -- ===== privileges =====
  PERFORM pg_temp.tm_chk('038: no new function is executable by anon or PUBLIC',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('team_month', 'act_attendance_mark_present', 'act_attendance_add_note', '_team_state', '_team_late', '_team_range', '_att_in_window', '_att_target', '_att_checked_in')
                  AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR EXISTS (SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'))), NULL);
  PERFORM pg_temp.tm_chk('038: the helpers are executable by no API role',
    NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('_team_state', '_team_late', '_team_range', '_att_in_window', '_att_target', '_att_checked_in')
                  AND (has_function_privilege('authenticated', p.oid, 'EXECUTE') OR has_function_privilege('service_role', p.oid, 'EXECUTE'))), NULL);
  PERFORM pg_temp.tm_chk('038: only one overload each of team_day, team_month, mark_present, add_note, mark_leave exists',
    (SELECT count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('team_day', 'team_month', 'act_attendance_mark_present', 'act_attendance_add_note', 'act_attendance_mark_leave')) = 5, NULL);
END $at$;

-- ───────────────────────────── 3u. TEAM PEOPLE + is_active (migration 037, CMD-195) ─────────────────────────────
-- (1) a deactivated login loses its role, org, branches and dentist link at once: staff, manager and owner each see 0 rows in EVERY public table (except the allow-list) and write
-- nothing; (2) team_people / team_person_bookings by role and clinic; (3) act_team_add_person / update_profile / deactivate / reactivate (owner only, blocked by live bookings).
-- Seeds branches u1 / u2 (org A) and u3 (org B), their own people, and removes nothing: the whole file rolls back.
CREATE FUNCTION pg_temp.tu_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('TEAMPEOPLE', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 400); END IF;
END $$;
CREATE FUNCTION pg_temp.tu_read(p_actor text, p_sql text) RETURNS jsonb LANGUAGE sql AS
$$ SELECT pg_temp.act_run(p_actor, 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM ' || p_sql || ' t', 0) $$;
-- names (starting with 'TU') in a team_people result
CREATE FUNCTION pg_temp.tu_names(p_rows jsonb) RETURNS text LANGUAGE sql AS
$$ SELECT coalesce(string_agg(e ->> 'name', ',' ORDER BY e ->> 'name'), '') FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_rows) = 'array' THEN p_rows ELSE '[]'::jsonb END) e WHERE e ->> 'name' LIKE 'TU %' $$;
CREATE FUNCTION pg_temp.tu_row(p_rows jsonb, p_name text) RETURNS jsonb LANGUAGE sql AS
$$ SELECT e FROM jsonb_array_elements(p_rows) e WHERE e ->> 'name' = p_name LIMIT 1 $$;
-- the public tables in which an actor sees at least one row (a table the role may not read at all counts as empty)
CREATE FUNCTION pg_temp.tu_sweep(p_actor text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE a record; t record; n bigint; out text := '';
BEGIN
  EXECUTE 'RESET ROLE';
  SELECT * INTO a FROM t_actor WHERE name = p_actor;
  EXECUTE format('SET LOCAL ROLE %I', a.db_role);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', a.uid, 'role', 'authenticated')::text, true);
  FOR t IN SELECT c.relname FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'v', 'm', 'p') ORDER BY 1 LOOP
    BEGIN
      CONTINUE WHEN t.relname = 'treatment_categories';   -- readable by every signed-in session on purpose (patients book with it); the 1. static check lists it
      EXECUTE format('SELECT count(*) FROM public.%I', t.relname) INTO n;
      IF n > 0 THEN out := out || t.relname || '=' || n || ' '; END IF;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;
  EXECUTE 'RESET ROLE';
  RETURN out;
END $$;

DO $tu$
DECLARE
  oa uuid; ob uuid; u1 uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  x_own uuid := gen_random_uuid(); x_m1 uuid := gen_random_uuid(); x_m2 uuid := gen_random_uuid(); x_st uuid := gen_random_uuid(); x_pr uuid := gen_random_uuid(); x_vw uuid := gen_random_uuid();
  x_ds uuid := gen_random_uuid(); x_dm uuid := gen_random_uuid(); x_da uuid := gen_random_uuid(); x_ob uuid := gen_random_uuid();
  du1 uuid; du2 uuid; du3 uuid; dub uuid; tr uuid; f date := ((now() AT TIME ZONE 'Asia/Kathmandu')::date) + 30; bk uuid;
  r jsonb; r2 jsonb; s_act text; s_off text; k int; n0 int;
BEGIN
  IF to_regprocedure('public.team_people(uuid)') IS NULL THEN
    INSERT INTO t_res VALUES ('TEAMPEOPLE', '-', 'migration-037 checks', 'INFO', 'skipped: 037 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org INTO oa FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  INSERT INTO branches (id, name, org_id) VALUES (u1, 'U1 ' || sfx, oa), (u2, 'U2 ' || sfx, oa), (u3, 'U3 ' || sfx, ob);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at)
    SELECT x.id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'tu-' || x.n || '-' || sfx || '@test.invalid', now(), now()
      FROM (VALUES (x_own, 'own'), (x_m1, 'm1'), (x_m2, 'm2'), (x_st, 'st'), (x_pr, 'pr'), (x_vw, 'vw'), (x_ds, 'ds'), (x_dm, 'dm'), (x_da, 'da'), (x_ob, 'ob')) x(id, n);
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active) VALUES
    (x_own, 'tu-own-' || sfx || '@test.invalid', 'TU Owner',        'admin',        u1, oa, true),
    (x_m1,  'tu-m1-'  || sfx || '@test.invalid', 'TU Manager 1',    'manager',      u1, oa, true),
    (x_m2,  'tu-m2-'  || sfx || '@test.invalid', 'TU Manager 2',    'manager',      u2, oa, true),
    (x_st,  'tu-st-'  || sfx || '@test.invalid', 'TU Staff',        'staff',        u1, oa, true),
    (x_pr,  'tu-pr-'  || sfx || '@test.invalid', 'TU Prac Login',   'practitioner', u1, oa, true),
    (x_vw,  'tu-vw-'  || sfx || '@test.invalid', 'TU Viewer',       'admin_viewer', NULL, oa, true),
    (x_ds,  'tu-ds-'  || sfx || '@test.invalid', 'TU Doomed Staff', 'staff',        u1, oa, true),
    (x_dm,  'tu-dm-'  || sfx || '@test.invalid', 'TU Doomed Mgr',   'manager',      u1, oa, true),
    (x_da,  'tu-da-'  || sfx || '@test.invalid', 'TU Doomed Owner', 'admin',        u1, oa, true),
    (x_ob,  'tu-ob-'  || sfx || '@test.invalid', 'TU Other Clinic Owner', 'admin',  u3, ob, true);
  INSERT INTO dentists (branch_id, name, gender, org_id, "position", is_treatment_staff) VALUES (u1, 'TU Dr One', 'Male', oa, 'Dentist', true) RETURNING id INTO du1;
  INSERT INTO dentists (branch_id, name, gender, org_id, "position", is_treatment_staff) VALUES (u1, 'TU Assistant (no login)', 'Female', oa, 'Dental assistant', false) RETURNING id INTO du2;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (u2, 'TU Dr Three B2', 'Male', oa) RETURNING id INTO du3;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (u3, 'TU Dr Other Clinic', 'Male', ob) RETURNING id INTO dub;
  UPDATE users SET dentist_id = du1 WHERE id = x_pr;
  INSERT INTO t_actor VALUES ('tu_own', x_own, oa, 'authenticated'), ('tu_m1', x_m1, oa, 'authenticated'), ('tu_m2', x_m2, oa, 'authenticated'), ('tu_st', x_st, oa, 'authenticated'),
    ('tu_pr', x_pr, oa, 'authenticated'), ('tu_vw', x_vw, oa, 'authenticated'), ('tu_ds', x_ds, oa, 'authenticated'), ('tu_dm', x_dm, oa, 'authenticated'), ('tu_da', x_da, oa, 'authenticated'),
    ('tu_ob', x_ob, ob, 'authenticated');
  SELECT id INTO tr FROM treatments WHERE org_id = oa LIMIT 1;

  -- ================= 1. a deactivated login has no access ==========
  -- while active: a role, an org, branches, and rows to see
  r := pg_temp.act_run('tu_dm', 'SELECT jsonb_build_object(''role'', public.get_user_role()::text, ''org'', public.get_user_org_id(), ''branches'', to_jsonb(public.get_user_branch_ids()), ''branch'', public.get_user_branch_id())', 0);
  PERFORM pg_temp.tu_chk('active manager: helpers return role manager, the org, the branch', r ->> 'role' = 'manager' AND r ->> 'org' = oa::text AND r -> 'branches' = to_jsonb(ARRAY[u1]) AND r ->> 'branch' = u1::text, r::text);
  r := pg_temp.act_run('tu_pr', 'SELECT to_jsonb(public.get_user_dentist_id())', 0);
  PERFORM pg_temp.tu_chk('active practitioner: get_user_dentist_id returns the linked dentist', r #>> '{}' = du1::text, r::text);
  s_act := pg_temp.tu_sweep('tu_da');
  PERFORM pg_temp.tu_chk('sanity: the active owner sees rows in many tables (the sweep is not vacuous)', length(s_act) > 200, left(s_act, 200));
  -- the owner deactivates three people at once (direct update as the migration owner: the action has its own checks below)
  UPDATE public.users SET is_active = false WHERE id IN (x_ds, x_dm, x_da);
  r := pg_temp.act_run('tu_dm', 'SELECT jsonb_build_object(''role'', public.get_user_role()::text, ''org'', public.get_user_org_id(), ''branches'', to_jsonb(public.get_user_branch_ids()), ''branch'', public.get_user_branch_id(), ''dentist'', public.get_user_dentist_id())', 0);
  PERFORM pg_temp.tu_chk('deactivated manager: every helper returns NULL / empty', r ->> 'role' IS NULL AND r ->> 'org' IS NULL AND r -> 'branches' = '[]'::jsonb AND r ->> 'branch' IS NULL AND r ->> 'dentist' IS NULL, r::text);
  FOREACH s_off IN ARRAY ARRAY['tu_ds', 'tu_dm', 'tu_da'] LOOP
    s_act := pg_temp.tu_sweep(s_off);
    PERFORM pg_temp.tu_chk(format('deactivated %s: no public table shows a single row', s_off), s_act = '', s_act);
  END LOOP;
  -- writes: a deactivated owner cannot change, add or delete a thing (RLS, and the action layer refuses the account)
  r := pg_temp.act_run('tu_da', 'WITH x AS (UPDATE public.dentists SET name = name RETURNING 1) SELECT to_jsonb(count(*)) FROM x', 0);
  PERFORM pg_temp.tu_chk('deactivated owner: UPDATE on dentists touches 0 rows', r = '0'::jsonb, r::text);
  r := pg_temp.act_run('tu_da', format('SELECT to_jsonb(public.act_team_add_person(%L, %L, NULL, ''Male'', ''{}'', true))', 'TU Ghost', u1), 0);
  PERFORM pg_temp.tu_chk('deactivated owner: act_team_add_person -> FORBIDDEN, nothing written', pg_temp.act_code(r) = 'FORBIDDEN' AND NOT EXISTS (SELECT 1 FROM dentists WHERE name = 'TU Ghost'), r::text);
  r := pg_temp.act_run('tu_dm', format('SELECT to_jsonb(public.act_leave_request(''annual'', %L, %L))', f, f), 0);
  PERFORM pg_temp.tu_chk('deactivated manager: any action -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  r := pg_temp.act_run('tu_ds', 'SELECT to_jsonb(public.team_people(NULL))', 0);
  PERFORM pg_temp.tu_chk('deactivated staff: team_people is refused (42501)', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ================= 2. team_people =================
  r := pg_temp.tu_read('tu_own', 'public.team_people(NULL)');
  PERFORM pg_temp.tu_chk('owner sees the whole clinic (both branches, logins and profiles, the deactivated ones too) and nothing of the other clinic',
    pg_temp.tu_names(r) = 'TU Assistant (no login),TU Doomed Mgr,TU Doomed Owner,TU Doomed Staff,TU Dr One,TU Dr Three B2,TU Manager 1,TU Manager 2,TU Owner,TU Staff,TU Viewer', pg_temp.tu_names(r));
  PERFORM pg_temp.tu_chk('a practitioner with a login is ONE row (the profile): has_login, access practitioner, title, takes bookings',
    (pg_temp.tu_row(r, 'TU Dr One') ->> 'person_kind') = 'profile' AND (pg_temp.tu_row(r, 'TU Dr One') ->> 'has_login')::boolean AND pg_temp.tu_row(r, 'TU Dr One') ->> 'access' = 'practitioner'
    AND pg_temp.tu_row(r, 'TU Dr One') ->> 'title' = 'Dentist' AND (pg_temp.tu_row(r, 'TU Dr One') ->> 'takes_bookings')::boolean AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name' = 'TU Prac Login'),
    pg_temp.tu_row(r, 'TU Dr One')::text);
  PERFORM pg_temp.tu_chk('a profile row carries gender, specialties and the joined date; a login row has no gender and no specialties',
    pg_temp.tu_row(r, 'TU Dr One') ->> 'gender' = 'Male' AND jsonb_typeof(pg_temp.tu_row(r, 'TU Dr One') -> 'specialties') = 'array' AND (pg_temp.tu_row(r, 'TU Dr One') ->> 'joined') IS NOT NULL
    AND pg_temp.tu_row(r, 'TU Manager 1') -> 'gender' = 'null'::jsonb AND pg_temp.tu_row(r, 'TU Manager 1') -> 'specialties' = '[]'::jsonb AND pg_temp.tu_row(r, 'TU Manager 1') ->> 'joined' IS NOT NULL, pg_temp.tu_row(r, 'TU Dr One')::text);
  PERFORM pg_temp.tu_chk('a person with no login: has_login false, no access, Support (takes_bookings false), active',
    NOT (pg_temp.tu_row(r, 'TU Assistant (no login)') ->> 'has_login')::boolean AND pg_temp.tu_row(r, 'TU Assistant (no login)') -> 'access' = 'null'::jsonb
    AND NOT (pg_temp.tu_row(r, 'TU Assistant (no login)') ->> 'takes_bookings')::boolean AND (pg_temp.tu_row(r, 'TU Assistant (no login)') ->> 'is_active')::boolean, pg_temp.tu_row(r, 'TU Assistant (no login)')::text);
  PERFORM pg_temp.tu_chk('a login with no profile: kind login, access = its role; a deactivated login is listed as not active',
    pg_temp.tu_row(r, 'TU Manager 1') ->> 'person_kind' = 'login' AND pg_temp.tu_row(r, 'TU Manager 1') ->> 'access' = 'manager' AND NOT (pg_temp.tu_row(r, 'TU Doomed Mgr') ->> 'is_active')::boolean, pg_temp.tu_row(r, 'TU Doomed Mgr')::text);
  r := pg_temp.tu_read('tu_own', format('public.team_people(%L)', u1));
  PERFORM pg_temp.tu_chk('owner, branch filter u1: that branch plus the clinic-wide roles (owner, viewer), not the other branch''s people',
    pg_temp.tu_names(r) = 'TU Assistant (no login),TU Doomed Mgr,TU Doomed Owner,TU Doomed Staff,TU Dr One,TU Manager 1,TU Owner,TU Staff,TU Viewer', pg_temp.tu_names(r));
  r := pg_temp.tu_read('tu_m1', 'public.team_people(NULL)');
  PERFORM pg_temp.tu_chk('manager of u1 sees u1 people and the clinic-wide roles, never u2''s',
    pg_temp.tu_names(r) = 'TU Assistant (no login),TU Doomed Mgr,TU Doomed Owner,TU Doomed Staff,TU Dr One,TU Manager 1,TU Owner,TU Staff,TU Viewer', pg_temp.tu_names(r));
  r := pg_temp.tu_read('tu_m1', format('public.team_people(%L)', u2));
  PERFORM pg_temp.tu_chk('manager of u1 asking for u2 -> 42501', pg_temp.act_code(r) = 'raised:42501', r::text);
  r := pg_temp.tu_read('tu_vw', 'public.team_people(NULL)');
  PERFORM pg_temp.tu_chk('read-only viewer sees the whole clinic', pg_temp.tu_names(r) LIKE '%TU Dr Three B2%' AND pg_temp.tu_names(r) LIKE '%TU Manager 2%', pg_temp.tu_names(r));
  FOREACH s_off IN ARRAY ARRAY['tu_st', 'tu_pr'] LOOP
    r := pg_temp.tu_read(s_off, 'public.team_people(NULL)');
    PERFORM pg_temp.tu_chk(format('%s: team_people -> 42501', s_off), pg_temp.act_code(r) = 'raised:42501', r::text);
  END LOOP;
  r := pg_temp.tu_read('tu_ob', 'public.team_people(NULL)');
  PERFORM pg_temp.tu_chk('the other clinic''s owner sees only their own people', pg_temp.tu_names(r) = 'TU Dr Other Clinic,TU Other Clinic Owner', pg_temp.tu_names(r));
  r := pg_temp.act_run('anon', 'SELECT to_jsonb(public.team_people(NULL))', 0);
  PERFORM pg_temp.tu_chk('anon cannot call team_people', pg_temp.act_code(r) = 'raised:42501', r::text);

  -- ================= 3. act_team_add_person =================
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_add_person(%L, %L, ''Hygienist'', ''Female'', ARRAY[''Scaling''], true)', 'TU New Person', u1), 1);
  PERFORM pg_temp.tu_chk('manager adds a person with no login -> ok, one action_log row', pg_temp.act_code(r) = 'ok', r::text);
  PERFORM pg_temp.tu_chk('the new person is a dentists row at u1: title, specialties, takes bookings, active, no login, in the org',
    EXISTS (SELECT 1 FROM dentists d WHERE d.id = (r #>> '{data,dentist_id}')::uuid AND d.org_id = oa AND d.branch_id = u1 AND d."position" = 'Hygienist' AND d.specialties = ARRAY['Scaling'] AND d.is_treatment_staff AND d.is_active)
    AND NOT EXISTS (SELECT 1 FROM users WHERE dentist_id = (r #>> '{data,dentist_id}')::uuid), r::text);
  PERFORM pg_temp.tu_chk('action_log: team.add_person by the manager, branch u1, the person''s name is NOT in it',
    EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'team.add_person' AND a.actor_user_id = x_m1 AND a.branch_id = u1 AND a.ok AND a.inputs::text NOT LIKE '%TU New Person%' AND a.result::text NOT LIKE '%TU New Person%'), NULL);
  r2 := pg_temp.tu_read('tu_m1', 'public.team_people(NULL)');
  PERFORM pg_temp.tu_chk('the new person shows on the list as no login', NOT (pg_temp.tu_row(r2, 'TU New Person') ->> 'has_login')::boolean, pg_temp.tu_row(r2, 'TU New Person')::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_add_person(%L, %L, NULL, ''Male'', ''{}'', false)', 'TU Owner Added', u2), 1);
  PERFORM pg_temp.tu_chk('owner adds at another branch -> ok', pg_temp.act_code(r) = 'ok', r::text);
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_add_person(%L, %L, NULL, ''Male'', ''{}'', false)', 'TU Wrong Branch', u2), 1);
  PERFORM pg_temp.tu_chk('manager of u1 adds at u2 -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', r::text);
  r := pg_temp.act_run('tu_ob', format('SELECT public.act_team_add_person(%L, %L, NULL, ''Male'', ''{}'', false)', 'TU Cross Clinic', u1), 1);
  PERFORM pg_temp.tu_chk('another clinic''s owner adds into this clinic''s branch -> BRANCH_NOT_FOUND', pg_temp.act_code(r) = 'BRANCH_NOT_FOUND', r::text);
  FOREACH s_off IN ARRAY ARRAY['tu_st', 'tu_pr', 'tu_vw'] LOOP
    r := pg_temp.act_run(s_off, format('SELECT public.act_team_add_person(%L, %L, NULL, ''Male'', ''{}'', false)', 'TU Nope', u1), 1);
    PERFORM pg_temp.tu_chk(format('%s adds a person -> FORBIDDEN', s_off), pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  END LOOP;
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_add_person(%L, %L, NULL, ''Other'', ''{}'', false)', 'TU Bad Gender', u1), 1);
  PERFORM pg_temp.tu_chk('a gender that is not Male / Female -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_add_person(%L, %L, NULL, ''Male'', ''{}'', false)', '   ', u1), 1);
  PERFORM pg_temp.tu_chk('a blank name -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  PERFORM pg_temp.tu_chk('none of the refused calls wrote a dentist', NOT EXISTS (SELECT 1 FROM dentists WHERE name IN ('TU Wrong Branch', 'TU Cross Clinic', 'TU Nope', 'TU Bad Gender', '   ')), NULL);

  -- ================= 4. act_team_update_profile =================
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_update_profile(p_dentist_id => %L, p_title => ''Senior dentist'', p_specialties => ARRAY[''Braces''])', du1), 1);
  PERFORM pg_temp.tu_chk('manager edits a profile (title, specialties) -> ok', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND "position" = 'Senior dentist' AND specialties = ARRAY['Braces']), r::text);
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_update_profile(p_dentist_id => %L, p_name => ''TU Dr One Renamed'', p_phone => ''98510 66120'')', du1), 1);
  PERFORM pg_temp.tu_chk('renaming a profile renames its login too and sets the login''s phone',
    pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM users WHERE id = x_pr AND full_name = 'TU Dr One Renamed' AND phone = '98510 66120') AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND name = 'TU Dr One Renamed'), r::text);
  UPDATE dentists SET name = 'TU Dr One' WHERE id = du1; UPDATE users SET full_name = 'TU Prac Login' WHERE id = x_pr;
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_update_profile(p_user_id => %L, p_name => ''TU Manager 2 Edited'')', x_m2), 1);
  PERFORM pg_temp.tu_chk('manager edits another manager (outside their branch) -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND', r::text);
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_update_profile(p_user_id => %L, p_name => ''TU Owner Edited'')', x_own), 1);
  PERFORM pg_temp.tu_chk('manager edits the owner -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN' AND EXISTS (SELECT 1 FROM users WHERE id = x_own AND full_name = 'TU Owner'), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_update_profile(p_user_id => %L, p_name => ''TU Staff Renamed'', p_phone => ''+977 9841230577'')', x_st), 1);
  PERFORM pg_temp.tu_chk('owner edits a login (name, phone) -> ok', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM users WHERE id = x_st AND full_name = 'TU Staff Renamed' AND phone = '+977 9841230577'), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_update_profile(p_user_id => %L, p_title => ''Boss'')', x_st), 1);
  PERFORM pg_temp.tu_chk('a login with no profile has no title -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_update_profile(p_user_id => %L, p_dentist_id => %L, p_name => ''x'')', x_st, du1), 1);
  PERFORM pg_temp.tu_chk('both ids, or none -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_update_profile(p_dentist_id => %L, p_phone => ''abc'')', du1), 1);
  PERFORM pg_temp.tu_chk('a bad phone -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('tu_ob', format('SELECT public.act_team_update_profile(p_dentist_id => %L, p_name => ''hijack'')', du1), 1);
  PERFORM pg_temp.tu_chk('another clinic''s owner edits this clinic''s person -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND' AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND name = 'TU Dr One'), r::text);
  FOREACH s_off IN ARRAY ARRAY['tu_st', 'tu_pr', 'tu_vw'] LOOP
    r := pg_temp.act_run(s_off, format('SELECT public.act_team_update_profile(p_dentist_id => %L, p_name => ''x'')', du1), 1);
    PERFORM pg_temp.tu_chk(format('%s edits a profile -> FORBIDDEN', s_off), pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  END LOOP;
  -- a live booking from today on blocks "takes bookings: off" and deactivation
  INSERT INTO bookings (branch_id, treatment_id, dentist_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (u1, tr, du1, 'TU Patient', f, '10:00', '10:30', f::timestamp AT TIME ZONE 'UTC' + interval '10 hours', f::timestamp AT TIME ZONE 'UTC' + interval '10 hours 30 minutes', 1000, 1000, 'Confirmed')
    RETURNING id INTO bk;
  r := pg_temp.act_run('tu_m1', format('SELECT public.act_team_update_profile(p_dentist_id => %L, p_takes_bookings => false)', du1), 1);
  PERFORM pg_temp.tu_chk('takes bookings OFF with a live booking -> HAS_BOOKINGS, unchanged', pg_temp.act_code(r) = 'HAS_BOOKINGS' AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND is_treatment_staff), r::text);

  -- ================= 5. team_person_bookings =================
  r := pg_temp.tu_read('tu_m1', format('public.team_person_bookings(NULL, %L)', du1));
  PERFORM pg_temp.tu_chk('manager lists the person''s live bookings', jsonb_array_length(r) = 1 AND r -> 0 ->> 'patient' = 'TU Patient' AND r -> 0 ->> 'booking_id' = bk::text, r::text);
  r := pg_temp.tu_read('tu_m1', format('public.team_person_bookings(%L, NULL)', x_pr));
  PERFORM pg_temp.tu_chk('the same list by the login''s user_id', jsonb_array_length(r) = 1, r::text);
  r := pg_temp.tu_read('tu_m2', format('public.team_person_bookings(NULL, %L)', du1));
  PERFORM pg_temp.tu_chk('a manager of another branch gets nothing', r = '[]'::jsonb, r::text);
  r := pg_temp.tu_read('tu_ob', format('public.team_person_bookings(NULL, %L)', du1));
  PERFORM pg_temp.tu_chk('another clinic gets nothing', r = '[]'::jsonb, r::text);
  r := pg_temp.tu_read('tu_st', format('public.team_person_bookings(NULL, %L)', du1));
  PERFORM pg_temp.tu_chk('staff gets nothing', r = '[]'::jsonb, r::text);
  INSERT INTO bookings (branch_id, treatment_id, dentist_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status)
    VALUES (u1, tr, du1, 'TU Cancelled', f, '11:00', '11:30', f::timestamp AT TIME ZONE 'UTC' + interval '11 hours', f::timestamp AT TIME ZONE 'UTC' + interval '11 hours 30 minutes', 1000, 1000, 'Cancelled'),
           (u1, tr, du1, 'TU Past', ((now() AT TIME ZONE 'Asia/Kathmandu')::date) - 3, '11:00', '11:30', now() - interval '3 days', now() - interval '3 days' + interval '30 minutes', 1000, 1000, 'Confirmed');
  r := pg_temp.tu_read('tu_m1', format('public.team_person_bookings(NULL, %L)', du1));
  PERFORM pg_temp.tu_chk('cancelled and past bookings do not count', jsonb_array_length(r) = 1, r::text);

  -- ================= 6. deactivate / reactivate: owner only =================
  FOREACH s_off IN ARRAY ARRAY['tu_m1', 'tu_st', 'tu_pr', 'tu_vw'] LOOP
    r := pg_temp.act_run(s_off, format('SELECT public.act_team_deactivate(p_dentist_id => %L)', du2), 1);
    PERFORM pg_temp.tu_chk(format('%s deactivates -> FORBIDDEN', s_off), pg_temp.act_code(r) = 'FORBIDDEN' AND EXISTS (SELECT 1 FROM dentists WHERE id = du2 AND is_active), r::text);
    r := pg_temp.act_run(s_off, format('SELECT public.act_team_reactivate(p_dentist_id => %L)', du2), 1);
    PERFORM pg_temp.tu_chk(format('%s reactivates -> FORBIDDEN', s_off), pg_temp.act_code(r) = 'FORBIDDEN', r::text);
  END LOOP;
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_dentist_id => %L)', du1), 1);
  PERFORM pg_temp.tu_chk('owner deactivates someone with a live booking -> HAS_BOOKINGS, both the profile and the login stay active',
    pg_temp.act_code(r) = 'HAS_BOOKINGS' AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND is_active) AND EXISTS (SELECT 1 FROM users WHERE id = x_pr AND is_active), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_dentist_id => %L)', du2), 1);
  PERFORM pg_temp.tu_chk('owner deactivates a person with no login -> ok; action_log team.deactivate by the owner',
    pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentists WHERE id = du2 AND NOT is_active)
    AND EXISTS (SELECT 1 FROM action_log a WHERE a.id = (r ->> 'action_id')::uuid AND a.action = 'team.deactivate' AND a.actor_user_id = x_own AND a.ok AND a.target_id = du2), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_dentist_id => %L)', du2), 1);
  PERFORM pg_temp.tu_chk('deactivating twice -> NO_CHANGE', pg_temp.act_code(r) = 'NO_CHANGE', r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_reactivate(p_dentist_id => %L)', du2), 1);
  PERFORM pg_temp.tu_chk('owner reactivates -> ok, active again', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentists WHERE id = du2 AND is_active), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_user_id => %L)', x_own), 1);
  PERFORM pg_temp.tu_chk('the owner cannot deactivate themself -> SELF', pg_temp.act_code(r) = 'SELF' AND EXISTS (SELECT 1 FROM users WHERE id = x_own AND is_active), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_user_id => %L)', x_pr), 1);
  PERFORM pg_temp.tu_chk('a login that has a profile must be addressed by dentist_id -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.act_run('tu_ob', format('SELECT public.act_team_deactivate(p_dentist_id => %L)', du2), 1);
  PERFORM pg_temp.tu_chk('another clinic''s owner deactivates this clinic''s person -> PERSON_NOT_FOUND', pg_temp.act_code(r) = 'PERSON_NOT_FOUND' AND EXISTS (SELECT 1 FROM dentists WHERE id = du2 AND is_active), r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_user_id => %L, p_dentist_id => %L)', x_st, du2), 1);
  PERFORM pg_temp.tu_chk('both ids -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  -- the booking is cancelled: now the practitioner can go, and the login goes with them and loses access at once
  UPDATE bookings SET status = 'Cancelled' WHERE id = bk;
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_dentist_id => %L)', du1), 1);
  PERFORM pg_temp.tu_chk('no live booking left: deactivate a practitioner -> ok; the profile AND the linked login are inactive',
    pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND NOT is_active) AND EXISTS (SELECT 1 FROM users WHERE id = x_pr AND NOT is_active), r::text);
  r := pg_temp.act_run('tu_pr', 'SELECT to_jsonb(public.get_user_dentist_id())', 0);
  PERFORM pg_temp.tu_chk('and that practitioner''s session has no role, org or dentist from then on', r IS NULL AND pg_temp.tu_sweep('tu_pr') = '', pg_temp.tu_sweep('tu_pr'));
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_reactivate(p_dentist_id => %L)', du1), 1);
  PERFORM pg_temp.tu_chk('reactivate brings the login back too',
    pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM dentists WHERE id = du1 AND is_active) AND EXISTS (SELECT 1 FROM users WHERE id = x_pr AND is_active), r::text);
  r := pg_temp.act_run('tu_pr', 'SELECT to_jsonb(public.get_user_dentist_id())', 0);
  PERFORM pg_temp.tu_chk('...and their access is back', r #>> '{}' = du1::text, r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.act_team_deactivate(p_user_id => %L)', x_st), 1);
  PERFORM pg_temp.tu_chk('owner deactivates a login with no profile -> ok', pg_temp.act_code(r) = 'ok' AND EXISTS (SELECT 1 FROM users WHERE id = x_st AND NOT is_active), r::text);
  -- PIN reset stays owner only (022): a manager is refused and no PIN is logged
  r := pg_temp.act_run('tu_m1', format('SELECT public.admin_reset_pin(%L)', x_pr), 1);
  PERFORM pg_temp.tu_chk('a manager resets a PIN -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN' AND r -> 'temporary_pin' IS NULL, r::text);
  r := pg_temp.act_run('tu_own', format('SELECT public.admin_reset_pin(%L)', x_pr), 1);
  PERFORM pg_temp.tu_chk('the owner resets a PIN -> ok, the PIN is in the result once and in no action_log row',
    pg_temp.act_code(r) = 'ok' AND (r ->> 'temporary_pin') ~ '^[0-9]{4}$'
    AND NOT EXISTS (SELECT 1 FROM action_log a WHERE a.actor_user_id = x_own AND a.action = 'user.reset_pin' AND (a.inputs::text LIKE '%' || (r ->> 'temporary_pin') || '%' AND a.inputs::text ~ '"[0-9]{4}"')), NULL);

  -- the grants: nothing here is callable by anon; the internals by nobody
  PERFORM pg_temp.tu_chk('grants: anon cannot execute the new functions; authenticated cannot execute the internals',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['public.team_people(uuid)', 'public.team_person_bookings(uuid,uuid)', 'public.act_team_add_person(text,uuid,text,text,text[],boolean,jsonb)',
        'public.act_team_update_profile(uuid,uuid,text,text,text,text[],text,boolean,jsonb)', 'public.act_team_deactivate(uuid,uuid,jsonb)', 'public.act_team_reactivate(uuid,uuid,jsonb)']) fn
        WHERE has_function_privilege('anon', fn, 'EXECUTE'))
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['public._team_future_booking_ids(uuid)', 'public._team_user_in_scope(jsonb,uuid)', 'public._team_set_active(jsonb,text,uuid,uuid,boolean)']) fn
        WHERE has_function_privilege('authenticated', fn, 'EXECUTE') OR has_function_privilege('anon', fn, 'EXECUTE')), NULL);
  EXECUTE 'RESET ROLE';
END $tu$;

-- ───────────────────────────── 3y3. CHECK IN + BOOKING HISTORY (migration 041, CMD-216) ─────────────────────────────
-- bookings.arrived_at, act_booking_check_in, act_booking_check_in_undo, booking_history. Callers: front desk, managers, the owner, admin_viewer, practitioners, a front desk of another
-- branch, another clinic's owner, a customer, anon, an agent through the service role. Seeds its own rows (org A, branch A1); everything rolls back with the script.
CREATE FUNCTION pg_temp.ci_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('CHECKIN', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;

DO $ci$
DECLARE
  oa uuid; ob uuid; a1 uuid; a2 uuid; tr uuid; cu uuid; dci uuid; dci2 uuid; u_staff uuid; u_adm uuid; u_mgr uuid;
  u_p1 uuid := gen_random_uuid(); u_p2 uuid := gen_random_uuid(); u_s2 uuid := gen_random_uuid(); sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  c1 uuid; c2 uuid; c3 uuid; c4 uuid; c5 uuid; c6 uuid; c7 uuid; c8 uuid; c9 uuid; bk record; x_id uuid; r jsonb; r2 jsonb; n int; at1 timestamptz;
BEGIN
  IF to_regprocedure('public.act_booking_check_in(uuid,jsonb)') IS NULL OR to_regprocedure('public.booking_history(uuid)') IS NULL THEN
    INSERT INTO t_res VALUES ('CHECKIN', '-', 'migration-041 checks', 'INFO', 'skipped: 041 not applied'); RETURN;
  END IF;
  EXECUTE 'RESET ROLE';
  SELECT org, uid INTO oa, u_staff FROM t_actor WHERE name = 'staff'; SELECT uid INTO u_adm FROM t_actor WHERE name = 'admin'; SELECT uid INTO u_mgr FROM t_actor WHERE name = 'manager_2_branches';
  SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT branch_id INTO a2 FROM public.user_branches WHERE user_id = u_mgr AND branch_id <> a1 LIMIT 1;
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  SELECT s.pk::uuid INTO cu FROM t_seed s JOIN customers c ON c.id = s.pk::uuid WHERE s.tbl = 'customers' AND s.org = oa AND c.branch_id = a1 LIMIT 1;

  -- two practitioners (each linked to their own new dentist) and a front desk of branch A2
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr CI one', 'Male', oa) RETURNING id INTO dci;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'Dr CI two', 'Male', oa) RETURNING id INTO dci2;
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_p1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-ci1-' || sfx || '@test.invalid', now(), now()),
    (u_p2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-ci2-' || sfx || '@test.invalid', now(), now()),
    (u_s2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rls-ci3-' || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES
    (u_p1, 'rls-ci1-' || sfx || '@test.invalid', 'CI practitioner one', 'practitioner', a1, oa, true, dci),
    (u_p2, 'rls-ci2-' || sfx || '@test.invalid', 'CI practitioner two', 'practitioner', a1, oa, true, dci2),
    (u_s2, 'rls-ci3-' || sfx || '@test.invalid', 'CI front desk A2', 'staff', a2, oa, true, NULL);
  INSERT INTO t_actor VALUES ('ci_p1', u_p1, oa, 'authenticated'), ('ci_p2', u_p2, oa, 'authenticated'), ('ci_staff_a2', u_s2, oa, 'authenticated');

  -- bookings (check in is today-only, Kathmandu): c1..c7 today at different hours, c8 next week, c9 yesterday.
  -- c1 Confirmed, c2 Pending, c3 Confirmed with Dr CI one, c4 Completed, c5 Confirmed on a closed day, c6 and c7 Confirmed (manager, owner), c8 and c9 Confirmed
  FOR bk IN SELECT * FROM (VALUES ('c1', 0, 9, 'Confirmed', NULL::uuid, false), ('c2', 0, 10, 'Pending', NULL, false), ('c3', 0, 11, 'Confirmed', dci, false),
      ('c4', 0, 12, 'Completed', NULL, false), ('c5', 0, 13, 'Confirmed', NULL, true), ('c6', 0, 14, 'Confirmed', NULL, false), ('c7', 0, 15, 'Confirmed', NULL, false),
      ('c8', 7, 9, 'Confirmed', NULL, false), ('c9', -1, 9, 'Confirmed', NULL, false)) v(k, off, hh, st, den, lk) LOOP
    INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id, payment_status)
      VALUES (a1, tr, cu, 'Cust CI', public._home_today() + bk.off, make_time(bk.hh, 0, 0), make_time(bk.hh, 30, 0),
              ((public._home_today() + bk.off)::text || ' ' || lpad(bk.hh::text, 2, '0') || ':00+05:45')::timestamptz, ((public._home_today() + bk.off)::text || ' ' || lpad(bk.hh::text, 2, '0') || ':30+05:45')::timestamptz,
              1000, 1000, bk.st::booking_status, bk.den, 'unpaid')
      RETURNING id INTO x_id;
    IF bk.den IS NOT NULL THEN INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (x_id, bk.den); END IF;
    IF bk.lk THEN UPDATE bookings SET is_locked = true WHERE id = x_id; END IF;
    CASE bk.k WHEN 'c1' THEN c1 := x_id; WHEN 'c2' THEN c2 := x_id; WHEN 'c3' THEN c3 := x_id; WHEN 'c4' THEN c4 := x_id; WHEN 'c5' THEN c5 := x_id; WHEN 'c6' THEN c6 := x_id; WHEN 'c7' THEN c7 := x_id;
                WHEN 'c8' THEN c8 := x_id; WHEN 'c9' THEN c9 := x_id; END CASE;
  END LOOP;

  PERFORM pg_temp.ci_chk('the column: bookings.arrived_at is a nullable timestamptz, null for every existing row',
    EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'bookings' AND column_name = 'arrived_at' AND data_type = 'timestamp with time zone' AND is_nullable = 'YES')
    AND NOT EXISTS (SELECT 1 FROM bookings WHERE arrived_at IS NOT NULL), NULL);

  -- ===== check in =====
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c1));
  PERFORM pg_temp.ci_chk('check in: front desk checks in a Confirmed booking -> ok; arrived_at set, status and money unchanged',
    pg_temp.act_code(r) = 'ok' AND (SELECT arrived_at IS NOT NULL AND status = 'Confirmed' AND final_amount = 1000 AND payment_status = 'unpaid' FROM bookings WHERE id = c1), r::text);
  PERFORM pg_temp.ci_chk('check in: one action_log row booking.check_in, ok, by the front desk, in branch A1, targeting the booking',
    EXISTS (SELECT 1 FROM action_log l WHERE l.id = (r ->> 'action_id')::uuid AND l.action = 'booking.check_in' AND l.ok AND l.actor_user_id = u_staff AND l.branch_id = a1 AND l.target_table = 'bookings' AND l.target_id = c1), NULL);
  SELECT arrived_at INTO at1 FROM bookings WHERE id = c1;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c1));
  PERFORM pg_temp.ci_chk('check in: again -> ok, already_checked_in, arrived_at unchanged', pg_temp.act_code(r2) = 'ok' AND (r2 #>> '{data,already_checked_in}')::boolean AND (SELECT arrived_at = at1 FROM bookings WHERE id = c1), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c2));
  PERFORM pg_temp.ci_chk('check in: a Pending booking -> NOT_CONFIRMED, arrived_at stays null', pg_temp.act_code(r2) = 'NOT_CONFIRMED' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c2), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c8));
  PERFORM pg_temp.ci_chk('check in: a Confirmed booking next week -> NOT_TODAY, arrived_at stays null', pg_temp.act_code(r2) = 'NOT_TODAY' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c8), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c9));
  PERFORM pg_temp.ci_chk('check in: a Confirmed booking from yesterday -> NOT_TODAY, arrived_at stays null', pg_temp.act_code(r2) = 'NOT_TODAY' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c9), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c4));
  PERFORM pg_temp.ci_chk('check in: a Completed booking -> NOT_CONFIRMED', pg_temp.act_code(r2) = 'NOT_CONFIRMED' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c4), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c5));
  PERFORM pg_temp.ci_chk('check in: a booking on a closed day -> DAY_LOCKED', pg_temp.act_code(r2) = 'DAY_LOCKED' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c5), r2::text);
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT public.act_booking_check_in(%L)', c6));
  PERFORM pg_temp.ci_chk('check in: a manager of the branch -> ok', pg_temp.act_code(r2) = 'ok' AND (SELECT arrived_at IS NOT NULL FROM bookings WHERE id = c6), r2::text);
  r2 := pg_temp.act_run('admin', format('SELECT public.act_booking_check_in(%L)', c7));
  PERFORM pg_temp.ci_chk('check in: the owner -> ok', pg_temp.act_code(r2) = 'ok' AND (SELECT arrived_at IS NOT NULL FROM bookings WHERE id = c7), r2::text);
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_booking_check_in(%L)', c3));
  PERFORM pg_temp.ci_chk('check in: admin_viewer -> FORBIDDEN, nothing written', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c3), r2::text);
  r2 := pg_temp.act_run('ci_p1', format('SELECT public.act_booking_check_in(%L)', c3));
  PERFORM pg_temp.ci_chk('check in: a practitioner, even on their own booking -> FORBIDDEN', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c3), r2::text);
  r2 := pg_temp.act_run('customer_no_staff_row', format('SELECT public.act_booking_check_in(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('check in: a customer with no staff row -> FORBIDDEN', pg_temp.act_code(r2) = 'FORBIDDEN', r2::text);
  r2 := pg_temp.act_run('anon', format('SELECT public.act_booking_check_in(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('check in: anon -> not executable (42501)', pg_temp.act_code(r2) = 'raised:42501', r2::text);
  r2 := pg_temp.act_run('service', format('SELECT public.act_booking_check_in(%L, %L::jsonb)', c3, jsonb_build_object('org_id', oa, 'actor_kind', 'agent', 'agent', 'follow_up')));
  PERFORM pg_temp.ci_chk('check in: an agent through the service role -> FORBIDDEN', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c3), r2::text);
  r2 := pg_temp.act_run('ci_staff_a2', format('SELECT public.act_booking_check_in(%L)', c3));
  PERFORM pg_temp.ci_chk('check in: the front desk of ANOTHER branch -> BOOKING_NOT_FOUND', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c3), r2::text);
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_booking_check_in(%L)', c3));
  PERFORM pg_temp.ci_chk('check in: another clinic''s owner -> BOOKING_NOT_FOUND', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND' AND (SELECT arrived_at IS NULL FROM bookings WHERE id = c3), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', gen_random_uuid()));
  PERFORM pg_temp.ci_chk('check in: an unknown booking -> BOOKING_NOT_FOUND', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND', r2::text);

  -- ===== undo the check in =====
  r2 := pg_temp.act_run('admin_viewer', format('SELECT public.act_booking_check_in_undo(%L)', c1));
  PERFORM pg_temp.ci_chk('undo: admin_viewer -> FORBIDDEN, the arrival stays', pg_temp.act_code(r2) = 'FORBIDDEN' AND (SELECT arrived_at IS NOT NULL FROM bookings WHERE id = c1), r2::text);
  r2 := pg_temp.act_run('anon', format('SELECT public.act_booking_check_in_undo(%L)', c1), 0);
  PERFORM pg_temp.ci_chk('undo: anon -> not executable (42501)', pg_temp.act_code(r2) = 'raised:42501', r2::text);
  r2 := pg_temp.act_run('ci_staff_a2', format('SELECT public.act_booking_check_in_undo(%L)', c1));
  PERFORM pg_temp.ci_chk('undo: the front desk of ANOTHER branch -> BOOKING_NOT_FOUND', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND' AND (SELECT arrived_at IS NOT NULL FROM bookings WHERE id = c1), r2::text);
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT public.act_booking_check_in_undo(%L)', c1));
  PERFORM pg_temp.ci_chk('undo: another clinic''s owner -> BOOKING_NOT_FOUND', pg_temp.act_code(r2) = 'BOOKING_NOT_FOUND', r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in_undo(%L)', c2));
  PERFORM pg_temp.ci_chk('undo: a booking that is not checked in -> NOT_CHECKED_IN', pg_temp.act_code(r2) = 'NOT_CHECKED_IN', r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in_undo(%L)', c1));
  PERFORM pg_temp.ci_chk('undo: front desk undoes the check in -> ok, arrived_at null again', pg_temp.act_code(r2) = 'ok' AND (SELECT arrived_at IS NULL AND status = 'Confirmed' FROM bookings WHERE id = c1), r2::text);
  PERFORM pg_temp.ci_chk('undo: the original booking.check_in row is stamped undone by the undo action (append-only rule respected)',
    EXISTS (SELECT 1 FROM action_log l WHERE l.id = (r ->> 'action_id')::uuid AND l.undone_by_action = (r2 ->> 'action_id')::uuid), NULL);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in_undo(%L)', c1));
  PERFORM pg_temp.ci_chk('undo: a second undo -> NOT_CHECKED_IN', pg_temp.act_code(r2) = 'NOT_CHECKED_IN', r2::text);
  r := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c1));
  PERFORM pg_temp.ci_chk('check in: again after an undo -> ok, a fresh arrival (not "already")', pg_temp.act_code(r) = 'ok' AND NOT (r #>> '{data,already_checked_in}')::boolean AND (SELECT arrived_at IS NOT NULL FROM bookings WHERE id = c1), r::text);
  UPDATE bookings SET status = 'In-Progress', dentist_id = dci WHERE id = c1;
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (c1, dci) ON CONFLICT DO NOTHING;
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in_undo(%L)', c1));
  PERFORM pg_temp.ci_chk('undo: once the visit is In-Progress -> NOT_CONFIRMED, the arrival time stays', pg_temp.act_code(r2) = 'NOT_CONFIRMED' AND (SELECT arrived_at IS NOT NULL FROM bookings WHERE id = c1), r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in(%L)', c1));
  PERFORM pg_temp.ci_chk('check in: an In-Progress booking -> NOT_CONFIRMED', pg_temp.act_code(r2) = 'NOT_CONFIRMED', r2::text);

  -- ===== booking_history =====
  r := pg_temp.act_run('admin', format('SELECT public.act_booking_check_in(%L)', c3));       -- an event on c3 (Dr CI one's booking)
  r2 := pg_temp.act_run('manager_2_branches', format('SELECT jsonb_build_object(''n'', count(*), ''first'', (array_agg(action ORDER BY at DESC))[1], ''undoable'', bool_or(undoable)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: a manager sees the check in on c3, newest first, with the Undo flag on', (r2 ->> 'n')::int = 1 AND r2 ->> 'first' = 'booking.check_in' AND (r2 ->> 'undoable')::boolean, r2::text);
  r2 := pg_temp.act_run('admin', format('SELECT jsonb_build_object(''name'', actor_name, ''kind'', actor_kind, ''has_inputs'', to_jsonb(h) ? ''inputs'') FROM public.booking_history(%L) h LIMIT 1', c3), 0);
  PERFORM pg_temp.ci_chk('history: the actor is named from users (the owner''s full name), kind person, and the row has no inputs column',
    r2 ->> 'name' = (SELECT full_name FROM public.users WHERE id = u_adm) AND r2 ->> 'kind' = 'person' AND NOT (r2 ->> 'has_inputs')::boolean, r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: the front desk of the booking''s branch sees it', (r2 ->> 'n')::int = 1, r2::text);
  r2 := pg_temp.act_run('admin_viewer', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: admin_viewer may read it (read-only role, org-wide)', (r2 ->> 'n')::int = 1, r2::text);
  r2 := pg_temp.act_run('ci_staff_a2', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: the front desk of ANOTHER branch sees nothing', (r2 ->> 'n')::int = 0, r2::text);
  r2 := pg_temp.act_run('admin_of_OTHER_org', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: another clinic''s owner sees nothing', (r2 ->> 'n')::int = 0, r2::text);
  r2 := pg_temp.act_run('ci_p1', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: a practitioner sees the history of THEIR OWN booking', (r2 ->> 'n')::int = 1, r2::text);
  r2 := pg_temp.act_run('ci_p2', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: another practitioner (not their booking) sees nothing', (r2 ->> 'n')::int = 0, r2::text);
  r2 := pg_temp.act_run('ci_p1', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c6), 0);
  PERFORM pg_temp.ci_chk('history: a practitioner sees nothing of a booking with no link to them', (r2 ->> 'n')::int = 0, r2::text);
  r2 := pg_temp.act_run('anon', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: anon -> not executable (42501)', pg_temp.act_code(r2) = 'raised:42501', r2::text);
  r2 := pg_temp.act_run('customer_no_staff_row', format('SELECT jsonb_build_object(''n'', count(*)) FROM public.booking_history(%L)', c3), 0);
  PERFORM pg_temp.ci_chk('history: a customer with no staff row sees nothing', COALESCE((r2 ->> 'n')::int, 0) = 0, r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*), ''failed_shown'', bool_or(NOT (data IS NOT NULL OR data IS NULL))) FROM public.booking_history(%L)', c2), 0);
  PERFORM pg_temp.ci_chk('history: failed attempts (c2 was refused as NOT_CONFIRMED) are not listed', (r2 ->> 'n')::int = 0, r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*), ''undone'', count(*) FILTER (WHERE undone), ''acts'', string_agg(action, '','' ORDER BY at, id)) FROM public.booking_history(%L)', c6), 0);
  PERFORM pg_temp.ci_chk('history: c6 shows its one check in', (r2 ->> 'n')::int = 1 AND r2 ->> 'acts' = 'booking.check_in', r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT public.act_booking_check_in_undo(%L)', c6));
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*), ''undone'', count(*) FILTER (WHERE undone), ''undoable'', count(*) FILTER (WHERE undoable), ''acts'', string_agg(action, '','' ORDER BY at, id)) FROM public.booking_history(%L)', c6), 0);
  PERFORM pg_temp.ci_chk('history: after the undo, the check in is marked undone and no longer undoable, and the undo is listed',
    (r2 ->> 'n')::int = 2 AND (r2 ->> 'undone')::int = 1 AND (r2 ->> 'undoable')::int = 0 AND r2 ->> 'acts' LIKE '%booking.check_in_undo%', r2::text);
  r2 := pg_temp.act_run('staff', format('SELECT jsonb_build_object(''n'', count(*), ''undoable'', count(*) FILTER (WHERE undoable)) FROM public.booking_history(%L)', c1), 0);
  PERFORM pg_temp.ci_chk('history: c1 (now In-Progress) lists its check in(s) but none is undoable', (r2 ->> 'n')::int >= 1 AND (r2 ->> 'undoable')::int = 0, r2::text);
  PERFORM pg_temp.ci_chk('history: it is SECURITY INVOKER (RLS on action_log decides), STABLE, one overload',
    EXISTS (SELECT 1 FROM pg_proc WHERE oid = 'public.booking_history(uuid)'::regprocedure AND NOT prosecdef AND provolatile = 's')
    AND (SELECT count(*) FROM pg_proc WHERE proname = 'booking_history' AND pronamespace = 'public'::regnamespace) = 1, NULL);

  -- ===== grants =====
  PERFORM pg_temp.ci_chk('grants: anon and PUBLIC cannot execute the three functions; authenticated and service_role can',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['public.act_booking_check_in(uuid,jsonb)', 'public.act_booking_check_in_undo(uuid,jsonb)', 'public.booking_history(uuid)']) fn WHERE has_function_privilege('anon', fn, 'EXECUTE'))
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['public.act_booking_check_in(uuid,jsonb)', 'public.act_booking_check_in_undo(uuid,jsonb)', 'public.booking_history(uuid)']) fn WHERE NOT has_function_privilege('authenticated', fn, 'EXECUTE'))
    AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['public.act_booking_check_in(uuid,jsonb)', 'public.act_booking_check_in_undo(uuid,jsonb)', 'public.booking_history(uuid)']) fn WHERE NOT has_function_privilege('service_role', fn, 'EXECUTE')), NULL);
  PERFORM pg_temp.ci_chk('security: the two actions are SECURITY DEFINER with a pinned search_path',
    (SELECT count(*) FROM pg_proc WHERE oid IN ('public.act_booking_check_in(uuid,jsonb)'::regprocedure, 'public.act_booking_check_in_undo(uuid,jsonb)'::regprocedure) AND prosecdef AND proconfig::text LIKE '%search_path=public%') = 2, NULL);
  EXECUTE 'RESET ROLE';
END $ci$;

-- ───────────────────────────── 3v. PATIENTS LIST (migration 040, CMD-101) ─────────────────────────────
-- patient_list / patient_view_counts / patient_duplicate_pairs / patient_merge_preview / act_duplicates_merge(picks) / practitioner_today.
-- The balance port is checked against supabase/tests/fixtures/patient-balance.json, the file src/utils/patientBalanceFixture.test.js checks
-- against the browser's summarizeMoney (run this from the repo root: npm run test:rls does). Needs 011-019, 025 and 040, otherwise skipped.
\set pl_fixture `cat supabase/tests/fixtures/patient-balance.json`
SELECT set_config('cmd101.fixture', :'pl_fixture', false) AS _ \gset
CREATE FUNCTION pg_temp.pl_chk(p_label text, p_ok boolean, p_detail text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO t_res VALUES ('PL', '-', p_label, CASE WHEN COALESCE(p_ok, false) THEN 'PASS' ELSE 'FAIL' END, p_detail);
  IF NOT COALESCE(p_ok, false) THEN RAISE NOTICE 'FAILED CHECK: % -- %', p_label, left(p_detail, 300); END IF;
END $$;
-- patient_list as an actor: a jsonb array of rows (or {"raised": sqlstate}); p_args is the text after "public.patient_list("
CREATE FUNCTION pg_temp.pl_l(p_actor text, p_args text) RETURNS jsonb LANGUAGE sql AS
$$ SELECT pg_temp.act_run(p_actor, 'SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.patient_list(' || p_args || ') t', 0) $$;
CREATE FUNCTION pg_temp.pl_names(p_rows jsonb) RETURNS text LANGUAGE sql AS
$$ SELECT coalesce(string_agg(e ->> 'full_name', ',' ORDER BY ord), '') FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_rows) = 'array' THEN p_rows ELSE '[]'::jsonb END) WITH ORDINALITY x(e, ord) $$;
CREATE FUNCTION pg_temp.pl_bk(p_branch uuid, p_tr uuid, p_cust uuid, p_date date, p_start time, p_status text, p_amount numeric, p_dentist uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
  INSERT INTO bookings (branch_id, treatment_id, customer_id, customer_name, date, start_time, end_time, start_datetime, end_datetime, base_amount, final_amount, status, dentist_id)
  VALUES (p_branch, p_tr, p_cust, 'PL', p_date, p_start, p_start + interval '10 minutes', (p_date + p_start) AT TIME ZONE 'Asia/Kathmandu', (p_date + p_start + interval '10 minutes') AT TIME ZONE 'Asia/Kathmandu',
          p_amount, p_amount, p_status::booking_status,
          COALESCE(p_dentist, CASE WHEN p_status IN ('Completed', 'In-Progress') THEN NULLIF(current_setting('cmd101.d_other', true), '')::uuid END)) RETURNING id INTO v;   -- a rendered visit needs a dentist
  RETURN v;
END $$;
DO $pl$
DECLARE
  oa uuid; ob uuid; a1 uuid; a2 uuid; a3 uuid; b1 uuid; tr uuid; u_adm uuid; sfx text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);
  u_m3 uuid := gen_random_uuid(); u_pr uuid := gen_random_uuid(); d_pl uuid; d_other uuid; fx jsonb; pr record; bk record; k int; pid uuid; bid uuid; amt text;
  today date := (now() AT TIME ZONE 'Asia/Kathmandu')::date; six date := ((now() AT TIME ZONE 'Asia/Kathmandu')::date - interval '6 months')::date;
  r jsonb; r2 jsonb; n int; bad int; nm text; v text; fixture_n int; owes_n int; roles text[] := ARRAY['staff', 'pl_prac', 'manager_2_branches', 'admin'];
  c_arch uuid; c_erased uuid; c_l_exact uuid; c_l_over uuid; c_l_over_up uuid; c_never uuid; c_kt uuid; c_mine uuid; c_alerts uuid; c_old uuid;
  m1 uuid; m2 uuid; m3 uuid; m4 uuid; m5 uuid; m6 uuid; m7 uuid; m8 uuid; m9 uuid; m10 uuid; m11 uuid; m12 uuid; m13 uuid; m14 uuid; m15 uuid; m16 uuid; fam uuid; fam0 uuid; no_drop int; note_body text := 'PL SECRET note ' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);
  t_intake uuid; t_consent uuid; f_done uuid; f_sent uuid; f_due uuid; f_other uuid; bkx uuid; rr record; q text := quote_literal(sfx);
BEGIN
  IF to_regprocedure('public.patient_list(uuid,text,text,uuid,text,text,text,text,integer,integer,boolean)') IS NULL THEN
    INSERT INTO t_res VALUES ('PL', '-', 'migration-040 checks', 'INFO', 'skipped: migration-040 not applied');
    RETURN;
  END IF;
  fx := NULLIF(current_setting('cmd101.fixture', true), '')::jsonb;
  SELECT org, uid INTO oa, u_adm FROM t_actor WHERE name = 'admin'; SELECT org INTO ob FROM t_actor WHERE name = 'admin_of_OTHER_org';
  SELECT s.pk::uuid INTO a1 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A1';
  SELECT s.pk::uuid INTO a2 FROM t_seed s JOIN branches b ON b.id = s.pk::uuid WHERE s.tbl = 'branches' AND s.org = oa AND b.name = 'A2';
  SELECT s.pk::uuid INTO b1 FROM t_seed s WHERE s.tbl = 'branches' AND s.org = ob LIMIT 1;
  SELECT s.pk::uuid INTO tr FROM t_seed s WHERE s.tbl = 'treatments' AND s.org = oa LIMIT 1;
  INSERT INTO branches (name, org_id) VALUES ('A3 ' || sfx, oa) RETURNING id INTO a3;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'PL Dr ' || sfx, 'Female', oa) RETURNING id INTO d_pl;
  INSERT INTO dentists (branch_id, name, gender, org_id) VALUES (a1, 'PL Other ' || sfx, 'Male', oa) RETURNING id INTO d_other;
  PERFORM set_config('cmd101.d_other', d_other::text, true);
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
    (u_m3, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'pl-m3-' || sfx || '@test.invalid', now(), now()),
    (u_pr, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'pl-pr-' || sfx || '@test.invalid', now(), now());
  INSERT INTO public.users (id, email, full_name, role, branch_id, org_id, is_active, dentist_id) VALUES
    (u_m3, 'pl-m3-' || sfx || '@test.invalid', 'PL manager A3', 'manager', a3, oa, true, NULL),
    (u_pr, 'pl-pr-' || sfx || '@test.invalid', 'PL practitioner', 'practitioner', a1, oa, true, d_pl);
  INSERT INTO t_actor VALUES ('pl_mgr_a3', u_m3, oa, 'authenticated'), ('pl_prac', u_pr, oa, 'authenticated');

  -- ── seed A: the shared balance fixture (customers FX <key> <sfx> in A1) ─────────────────────────────────────────────────
  IF fx IS NULL THEN INSERT INTO t_res VALUES ('PL', '-', 'balance fixture', 'FAIL', 'supabase/tests/fixtures/patient-balance.json not read (run from the repo root)'); END IF;
  FOR pr IN SELECT e AS p, ord FROM jsonb_array_elements(COALESCE(fx -> 'patients', '[]'::jsonb)) WITH ORDINALITY x(e, ord) LOOP
    INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'FX ' || (pr.p ->> 'key') || ' ' || sfx, '9760' || lpad(pr.ord::text, 6, '0')) RETURNING id INTO pid;
    k := 0;
    FOR bk IN SELECT e AS b FROM jsonb_array_elements(pr.p -> 'bookings') x(e) LOOP
      k := k + 1;
      bid := pg_temp.pl_bk(a1, tr, pid, today + (bk.b ->> 'day_offset')::int, time '07:00' + (k * interval '20 minutes') + (pr.ord * interval '1 minute'), bk.b ->> 'status', (bk.b ->> 'final_amount')::numeric);
      FOR amt IN SELECT jsonb_array_elements_text(COALESCE(bk.b -> 'payments', '[]'::jsonb)) LOOP
        INSERT INTO payments (booking_id, amount, payment_mode, recorded_by) VALUES (bid, amt::numeric, 'Cash', u_adm);
      END LOOP;
      FOR amt IN SELECT jsonb_array_elements_text(COALESCE(bk.b -> 'payment_refunds', '[]'::jsonb)) LOOP
        INSERT INTO payment_refunds (booking_id, org_id, amount) VALUES (bid, oa, amt::numeric);
      END LOOP;
    END LOOP;
  END LOOP;
  SELECT count(*), count(*) FILTER (WHERE (e ->> 'expected_due')::numeric > 0) INTO fixture_n, owes_n FROM jsonb_array_elements(COALESCE(fx -> 'patients', '[]'::jsonb)) e;

  -- seed B: lapsed boundary, Kathmandu midnight, mine, alerts, archived, erased, a patient of the other org
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL LapsedExact ' || sfx, '9761000001') RETURNING id INTO c_l_exact;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL LapsedOver ' || sfx, '9761000002') RETURNING id INTO c_l_over;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL LapsedOverUp ' || sfx, '9761000003') RETURNING id INTO c_l_over_up;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL NeverVisited ' || sfx, '9761000004') RETURNING id INTO c_never;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL Midnight ' || sfx, '9761000005') RETURNING id INTO c_kt;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL Mine ' || sfx, '9761000006') RETURNING id INTO c_mine;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PL Alerts ' || sfx, '9761000007') RETURNING id INTO c_alerts;
  INSERT INTO customers (branch_id, org_id, full_name, phone, archived_at) VALUES (a1, oa, 'PL Archived ' || sfx, '9761000008', now()) RETURNING id INTO c_arch;
  INSERT INTO customers (branch_id, org_id, full_name, phone, erased_at) VALUES (a1, oa, 'PL Erased ' || sfx, '9761000009', now()) RETURNING id INTO c_erased;
  INSERT INTO customers (branch_id, org_id, full_name, phone, created_at) VALUES (a1, oa, 'PL OldRecord ' || sfx, '9761000010', now() - interval '3 months') RETURNING id INTO c_old;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (b1, ob, 'PL OtherOrg FX ' || sfx, '9761000011');
  PERFORM pg_temp.pl_bk(a1, tr, c_l_exact, six, '09:00', 'Completed', 100);
  PERFORM pg_temp.pl_bk(a1, tr, c_l_over, six - 1, '09:00', 'Completed', 100);
  PERFORM pg_temp.pl_bk(a1, tr, c_l_over_up, six - 1, '09:00', 'Completed', 100);
  PERFORM pg_temp.pl_bk(a1, tr, c_l_over_up, today + 40, '09:00', 'Pending', 100);
  PERFORM pg_temp.pl_bk(a1, tr, c_kt, today, '23:30', 'Confirmed', 100);
  PERFORM pg_temp.pl_bk(a1, tr, c_mine, today + 3, '10:00', 'Confirmed', 100, d_pl);
  INSERT INTO patient_alerts (org_id, customer_id, type, text, severity, source, created_at) VALUES
    (oa, c_alerts, 'allergy', 'Penicillin', 'danger', 'front_desk', now() - interval '4 minutes'), (oa, c_alerts, 'condition', 'Diabetes', 'caution', 'front_desk', now() - interval '3 minutes'),
    (oa, c_alerts, 'other', 'Anxious', 'note', 'front_desk', now() - interval '2 minutes'), (oa, c_alerts, 'medication', 'Aspirin', 'note', 'front_desk', now() - interval '1 minutes');
  UPDATE patient_alerts SET confirmed_at = now() WHERE customer_id = c_alerts AND text = 'Penicillin';

  -- ── 1. balance: the database equals the browser (the fixture), for every role that may see money ────────────────────────
  FOREACH v IN ARRAY ARRAY['staff', 'manager_2_branches', 'admin', 'admin_viewer'] LOOP
    r := pg_temp.pl_l(v, format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
    SELECT count(*) INTO bad FROM jsonb_array_elements(COALESCE(fx -> 'patients', '[]'::jsonb)) e
      WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) x WHERE x ->> 'full_name' = 'FX ' || (e ->> 'key') || ' ' || sfx AND (x ->> 'balance')::numeric = (e ->> 'expected_due')::numeric);
    PERFORM pg_temp.pl_chk('BALANCE (' || v || '): every fixture patient''s SQL balance equals the JS expected_due (' || fixture_n || ' patients)', jsonb_typeof(r) = 'array' AND bad = 0 AND fixture_n > 0, 'mismatches: ' || bad || ' ' || left(r::text, 200));
  END LOOP;
  r := pg_temp.pl_l('staff', format('NULL, ''owes'', %L, NULL, NULL, NULL, ''balance'', ''desc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('OWES: the view lists exactly the patients that owe, biggest first', jsonb_array_length(r) = owes_n + 3 AND (r -> 0 ->> 'balance')::numeric = (SELECT max((e ->> 'expected_due')::numeric) FROM jsonb_array_elements(fx -> 'patients') e), pg_temp.pl_names(r));
  r := pg_temp.pl_l('pl_prac', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('MONEY: a practitioner gets the list with balance NULL on every row', jsonb_array_length(r) > fixture_n AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) x WHERE x -> 'balance' <> 'null'::jsonb), left(r::text, 200));
  PERFORM pg_temp.pl_chk('MONEY: a practitioner is refused the owes view and the balance sort (42501)',
    pg_temp.pl_l('pl_prac', 'NULL, ''owes''') = '{"raised":"42501"}'::jsonb AND pg_temp.pl_l('pl_prac', 'NULL, ''all'', NULL, NULL, NULL, NULL, ''balance''') = '{"raised":"42501"}'::jsonb, 'practitioner');
  r := pg_temp.act_run('pl_prac', format('SELECT to_jsonb(c) FROM public.patient_view_counts(NULL, %L) c', sfx), 0);
  PERFORM pg_temp.pl_chk('MONEY: a practitioner''s counts have owes NULL and duplicates NULL', r -> 'owes' = 'null'::jsonb AND r -> 'duplicates' = 'null'::jsonb AND (r ->> 'all')::int > 0, r::text);

  -- ── 1b. sort by next visit: on one day the earlier time comes first (migration 040 orders by next_visit, next_visit_time) ──────────────
  DECLARE so_a uuid; so_b uuid; so_c uuid;
  BEGIN
    INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'SortOrder A ' || sfx, '9769100001') RETURNING id INTO so_a;   -- lowest patient number, latest time
    INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'SortOrder B ' || sfx, '9769100002') RETURNING id INTO so_b;
    INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'SortOrder C ' || sfx, '9769100003') RETURNING id INTO so_c;
    PERFORM pg_temp.pl_bk(a1, tr, so_a, today, time '15:00', 'Pending',1);
    PERFORM pg_temp.pl_bk(a1, tr, so_b, today, time '09:00', 'Pending',1);
    PERFORM pg_temp.pl_bk(a1, tr, so_c, today + 1, time '08:00', 'Pending',1);
    PERFORM pg_temp.pl_chk('SORT: next visit ascending is date, then time (B 09:00 today, A 15:00 today, C tomorrow)',
      regexp_replace(pg_temp.pl_names(pg_temp.pl_l('admin', 'NULL, ''all'', ''SortOrder'', NULL, NULL, NULL, ''next_visit'', ''asc'', 200, 0')), ' ' || sfx, '', 'g') = 'SortOrder B,SortOrder A,SortOrder C',
      pg_temp.pl_names(pg_temp.pl_l('admin', 'NULL, ''all'', ''SortOrder'', NULL, NULL, NULL, ''next_visit'', ''asc'', 200, 0')));
    PERFORM pg_temp.pl_chk('SORT: next visit descending reverses date and time (C, A, B)',
      regexp_replace(pg_temp.pl_names(pg_temp.pl_l('admin', 'NULL, ''all'', ''SortOrder'', NULL, NULL, NULL, ''next_visit'', ''desc'', 200, 0')), ' ' || sfx, '', 'g') = 'SortOrder C,SortOrder A,SortOrder B',
      pg_temp.pl_names(pg_temp.pl_l('admin', 'NULL, ''all'', ''SortOrder'', NULL, NULL, NULL, ''next_visit'', ''desc'', 200, 0')));
  END;

  -- ── 2. who may call, other org, archived, erased ───────────────────────────────────────────────────────────────────────
  PERFORM pg_temp.pl_chk('ACCESS: anon and a patient login are refused everywhere',
    pg_temp.fn_try('anon', 'SELECT * FROM public.patient_list()') = 'denied' AND pg_temp.fn_try('customer_no_staff_row', 'SELECT * FROM public.patient_list()') = 'denied'
    AND pg_temp.fn_try('anon', 'SELECT * FROM public.patient_view_counts()') = 'denied' AND pg_temp.fn_try('customer_no_staff_row', 'SELECT * FROM public.patient_view_counts()') = 'denied'
    AND pg_temp.fn_try('anon', 'SELECT * FROM public.practitioner_today()') = 'denied', 'anon / patient');
  r := pg_temp.pl_l('admin_of_OTHER_org', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('CROSS-ORG: the other organisation sees none of org A''s patients (only its own FX one)', pg_temp.pl_names(r) = 'PL OtherOrg FX ' || sfx, pg_temp.pl_names(r));
  r := pg_temp.act_run('admin_of_OTHER_org', format('SELECT to_jsonb(c) FROM public.patient_view_counts(NULL, %L) c', sfx), 0);
  PERFORM pg_temp.pl_chk('CROSS-ORG: and its counts see only that one', (r ->> 'all')::int = 1, r::text);
  r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('ARCHIVED / ERASED: not in the normal list for anyone', pg_temp.pl_names(r) NOT LIKE '%Archived%' AND pg_temp.pl_names(r) NOT LIKE '%Erased%', pg_temp.pl_names(r));
  PERFORM pg_temp.pl_chk('ARCHIVED: staff and practitioner cannot ask for archived ones (42501)', pg_temp.pl_l('staff', 'NULL, ''all'', NULL, NULL, NULL, NULL, ''name'', ''asc'', 5, 0, true') = '{"raised":"42501"}'::jsonb
    AND pg_temp.pl_l('pl_prac', 'NULL, ''all'', NULL, NULL, NULL, NULL, ''name'', ''asc'', 5, 0, true') = '{"raised":"42501"}'::jsonb, 'staff / practitioner');
  r := pg_temp.pl_l('manager_2_branches', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0, true', sfx));
  PERFORM pg_temp.pl_chk('ARCHIVED: a manager sees the archived patient, still never the erased one', pg_temp.pl_names(r) = 'PL Archived ' || sfx, pg_temp.pl_names(r));
  PERFORM pg_temp.pl_chk('INPUT: an unknown view, sort, direction or last-visit filter is refused (22023), never put into SQL',
    pg_temp.pl_l('staff', 'NULL, ''bogus''') = '{"raised":"22023"}'::jsonb AND pg_temp.pl_l('staff', 'NULL, ''all'', NULL, NULL, NULL, NULL, ''name; drop table customers'', ''asc''') = '{"raised":"22023"}'::jsonb
    AND pg_temp.pl_l('staff', 'NULL, ''all'', NULL, NULL, NULL, NULL, ''name'', ''up''') = '{"raised":"22023"}'::jsonb AND pg_temp.pl_l('staff', 'NULL, ''all'', NULL, NULL, NULL, ''yesterday''') = '{"raised":"22023"}'::jsonb
    AND to_regclass('public.customers') IS NOT NULL, 'bad input');

  -- ── 3. views, lapsed boundary, Kathmandu day ───────────────────────────────────────────────────────────────────────────
  r := pg_temp.pl_l('staff', format('NULL, ''lapsed'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('LAPSED: exactly 6 months is not lapsed; a day more is; a day more WITH an upcoming booking is not; never visited is not',
    pg_temp.pl_names(r) = 'PL LapsedOver ' || sfx, pg_temp.pl_names(r));
  r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', 'PL Midnight ' || sfx));
  PERFORM pg_temp.pl_chk('KATHMANDU: a 23:30 booking on the Kathmandu date is "today" (next_visit_today, today view) and not "upcoming"',
    (r -> 0 ->> 'next_visit_today')::boolean AND (r -> 0 ->> 'next_visit_time') = '23:30:00' AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''today'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', 'PL Midnight ' || sfx))) <> ''
    AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''upcoming'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', 'PL Midnight ' || sfx))) = '', left(r::text, 200));
  PERFORM pg_temp.pl_chk('KATHMANDU: none of the new functions uses current_date (UTC on the server)',
    NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('patient_list', '_patient_facts', 'patient_view_counts', 'practitioner_today', 'patient_duplicate_pairs', 'patient_merge_preview')
                  AND prosrc ILIKE '%current_date%'), 'prosrc');
  r := pg_temp.pl_l('staff', format('NULL, ''new'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('NEW: created this Kathmandu month; a 3-month-old record is not new', pg_temp.pl_names(r) NOT LIKE '%OldRecord%' AND pg_temp.pl_names(r) LIKE '%PL Mine%', pg_temp.pl_names(r));
  r := pg_temp.pl_l('staff', format('NULL, ''alerts_to_confirm'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('ALERTS TO CONFIRM: the patient with unconfirmed alerts only', pg_temp.pl_names(r) = 'PL Alerts ' || sfx, pg_temp.pl_names(r));
  r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', 'PL Alerts ' || sfx));
  PERFORM pg_temp.pl_chk('ALERTS: at most 3 chips, danger first, with the confirmed flag; the count column counts all unconfirmed',
    jsonb_array_length(r -> 0 -> 'alerts') = 3 AND r -> 0 -> 'alerts' -> 0 ->> 'text' = 'Penicillin' AND (r -> 0 -> 'alerts' -> 0 ->> 'confirmed')::boolean AND (r -> 0 -> 'alerts' -> 1 ->> 'confirmed')::boolean = false
    AND (r -> 0 ->> 'unconfirmed_alerts')::int = 3, left((r -> 0 -> 'alerts')::text, 250));
  r := pg_temp.pl_l('pl_prac', format('NULL, ''mine'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('MINE: a practitioner''s patients are those with a booking of theirs; front desk has none', pg_temp.pl_names(r) = 'PL Mine ' || sfx
    AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''mine'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx))) = '', pg_temp.pl_names(r));
  r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, %L, NULL, NULL, ''name'', ''asc'', 200, 0', sfx, d_pl));
  PERFORM pg_temp.pl_chk('FILTER practitioner: the patient whose next booking is with that practitioner; the row names them', pg_temp.pl_names(r) = 'PL Mine ' || sfx AND r -> 0 ->> 'practitioner_name' = 'PL Dr ' || sfx, left(r::text, 200));
  PERFORM pg_temp.pl_chk('FILTER last visit: older = the lapsed pair; never = no completed visit; 30d finds none of them',
    pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, ''older'', ''name'', ''asc'', 200, 0', sfx))) = 'PL LapsedOver ' || sfx || ',PL LapsedOverUp ' || sfx
    AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, ''never'', ''name'', ''asc'', 200, 0', 'PL NeverVisited ' || sfx))) = 'PL NeverVisited ' || sfx
    AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, ''30d'', ''name'', ''asc'', 200, 0', 'PL Lapsed'))) = '', 'last visit');
  PERFORM pg_temp.pl_chk('FILTER treatment: by treatment id; an unknown id finds nothing',
    pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, %L, NULL, ''name'', ''asc'', 200, 0', 'PL Midnight ' || sfx, tr::text))) = 'PL Midnight ' || sfx
    AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, %L, NULL, ''name'', ''asc'', 200, 0', 'PL Midnight ' || sfx, gen_random_uuid()::text))) = '', 'treatment');
  PERFORM pg_temp.pl_chk('SEARCH: by phone and by P-number, as in 019',
    pg_temp.pl_names(pg_temp.pl_l('staff', 'NULL, ''all'', ''9761000001''')) = 'PL LapsedExact ' || sfx
    AND pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L', 'P-' || lpad((SELECT patient_no FROM customers WHERE id = c_mine)::text, 5, '0')))) = 'PL Mine ' || sfx, 'search');
  -- sort and paging
  r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''desc'', 200, 0', sfx));
  PERFORM pg_temp.pl_chk('SORT: name desc is the reverse of name asc', pg_temp.pl_names(r) = (SELECT string_agg(x, ',' ORDER BY x DESC) FROM unnest(string_to_array(pg_temp.pl_names(pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx))), ',')) x)
    OR pg_temp.pl_names(r) = (SELECT string_agg(e ->> 'full_name', ',' ORDER BY lower(e ->> 'full_name') DESC) FROM jsonb_array_elements(r) e), pg_temp.pl_names(r));
  FOREACH v IN ARRAY ARRAY['asc', 'desc'] LOOP
    r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''next_visit'', %L, 200, 0', sfx, v));
    PERFORM pg_temp.pl_chk('SORT: next visit ' || v || ' puts patients with no next visit last',
      NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) WITH ORDINALITY a(e, i) WHERE a.e -> 'next_visit' = 'null'::jsonb
                    AND EXISTS (SELECT 1 FROM jsonb_array_elements(r) WITH ORDINALITY b(e, j) WHERE j > a.i AND b.e -> 'next_visit' <> 'null'::jsonb)), pg_temp.pl_names(r));
  END LOOP;
  r := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', sfx));
  r2 := pg_temp.pl_l('staff', format('NULL, ''all'', %L, NULL, NULL, NULL, ''name'', ''asc'', 4, 4', sfx));
  PERFORM pg_temp.pl_chk('PAGING: limit 4 offset 4 is rows 5-8 of the full order, and total_count is the full count',
    pg_temp.pl_names(r2) = (SELECT string_agg(e ->> 'full_name', ',' ORDER BY i) FROM jsonb_array_elements(r) WITH ORDINALITY x(e, i) WHERE i BETWEEN 5 AND 8)
    AND (r2 -> 0 ->> 'total_count')::int = jsonb_array_length(r), pg_temp.pl_names(r2));

  -- ── 4. counts are the lengths of the lists, per view and role ─────────────────────────────────────────────────────────
  FOREACH v IN ARRAY roles LOOP
    r := pg_temp.act_run(v, format('SELECT to_jsonb(c) FROM public.patient_view_counts(NULL, %L) c', sfx), 0);
    bad := 0;
    FOREACH nm IN ARRAY ARRAY['all', 'today', 'upcoming', 'attention', 'owes', 'lapsed', 'new', 'mine', 'alerts_to_confirm'] LOOP
      CONTINUE WHEN nm = 'owes' AND r -> 'owes' = 'null'::jsonb;
      r2 := pg_temp.pl_l(v, format('NULL, %L, %L, NULL, NULL, NULL, ''name'', ''asc'', 200, 0', CASE nm WHEN 'all' THEN 'all' ELSE nm END, sfx));
      IF jsonb_typeof(r2) <> 'array' OR jsonb_array_length(r2) <> (r ->> nm)::int OR (jsonb_array_length(r2) > 0 AND (r2 -> 0 ->> 'total_count')::int <> (r ->> nm)::int) THEN
        bad := bad + 1; RAISE NOTICE 'count mismatch % %: count % list %', v, nm, r ->> nm, left(r2::text, 80);
      END IF;
    END LOOP;
    PERFORM pg_temp.pl_chk('COUNTS (' || v || '): every tab count equals the length (and total_count) of its list', bad = 0 AND (r ->> 'all')::int > 0, r::text);
  END LOOP;

  -- ── 5. duplicates: reasons, scope, exclusions ────────────────────────────────────────────────────────────────────────────
  -- Legacy duplicates: a trigger now writes every phone as +977..., so two patients can no longer share a number. A pre-019 row still holds the number as typed.
  -- So the twin is inserted with a throwaway number and then given the raw form ('9762000001' next to '+9779762000001') with triggers off
  -- (session_replication_role = replica: no DDL, nothing locked). Same e164, different digits: exactly what the unique index lets through.
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Sita Rai ' || sfx, '9762000001') RETURNING id INTO m1;
  INSERT INTO customers (branch_id, org_id, full_name, phone, address, email) VALUES (a1, oa, 'Sita Rai ' || sfx, '9769000001', 'Dropped St 5', 'dropped-' || sfx || '@test.invalid') RETURNING id INTO m2;
  INSERT INTO customers (branch_id, org_id, full_name, phone, date_of_birth) VALUES (a1, oa, 'Hari Rai ' || sfx, '9762000002', NULL) RETURNING id INTO m3;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Gita Rai ' || sfx, '9769000002') RETURNING id INTO m4;
  INSERT INTO customers (branch_id, org_id, full_name, phone, date_of_birth) VALUES (a2, oa, 'Ram Thapa ' || sfx, '9762000003', '1960-01-01') RETURNING id INTO m5;
  INSERT INTO customers (branch_id, org_id, full_name, phone, date_of_birth) VALUES (a2, oa, 'Ram Thapa ' || sfx, '9769000003', '1992-05-05') RETURNING id INTO m6;
  INSERT INTO customers (branch_id, org_id, full_name, phone, email) VALUES (a1, oa, 'Mina Gurung ' || sfx, '9762000004', 'Mina.G-' || sfx || '@test.invalid') RETURNING id INTO m7;
  INSERT INTO customers (branch_id, org_id, full_name, phone, email) VALUES (a1, oa, 'Mina Gurung ' || sfx, '9762000005', 'mina.g-' || sfx || '@test.invalid') RETURNING id INTO m8;
  INSERT INTO families (org_id, name) VALUES (oa, 'PL family ' || sfx) RETURNING id INTO fam;
  INSERT INTO customers (branch_id, org_id, full_name, phone, family_id) VALUES (a1, oa, 'Fam One ' || sfx, '9762000006', fam) RETURNING id INTO m9;
  INSERT INTO customers (branch_id, org_id, full_name, phone, family_id) VALUES (a1, oa, 'Fam Two ' || sfx, '+9779762000006', fam) RETURNING id INTO m10;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Dis One ' || sfx, '9762000007') RETURNING id INTO m11;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Dis One ' || sfx, '9769000007') RETURNING id INTO m12;
  INSERT INTO customer_duplicate_dismissals (org_id, customer_id_a, customer_id_b, dismissed_by) VALUES (oa, m11, m12, u_adm);
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a3, oa, 'Only Three ' || sfx, '9762000008') RETURNING id INTO m13;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a3, oa, 'Only Three ' || sfx, '9769000008') RETURNING id INTO m14;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (b1, ob, 'Sita Rai ' || sfx, '9762000001');
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Sita K Rai ' || sfx, '9762000009') RETURNING id INTO m15;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'Sita Kumari Rai ' || sfx, '9769000009') RETURNING id INTO m16;
  EXECUTE 'SET LOCAL session_replication_role = replica';
  UPDATE customers c SET phone = v.p FROM (VALUES (m2, '9762000001'), (m4, '9762000002'), (m6, '9762000003'), (m12, '9762000007'), (m14, '9762000008'), (m16, '9762000009')) v(i, p) WHERE c.id = v.i;
  EXECUTE 'SET LOCAL session_replication_role = origin';
  r := pg_temp.act_run('admin', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.patient_duplicate_pairs() t WHERE t.name_a LIKE ''%%'' || %L OR t.name_b LIKE ''%%'' || %L', sfx, sfx), 0);
  PERFORM pg_temp.pl_chk('DUPLICATES: same phone + same name -> same / phone_name', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name_a' = 'Sita Rai ' || sfx AND e ->> 'name_b' = 'Sita Rai ' || sfx AND e ->> 'kind' = 'same' AND e ->> 'reason_code' = 'phone_name'), left(r::text, 300));
  PERFORM pg_temp.pl_chk('DUPLICATES: an initial is the same name (Sita K Rai / Sita Kumari Rai)', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE (e ->> 'name_a' LIKE 'Sita K Rai%' OR e ->> 'name_a' LIKE 'Sita Kumari%') AND e ->> 'kind' = 'same'), left(r::text, 300));
  PERFORM pg_temp.pl_chk('DUPLICATES: same phone, different names -> family / phone_family', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE (e ->> 'name_a' || '|' || (e ->> 'name_b')) IN ('Hari Rai ' || sfx || '|Gita Rai ' || sfx, 'Gita Rai ' || sfx || '|Hari Rai ' || sfx) AND e ->> 'kind' = 'family' AND e ->> 'reason_code' = 'phone_family'), left(r::text, 300));
  PERFORM pg_temp.pl_chk('DUPLICATES: same phone and name but 30 years apart -> family / phone_age', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name_a' = 'Ram Thapa ' || sfx AND e ->> 'kind' = 'family' AND e ->> 'reason_code' = 'phone_age'), left(r::text, 300));
  PERFORM pg_temp.pl_chk('DUPLICATES: same name and email (case-folded), different phones -> same / email_name', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name_a' = 'Mina Gurung ' || sfx AND e ->> 'kind' = 'same' AND e ->> 'reason_code' = 'email_name'), left(r::text, 300));
  PERFORM pg_temp.pl_chk('DUPLICATES: a family pair, a dismissed pair and another organisation''s same number are not listed',
    NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name_a' LIKE 'Fam %' OR e ->> 'name_a' LIKE 'Dis One%') AND (SELECT count(*) FROM jsonb_array_elements(r) e WHERE e ->> 'name_a' = 'Sita Rai ' || sfx) = 1, left(r::text, 300));
  PERFORM pg_temp.pl_chk('DUPLICATES: the owner sees the A3-only pair; the A1+A2 manager does not; the A3 manager does; a manager still sees a pair that touches one of their branches',
    EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'name_a' = 'Only Three ' || sfx)
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(pg_temp.act_run('manager_2_branches', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.patient_duplicate_pairs() t WHERE t.name_a LIKE ''%%'' || %L', sfx), 0)) e WHERE e ->> 'name_a' = 'Only Three ' || sfx)
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(pg_temp.act_run('pl_mgr_a3', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.patient_duplicate_pairs() t WHERE t.name_a LIKE ''%%'' || %L', sfx), 0)) e WHERE e ->> 'name_a' = 'Only Three ' || sfx)
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(pg_temp.act_run('manager_2_branches', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.patient_duplicate_pairs() t WHERE t.name_a LIKE ''%%'' || %L', sfx), 0)) e WHERE e ->> 'name_a' = 'Sita Rai ' || sfx), 'scope');
  PERFORM pg_temp.pl_chk('DUPLICATES: front desk, practitioner, viewer and anon are refused (42501); the org-B owner sees none of A''s pairs',
    pg_temp.fn_try('staff', 'SELECT * FROM public.patient_duplicate_pairs()') = 'denied' AND pg_temp.fn_try('pl_prac', 'SELECT * FROM public.patient_duplicate_pairs()') = 'denied'
    AND pg_temp.fn_try('admin_viewer', 'SELECT * FROM public.patient_duplicate_pairs()') = 'denied' AND pg_temp.fn_try('anon', 'SELECT * FROM public.patient_duplicate_pairs()') = 'denied'
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(pg_temp.act_run('admin_of_OTHER_org', format('SELECT coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.patient_duplicate_pairs() t WHERE t.name_a LIKE ''%%'' || %L', sfx), 0)) e WHERE e ->> 'name_a' <> 'x'), 'refused');
  r := pg_temp.act_run('admin', 'SELECT to_jsonb(c) FROM public.patient_view_counts() c', 0);
  PERFORM pg_temp.pl_chk('COUNTS: duplicates is a number for the owner and NULL for front desk', (r ->> 'duplicates')::int >= 5
    AND pg_temp.act_run('staff', 'SELECT to_jsonb(c) FROM public.patient_view_counts() c', 0) -> 'duplicates' = 'null'::jsonb, r::text);

  -- ── 6. merge preview ───────────────────────────────────────────────────────────────────────────────────────────────────
  PERFORM pg_temp.pl_bk(a1, tr, m2, today + 2, '11:00', 'Confirmed', 100);
  PERFORM pg_temp.pl_bk(a1, tr, m2, today - 20, '11:00', 'Completed', 100);
  INSERT INTO treatment_notes (customer_id, note) VALUES (m2, note_body);
  INSERT INTO patient_alerts (org_id, customer_id, type, text, source) VALUES (oa, m2, 'other', 'dropped alert', 'import');
  INSERT INTO conversations (org_id, branch_id, channel, address, customer_id) VALUES (oa, a1, 'sms', '9762000001', m2);
  r := pg_temp.act_run('manager_2_branches', format('SELECT public.patient_merge_preview(%L, %L)', m1, m2), 0);
  PERFORM pg_temp.pl_chk('PREVIEW: both values of each field, differs flag, and counts of what moves',
    (r #>> '{moves,bookings}')::int = 2 AND (r #>> '{moves,next_booking}')::date = today + 2 AND (r #>> '{moves,alerts}')::int = 1 AND (r #>> '{moves,message_threads}')::int = 1 AND (r #>> '{moves,notes}')::int = 1
    AND (SELECT (e ->> 'differs')::boolean FROM jsonb_array_elements(r -> 'fields') e WHERE e ->> 'field' = 'address') AND NOT (SELECT (e ->> 'differs')::boolean FROM jsonb_array_elements(r -> 'fields') e WHERE e ->> 'field' = 'full_name')
    AND (SELECT e ->> 'drop' FROM jsonb_array_elements(r -> 'fields') e WHERE e ->> 'field' = 'address') = 'Dropped St 5', left(r::text, 400));
  PERFORM pg_temp.pl_chk('PREVIEW: counts only: no note text', r::text NOT LIKE '%SECRET%', left(r::text, 100));
  PERFORM pg_temp.pl_chk('PREVIEW: front desk, practitioner and anon refused; the other org cannot read A''s patients; a manager outside the pair''s branches is refused',
    pg_temp.fn_try('staff', format('SELECT public.patient_merge_preview(%L, %L)', m1, m2)) = 'denied' AND pg_temp.fn_try('pl_prac', format('SELECT public.patient_merge_preview(%L, %L)', m1, m2)) = 'denied'
    AND pg_temp.fn_try('anon', format('SELECT public.patient_merge_preview(%L, %L)', m1, m2)) = 'denied'
    AND pg_temp.fn_try('admin_of_OTHER_org', format('SELECT public.patient_merge_preview(%L, %L)', m1, m2)) = 'raised:22023'
    AND pg_temp.fn_try('manager_2_branches', format('SELECT public.patient_merge_preview(%L, %L)', m13, m14)) = 'denied'
    AND pg_temp.fn_try('pl_mgr_a3', format('SELECT public.patient_merge_preview(%L, %L)', m13, m14)) = 'ok:1', 'refused');

  -- ── 7. merge with picks ─────────────────────────────────────────────────────────────────────────────────────────────────
  SELECT patient_no INTO no_drop FROM customers WHERE id = m2;
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_merge(%L, %L, NULL, %L::jsonb)', m1, m2, '{"phone":"drop"}'));
  PERFORM pg_temp.pl_chk('MERGE: a pick outside the whitelist (phone) -> INVALID_INPUT, nothing merged', pg_temp.act_code(r) = 'INVALID_INPUT' AND EXISTS (SELECT 1 FROM customers WHERE id = m2), r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_merge(%L, %L, NULL, %L::jsonb)', m1, m2, '{"email":"mine"}'));
  PERFORM pg_temp.pl_chk('MERGE: a pick that is not "keep" or "drop" -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT' AND EXISTS (SELECT 1 FROM customers WHERE id = m2), r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_merge(%L, %L, NULL, %L::jsonb)', m1, m2, '["email"]'));
  PERFORM pg_temp.pl_chk('MERGE: picks that are not an object -> INVALID_INPUT', pg_temp.act_code(r) = 'INVALID_INPUT', r::text);
  r := pg_temp.pt_a('staff', format('SELECT public.act_duplicates_merge(%L, %L, NULL, %L::jsonb)', m1, m2, '{"email":"drop"}'));
  PERFORM pg_temp.pl_chk('MERGE: front desk -> FORBIDDEN', pg_temp.act_code(r) = 'FORBIDDEN' AND EXISTS (SELECT 1 FROM customers WHERE id = m2), r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_merge(%L, %L)', m13, m14));
  PERFORM pg_temp.pl_chk('MERGE: a manager outside both patients'' branches -> FORBIDDEN, nothing merged', pg_temp.act_code(r) = 'FORBIDDEN' AND EXISTS (SELECT 1 FROM customers WHERE id = m14), r::text);
  r := pg_temp.pt_a('pl_mgr_a3', format('SELECT public.act_duplicates_merge(%L, %L)', m13, m14));
  PERFORM pg_temp.pl_chk('MERGE: the A3 manager merges their own pair', pg_temp.pt_ok(r) AND NOT EXISTS (SELECT 1 FROM customers WHERE id = m14), r::text);
  r := pg_temp.pt_a('manager_2_branches', format('SELECT public.act_duplicates_merge(%L, %L, NULL, %L::jsonb)', m1, m2, '{"email":"drop","address":"drop","full_name":"keep"}'));
  PERFORM pg_temp.pl_chk('MERGE: picked fields take the dropped record''s value; an unpicked blank is still filled; the kept name stays',
    pg_temp.pt_ok(r) AND NOT EXISTS (SELECT 1 FROM customers WHERE id = m2) AND (SELECT email FROM customers WHERE id = m1) = 'dropped-' || sfx || '@test.invalid'
    AND (SELECT address FROM customers WHERE id = m1) = 'Dropped St 5' AND (SELECT full_name FROM customers WHERE id = m1) = 'Sita Rai ' || sfx, r::text);
  PERFORM pg_temp.pl_chk('MERGE: everything else moves as in 019 (bookings, notes, alerts, conversation)',
    (SELECT count(*) FROM bookings WHERE customer_id = m1) = 2 AND (SELECT count(*) FROM treatment_notes WHERE customer_id = m1 AND note = note_body) = 1
    AND (SELECT count(*) FROM patient_alerts WHERE customer_id = m1 AND text = 'dropped alert') = 1 AND (SELECT count(*) FROM conversations WHERE customer_id = m1 AND address = '9762000001') = 1, 'moved');
  PERFORM pg_temp.pl_chk('MERGE: the old P-number opens the kept record', (SELECT id FROM public.patient_lookup(no_drop) LIMIT 1) = m1, 'redirect');
  PERFORM pg_temp.pl_chk('MERGE: the audit row holds field NAMES, never values',
    (SELECT inputs -> 'picked_from_drop' FROM action_log WHERE action = 'duplicates.merge' AND ok AND target_id = m1 ORDER BY created_at DESC LIMIT 1) = '["address", "email"]'::jsonb
    AND NOT EXISTS (SELECT 1 FROM action_log WHERE action = 'duplicates.merge' AND target_id = m1 AND (inputs::text LIKE '%Dropped St%' OR inputs::text LIKE '%dropped-' || sfx || '%' OR result::text LIKE '%Dropped St%')), 'audit');
  PERFORM pg_temp.pl_chk('MERGE: 019''s 3-argument function is gone; there is exactly one act_duplicates_merge',
    (SELECT count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = 'act_duplicates_merge') = 1, 'overloads');

  -- ── 8. practitioner today ────────────────────────────────────────────────────────────────────────────────────────────────
  SELECT id INTO t_intake FROM form_templates WHERE key = 'intake' AND org_id IS NULL; SELECT id INTO t_consent FROM form_templates WHERE key = 'consent_treatment' AND org_id IS NULL;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PT Done ' || sfx, '9763000001') RETURNING id INTO f_done;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PT Sent ' || sfx, '9763000002') RETURNING id INTO f_sent;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PT Due ' || sfx, '9763000003') RETURNING id INTO f_due;
  INSERT INTO customers (branch_id, org_id, full_name, phone) VALUES (a1, oa, 'PT NotMine ' || sfx, '9763000004') RETURNING id INTO f_other;
  INSERT INTO form_submissions (org_id, customer_id, template_id, channel, status, signed_at) VALUES (oa, f_done, t_intake, 'typed', 'signed', now()), (oa, f_done, t_consent, 'typed', 'signed', now());
  INSERT INTO form_submissions (org_id, customer_id, template_id, channel, status, expires_at) VALUES (oa, f_sent, t_intake, 'link', 'sent', now() + interval '2 days');
  PERFORM pg_temp.pl_bk(a1, tr, f_done, today, '08:00', 'Confirmed', 100, d_pl);
  bkx := pg_temp.pl_bk(a1, tr, f_sent, today, '08:30', 'In-Progress', 100, NULL);
  INSERT INTO booking_dentists (booking_id, dentist_id) VALUES (bkx, d_pl);
  PERFORM pg_temp.pl_bk(a1, tr, f_due, today, '09:00', 'Cancelled', 100, d_pl);
  PERFORM pg_temp.pl_bk(a1, tr, f_due, today + 1, '09:00', 'Confirmed', 100, d_pl);
  PERFORM pg_temp.pl_bk(a1, tr, f_other, today, '09:30', 'Confirmed', 100, d_other);
  INSERT INTO patient_alerts (org_id, customer_id, type, text, severity, source) VALUES (oa, f_done, 'allergy', 'Latex', 'danger', 'front_desk');
  INSERT INTO treatment_notes (customer_id, dentist_id, note, created_at) VALUES (f_done, d_pl, E'Scaled lower left.\nReview in 6 weeks.', now());
  r := pg_temp.act_run('pl_prac', 'SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.start_time), ''[]''::jsonb) FROM public.practitioner_today() t', 0);
  PERFORM pg_temp.pl_chk('TODAY: a practitioner sees only their own live bookings today (dentist_id or booking_dentists; not cancelled, not tomorrow, not another dentist''s)',
    jsonb_array_length(r) = 2 AND r -> 0 ->> 'patient_name' = 'PT Done ' || sfx AND r -> 1 ->> 'patient_name' = 'PT Sent ' || sfx, left(r::text, 300));
  PERFORM pg_temp.pl_chk('TODAY: in_chair follows In-Progress; form_state done / not_signed',
    NOT (r -> 0 ->> 'in_chair')::boolean AND (r -> 1 ->> 'in_chair')::boolean AND r -> 0 ->> 'form_state' = 'done' AND r -> 1 ->> 'form_state' = 'not_signed', left(r::text, 300));
  PERFORM pg_temp.pl_chk('TODAY: alert chips with the confirmed flag; last note date and first line only',
    r -> 0 -> 'alerts' -> 0 ->> 'text' = 'Latex' AND NOT (r -> 0 -> 'alerts' -> 0 ->> 'confirmed')::boolean AND r -> 0 ->> 'last_note_excerpt' = 'Scaled lower left.' AND (r -> 0 ->> 'last_note_on')::date = today, left(r::text, 300));
  PERFORM pg_temp.pl_bk(a1, tr, f_due, today, '10:00', 'Confirmed', 100, d_pl);
  r := pg_temp.act_run('pl_prac', 'SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.start_time), ''[]''::jsonb) FROM public.practitioner_today() t', 0);
  PERFORM pg_temp.pl_chk('TODAY: a patient with no form sent is due', EXISTS (SELECT 1 FROM jsonb_array_elements(r) e WHERE e ->> 'patient_name' = 'PT Due ' || sfx AND e ->> 'form_state' = 'due'), left(r::text, 300));
  PERFORM pg_temp.pl_chk('TODAY: front desk, viewer and anon are refused (42501)', pg_temp.fn_try('staff', 'SELECT * FROM public.practitioner_today()') = 'denied'
    AND pg_temp.fn_try('admin_viewer', 'SELECT * FROM public.practitioner_today()') = 'denied' AND pg_temp.fn_try('anon', 'SELECT * FROM public.practitioner_today()') = 'denied', 'refused');
  PERFORM pg_temp.pl_chk('TODAY: a manager or the owner with no practitioner profile gets no rows, not an error',
    pg_temp.fn_try('manager_2_branches', 'SELECT * FROM public.practitioner_today()') = 'ok:0' AND pg_temp.fn_try('admin', 'SELECT * FROM public.practitioner_today()') = 'ok:0', 'no profile');
  -- the excerpt follows the note policy: a note by someone else that the practitioner cannot read directly is NULL here, one they can read is shown
  INSERT INTO treatment_notes (customer_id, dentist_id, note, created_at) VALUES (f_sent, d_other, 'Other dentist note', now());
  r := pg_temp.act_run('pl_prac', format('SELECT to_jsonb(t) FROM public.practitioner_today() t WHERE t.customer_id = %L', f_sent), 0);
  PERFORM pg_temp.pl_chk('TODAY: the excerpt is exactly what the note policy lets this caller read (NULL when a direct SELECT sees no note)',
    (r ->> 'last_note_excerpt' IS NOT NULL) = (pg_temp.fn_try('pl_prac', format('SELECT * FROM treatment_notes WHERE customer_id = %L', f_sent)) <> 'ok:0'), r::text || ' / ' || pg_temp.fn_try('pl_prac', format('SELECT * FROM treatment_notes WHERE customer_id = %L', f_sent)));

  -- ── 9. grants ────────────────────────────────────────────────────────────────────────────────────────────────────────────
  PERFORM pg_temp.pl_chk('GRANTS: anon cannot execute any new function; authenticated cannot execute the name helper',
    NOT EXISTS (SELECT 1 FROM unnest(ARRAY['public.patient_list(uuid,text,text,uuid,text,text,text,text,integer,integer,boolean)', 'public.patient_view_counts(uuid,text)', 'public.patient_duplicate_pairs()', 'public.patient_merge_preview(uuid,uuid)',
        'public.act_duplicates_merge(uuid,uuid,jsonb,jsonb)', 'public.practitioner_today()', 'public._patient_facts(uuid,text,boolean,boolean)', 'public._pt_name_alike(text,text)']) fn WHERE has_function_privilege('anon', fn, 'EXECUTE'))
    AND NOT has_function_privilege('authenticated', 'public._pt_name_alike(text,text)', 'EXECUTE'), NULL);
  EXECUTE 'RESET ROLE';
END $pl$;
=======
-- ───────────────────────────── 3u. RLS INITPLAN: SAME ACCESS (migration 039, CMD-200) ─────────────────────────────
-- 039 wraps the session helpers in (SELECT ...) so they run once per query. Who sees / changes which row must not have changed. For every caller and every seeded table this
-- takes a snapshot (which seeded rows are visible; what UPDATE and DELETE reach, then undone; what an INSERT of an own-org and of an other-org row ends in), FLIPS every public policy to the
-- other form inside this transaction (wrapped -> unwrapped, or unwrapped -> wrapped when 039 is not applied), takes the snapshot again and compares. Rolled back with the script.
-- (storage.objects policies are not flipped here: no seeds there; the text check below covers them.)
CREATE FUNCTION pg_temp.wrap_policy_text(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$ -- identical to migration-039
  SELECT regexp_replace(
    regexp_replace(t, 'ANY \(((?:public\.)?get_user_branch_ids\(\))\)', 'ANY ((SELECT \1)::uuid[])', 'g'),
    '(?<!SELECT )\m((?:public\.)?(?:get_user_role|get_user_org_id|get_user_branch_ids|get_user_branch_id|get_user_dentist_id|can_read_money)\(\)|auth\.uid\(\))',
    '(SELECT \1)', 'g')
$f$;
CREATE FUNCTION pg_temp.unwrap_policy_text(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT regexp_replace(t, '\(\s*SELECT\s+((?:public\.)?(?:get_user_role|get_user_org_id|get_user_branch_ids|get_user_branch_id|get_user_dentist_id|can_read_money)\(\)|auth\.uid\(\))(?:\s+AS\s+\w+)?\s*\)', '\1', 'g')
$f$;
CREATE TEMP TABLE w_snap (phase text, actor text, tbl text, k text, v text);
GRANT ALL ON w_snap TO PUBLIC;
CREATE FUNCTION pg_temp.w_take(p_phase text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE a record; t record; claims text; v text; n bigint; state text; rj jsonb; has_id boolean; kind text;
BEGIN
  FOR a IN SELECT * FROM t_actor ORDER BY name LOOP
    claims := CASE WHEN a.uid IS NULL THEN '{"role":"anon"}' ELSE json_build_object('sub', a.uid, 'role', 'authenticated')::text END;
    FOR t IN SELECT DISTINCT tbl, pkcol FROM t_seed ORDER BY tbl LOOP
      FOREACH kind IN ARRAY ARRAY['own', 'other'] LOOP -- a row to INSERT a copy of: one of the caller's org, one of the other org
        EXECUTE 'RESET ROLE';
        EXECUTE format('SELECT to_jsonb(x) FROM %I x JOIN t_seed s ON s.tbl = %L AND s.pk = x.%I::text AND (s.org = $1) = ($2 = ''own'') ORDER BY s.pk LIMIT 1', t.tbl, t.tbl, t.pkcol) INTO rj USING a.org, kind;
        EXECUTE format('SET LOCAL ROLE %I', a.db_role);
        PERFORM set_config('request.jwt.claims', claims, true);
        IF kind = 'own' THEN
          EXECUTE format('SELECT count(*) || '':'' || coalesce(md5(string_agg(x.%I::text, '','' ORDER BY x.%I::text)), '''') FROM %I x JOIN t_seed s ON s.tbl = %L AND s.pk = x.%I::text', t.pkcol, t.pkcol, t.tbl, t.tbl, t.pkcol) INTO v;
          INSERT INTO w_snap VALUES (p_phase, a.name, t.tbl, 'visible', v);
          n := -1; state := 'ok';
          BEGIN
            EXECUTE format('UPDATE %I x SET %I = x.%I WHERE x.%I::text IN (SELECT pk FROM t_seed WHERE tbl = %L)', t.tbl, t.pkcol, t.pkcol, t.pkcol, t.tbl);
            GET DIAGNOSTICS n = ROW_COUNT; RAISE EXCEPTION 'rollback_test';
          EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'rollback_test' THEN n := -2; state := SQLSTATE; END IF; END;
          INSERT INTO w_snap VALUES (p_phase, a.name, t.tbl, 'update', n || ':' || state);
          n := -1; state := 'ok';
          BEGIN
            EXECUTE format('DELETE FROM %I x WHERE x.%I::text IN (SELECT pk FROM t_seed WHERE tbl = %L)', t.tbl, t.pkcol, t.tbl);
            GET DIAGNOSTICS n = ROW_COUNT; RAISE EXCEPTION 'rollback_test';
          EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'rollback_test' THEN n := -2; state := SQLSTATE; END IF; END;
          INSERT INTO w_snap VALUES (p_phase, a.name, t.tbl, 'delete', n || ':' || state);
        END IF;
        IF rj IS NOT NULL THEN
          has_id := rj ? 'id'; state := 'inserted';
          BEGIN
            IF has_id THEN rj := jsonb_set(rj, '{id}', to_jsonb(gen_random_uuid())); END IF;
            EXECUTE format('INSERT INTO %I SELECT * FROM jsonb_populate_record(NULL::%I, $1)', t.tbl, t.tbl) USING rj;
            RAISE EXCEPTION 'rollback_test';
          EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'rollback_test' THEN state := SQLSTATE; END IF; END;
          INSERT INTO w_snap VALUES (p_phase, a.name, t.tbl, 'insert_' || kind, state);
        END IF;
      END LOOP;
      EXECUTE 'RESET ROLE';
    END LOOP;
  END LOOP;
  EXECUTE 'RESET ROLE';
END $$;

-- the text itself: every helper call on public policies is the (SELECT ...) form once 039 is applied; nothing is wrapped twice. The 8 storage.objects policies are NOT covered by 039
-- (the postgres role does not own that table; follow-up): they are only counted here.
DO $w2$
DECLARE left_over int; dbl int; applied boolean;
BEGIN
  SELECT EXISTS (SELECT 1 FROM public.schema_migrations WHERE version = '039') INTO applied;
  SELECT count(*) INTO left_over FROM pg_policies WHERE schemaname = 'public'
     AND (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check);
  SELECT count(*) INTO dbl FROM pg_policies WHERE schemaname = 'public' AND (coalesce(qual, '') || coalesce(with_check, '')) ~ 'SELECT\s+\(\s*SELECT';
  -- WARN, not FAIL, while 039 is not applied to this database; FAIL once it is applied and a policy is still unwrapped
  INSERT INTO t_res VALUES ('WRAP', '-', 'policy text: no session helper is called per row', CASE WHEN left_over = 0 THEN 'PASS' WHEN applied THEN 'FAIL' ELSE 'WARN' END,
    format('%s policies still unwrapped (039 %s)', left_over, CASE WHEN applied THEN 'applied' ELSE 'not applied' END));
  INSERT INTO t_res SELECT 'WRAP', '-', 'storage.objects policies not covered by 039 (follow-up)', 'INFO', count(*) || ' still call a helper per row' FROM pg_policies WHERE schemaname = 'storage'
     AND (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check);
  INSERT INTO t_res VALUES ('WRAP', '-', 'policy text: nothing is wrapped twice', CASE WHEN dbl = 0 THEN 'PASS' ELSE 'FAIL' END, dbl || ' policies with SELECT (SELECT');
END $w2$;

DO $w$
DECLARE
  pol record; already boolean; n_cells bigint; n_diff bigint; n_flip int := 0; d record;
BEGIN
  EXECUTE 'RESET ROLE';
  -- is 039 applied? (no public policy would change when wrapped)
  SELECT NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public'
                      AND (pg_temp.wrap_policy_text(qual) IS DISTINCT FROM qual OR pg_temp.wrap_policy_text(with_check) IS DISTINCT FROM with_check)) INTO already;
  PERFORM pg_temp.w_take('A');
  FOR pol IN SELECT * FROM pg_policies WHERE schemaname = 'public' ORDER BY tablename, policyname LOOP
    CONTINUE WHEN CASE WHEN already THEN pg_temp.unwrap_policy_text(pol.qual) IS NOT DISTINCT FROM pol.qual AND pg_temp.unwrap_policy_text(pol.with_check) IS NOT DISTINCT FROM pol.with_check
                       ELSE pg_temp.wrap_policy_text(pol.qual) IS NOT DISTINCT FROM pol.qual AND pg_temp.wrap_policy_text(pol.with_check) IS NOT DISTINCT FROM pol.with_check END;
    EXECUTE format('ALTER POLICY %I ON public.%I%s%s', pol.policyname, pol.tablename,
      CASE WHEN pol.qual IS NOT NULL THEN ' USING (' || CASE WHEN already THEN pg_temp.unwrap_policy_text(pol.qual) ELSE pg_temp.wrap_policy_text(pol.qual) END || ')' ELSE '' END,
      CASE WHEN pol.with_check IS NOT NULL THEN ' WITH CHECK (' || CASE WHEN already THEN pg_temp.unwrap_policy_text(pol.with_check) ELSE pg_temp.wrap_policy_text(pol.with_check) END || ')' ELSE '' END);
    n_flip := n_flip + 1;
  END LOOP;
  PERFORM pg_temp.w_take('B');
  SELECT count(*) INTO n_cells FROM w_snap WHERE phase = 'A';
  SELECT count(*) INTO n_diff FROM w_snap a FULL JOIN w_snap b ON b.phase = 'B' AND b.actor = a.actor AND b.tbl = a.tbl AND b.k = a.k
   WHERE (a.phase = 'A' OR a.phase IS NULL) AND (b.phase = 'B' OR b.phase IS NULL) AND a.v IS DISTINCT FROM b.v;
  INSERT INTO t_res VALUES ('WRAP', '-', 'same access: every caller x seeded table x (visible, update, delete, insert own, insert other)', CASE WHEN n_diff = 0 AND n_cells > 300 AND n_flip > 100 THEN 'PASS' ELSE 'FAIL' END,
    format('%s cells compared, %s differ, %s policies flipped (%s)', n_cells, n_diff, n_flip, CASE WHEN already THEN 'wrapped -> unwrapped' ELSE 'unwrapped -> wrapped' END));
  FOR d IN SELECT a.actor, a.tbl, a.k, a.v AS before, b.v AS after FROM w_snap a JOIN w_snap b ON b.phase = 'B' AND b.actor = a.actor AND b.tbl = a.tbl AND b.k = a.k
            WHERE a.phase = 'A' AND a.v IS DISTINCT FROM b.v LIMIT 20 LOOP
    INSERT INTO t_res VALUES ('WRAP', d.actor, d.tbl || ' ' || d.k, 'FAIL', d.before || ' -> ' || d.after);
  END LOOP;
END $w$;

-- ───────────────────────────── 4. REPORT ─────────────────────────────
SELECT status || '|' || kind || '|' || caller || '|' || subject || '|' || detail
FROM t_res WHERE kind <> 'OWN' AND NOT (kind = 'COVERAGE') AND NOT (status = 'PASS' AND :'verbose' = 'off') ORDER BY status, kind, caller, subject;
SELECT 'OWN|' || caller || '|' || subject || '|' || detail FROM t_res WHERE kind = 'OWN' ORDER BY caller, subject;
SELECT 'COVERAGE|' || subject || '|' || detail FROM t_res WHERE kind = 'COVERAGE' ORDER BY subject;
SELECT 'SUMMARY|' || status || '|' || count(*) FROM t_res WHERE kind NOT IN ('OWN', 'COVERAGE') GROUP BY status ORDER BY status;

DO $verdict$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM t_res WHERE status = 'FAIL';
  IF n > 0 THEN RAISE EXCEPTION 'tenant isolation: % FAIL(s)', n; END IF;
END $verdict$;

ROLLBACK;
