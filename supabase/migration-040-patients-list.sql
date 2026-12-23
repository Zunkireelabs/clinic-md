-- migration-040 (CMD-101, step B): patients list data layer. Functions only (no table change, no index: see "Index" at the end).
--
-- Needs 011, 012, 013, 014, 019 and 025 (_home_today, _home_scope). NOT applied to production: apply by hand BEFORE the code that
-- needs it reaches main. Rollback: migration-040-rollback.sql (drops what is added here, puts act_duplicates_merge back to 019's).
--
-- WHAT
--   * patient_list(...)               the list: views, search, filters, sort, one page. SECURITY INVOKER, so RLS applies. Sits BESIDE
--                                     list_patients (019), which stays as it is.
--   * patient_view_counts(...)        the tab counts, from the same rows as the list, so a tab never disagrees with its list.
--   * patient_duplicate_pairs()       duplicate pairs with a reason (manager / owner). SECURITY DEFINER, branch-scoped for managers.
--   * patient_merge_preview(k, d)     field differences + what moves (counts only, no clinical text). Manager / owner.
--   * act_duplicates_merge(.., picks) 019's merge plus per-field picks (whitelist) and manager branch scoping.
--   * practitioner_today()            "My patients today" for the logged-in practitioner. SECURITY INVOKER.
--   * internals: _patient_facts, _pt_name_alike.
--
-- MONEY: a patient's balance is ported to SQL here for ONE figure, `due`, exactly as src/utils/bookingMoney.js summarizeMoney().due:
--   sum over bookings In-Progress / Completed of max(final_amount - max(payments - refunds, 0), 0). numeric(10,2) is paisa-exact.
--   Only for roles with can_read_money() (014); everyone else gets NULL, and the owes view / balance sort / owes count are refused.
--   A fixture (supabase/tests/fixtures/patient-balance.json) is checked by vitest against the JS and by test:rls against this SQL.
--   RE-CHECK when PR #29 (CMD-115) merges: it changes the payment / refund model.
--
-- DATES: every "today" is the Kathmandu date (_home_today()), never current_date. (019's list_patients / patient_needs_attention use
-- current_date, wrong between 18:15 and 24:00 Kathmandu; patient_needs_attention is still called here as is: follow-up ticket.)

BEGIN;

DO $$ BEGIN
  IF to_regprocedure('public._home_scope(uuid)') IS NULL THEN RAISE EXCEPTION '040 needs migration-025 (_home_scope, _home_today)'; END IF;
  IF to_regprocedure('public.patient_needs_attention(uuid)') IS NULL THEN RAISE EXCEPTION '040 needs migration-019'; END IF;
  IF to_regprocedure('public.can_read_money()') IS NULL THEN RAISE EXCEPTION '040 needs migration-014'; END IF;
END $$;

-- 1. internals ------------------------------------------------------------------------------------------------------------------

-- "the same name" for the duplicate rules: equal, one a word-prefix of the other ("Ram Shrestha" / "Ram Kumar Shrestha" is NOT a prefix, but
-- "Ram" / "Ram Shrestha" is), or the same number of words where a word is only an initial ("Ram K Shrestha" / "Ram Kumar Shrestha").
CREATE FUNCTION public._pt_name_alike(p_a text, p_b text) RETURNS boolean
    LANGUAGE plpgsql IMMUTABLE SET search_path = public
    AS $$
DECLARE a text := public._norm_name(replace(COALESCE(p_a, ''), '.', ' ')); b text := public._norm_name(replace(COALESCE(p_b, ''), '.', ' '));
        x text[]; y text[]; i int;
BEGIN
  IF a = '' OR b = '' THEN RETURN false; END IF;
  IF a = b THEN RETURN true; END IF;
  IF left(a || ' ', length(b) + 1) = b || ' ' OR left(b || ' ', length(a) + 1) = a || ' ' THEN RETURN true; END IF;
  x := string_to_array(a, ' '); y := string_to_array(b, ' ');
  IF cardinality(x) <> cardinality(y) THEN RETURN false; END IF;
  FOR i IN 1..cardinality(x) LOOP
    IF x[i] <> y[i] AND NOT (length(x[i]) = 1 AND left(y[i], 1) = x[i]) AND NOT (length(y[i]) = 1 AND left(x[i], 1) = y[i]) THEN RETURN false; END IF;
  END LOOP;
  RETURN true;
END $$;

-- One row per patient the caller can list, with exactly what the views, counts, filters and sort need. patient_list and
-- patient_view_counts both read this, so they cannot disagree. Display-only columns are added by patient_list for the page only.
-- Search is 019's: name, Nepali name, old file number, P-number, phone digits (phone-shaped queries of 3+ digits only).
-- Everything is scoped in the query to the org's patients in `base` (RLS is the safety net, not the scope), and bookings, payments and
-- alerts are each read ONCE, grouped by patient / booking. patient_needs_attention (whole org, 019) runs only when p_attention is true.
-- Balance = the money port described at the top (due, as summarizeMoney().due); NULL without money access.
CREATE FUNCTION public._patient_facts(p_branch uuid DEFAULT NULL, p_q text DEFAULT NULL, p_archived boolean DEFAULT false, p_attention boolean DEFAULT true)
RETURNS TABLE (id uuid, last_visit date, next_visit date, next_visit_time time, pract_id uuid, balance numeric,
               f_today boolean, f_upcoming boolean, f_attention boolean, f_owes boolean, f_lapsed boolean, f_new boolean, f_mine boolean, f_alerts boolean)
    LANGUAGE plpgsql STABLE SET search_path = public
    AS $$
#variable_conflict use_column
DECLARE v_q text := NULLIF(btrim(COALESCE(p_q, '')), ''); v_digits text; v_no integer; v_like text; v_role text := public.get_user_role()::text;
        v_today date := public._home_today(); v_money boolean := public.can_read_money(); v_org uuid := public.get_user_org_id();
        v_me uuid := public.get_user_dentist_id();
BEGIN
  IF v_role IS NULL OR v_org IS NULL THEN RAISE EXCEPTION 'patients: staff only' USING ERRCODE = '42501'; END IF;
  IF p_archived AND v_role NOT IN ('manager', 'admin') THEN RAISE EXCEPTION 'patients: archived patients are for managers' USING ERRCODE = '42501'; END IF;
  IF v_q IS NOT NULL THEN
    IF v_q ~ '^[+0-9\s()-]+$' THEN v_digits := NULLIF(regexp_replace(v_q, '\D', '', 'g'), ''); END IF;
    v_like := '%' || replace(replace(replace(lower(v_q), '\', '\\'), '%', '\%'), '_', '\_') || '%';
    IF v_q ~* '^p?-?\s*\d{1,9}$' THEN v_no := regexp_replace(v_q, '\D', '', 'g')::integer; END IF;
  END IF;
  RETURN QUERY
  WITH base AS (
    SELECT c.id, c.created_at FROM public.customers c
     WHERE c.org_id = v_org AND c.erased_at IS NULL AND (c.archived_at IS NOT NULL) = p_archived
       AND (p_branch IS NULL OR c.branch_id = p_branch)
       AND (v_q IS NULL
            OR lower(c.full_name) LIKE v_like ESCAPE '\'
            OR lower(COALESCE(c.full_name_ne, '')) LIKE v_like ESCAPE '\'
            OR lower(COALESCE(c.old_file_no, '')) LIKE v_like ESCAPE '\'
            OR (v_no IS NOT NULL AND c.patient_no = v_no)
            OR (v_digits IS NOT NULL AND length(v_digits) >= 3 AND regexp_replace(COALESCE(c.phone, ''), '\D', '', 'g') LIKE '%' || v_digits || '%'))
  ), bk AS (   -- the base patients' bookings, once
    SELECT k.id AS bid, k.customer_id AS cid, k.date, k.start_time, k.status, k.dentist_id, k.final_amount
      FROM public.bookings k JOIN base ON base.id = k.customer_id
  ), agg AS (
    SELECT bk.cid,
           bool_or(bk.date = v_today AND bk.status NOT IN ('Cancelled', 'No Show')) AS f_today,
           bool_or(bk.status IN ('Pending', 'Confirmed') AND bk.date > v_today AND bk.date <= v_today + 30) AS f_upcoming
      FROM bk GROUP BY bk.cid
  ), lv AS (
    SELECT DISTINCT ON (bk.cid) bk.cid, bk.date AS d, bk.dentist_id FROM bk WHERE bk.status = 'Completed' ORDER BY bk.cid, bk.date DESC, bk.start_time DESC
  ), nx AS (
    SELECT DISTINCT ON (bk.cid) bk.cid, bk.date AS d, bk.start_time AS t, bk.dentist_id FROM bk WHERE bk.status IN ('Pending', 'Confirmed') AND bk.date >= v_today ORDER BY bk.cid, bk.date, bk.start_time
  ), pay AS (
    SELECT py.booking_id, sum(py.amount) AS s FROM public.payments py WHERE v_money AND py.booking_id IN (SELECT bk.bid FROM bk WHERE bk.status IN ('In-Progress', 'Completed')) GROUP BY py.booking_id
  ), ref AS (
    SELECT rf.booking_id, sum(rf.amount) AS s FROM public.payment_refunds rf WHERE v_money AND rf.booking_id IN (SELECT bk.bid FROM bk WHERE bk.status IN ('In-Progress', 'Completed')) GROUP BY rf.booking_id
  ), bal AS (
    SELECT bk.cid, sum(GREATEST(bk.final_amount - GREATEST(COALESCE(pay.s, 0) - COALESCE(ref.s, 0), 0), 0))::numeric(12, 2) AS due
      FROM bk LEFT JOIN pay ON pay.booking_id = bk.bid LEFT JOIN ref ON ref.booking_id = bk.bid
     WHERE v_money AND bk.status IN ('In-Progress', 'Completed') GROUP BY bk.cid
  ), mine AS (
    SELECT DISTINCT bk.cid FROM bk WHERE v_me IS NOT NULL AND (bk.dentist_id = v_me OR EXISTS (SELECT 1 FROM public.booking_dentists bd WHERE bd.booking_id = bk.bid AND bd.dentist_id = v_me))
  ), al AS (
    SELECT DISTINCT a.customer_id AS cid FROM public.patient_alerts a JOIN base ON base.id = a.customer_id WHERE a.org_id = v_org AND a.removed_at IS NULL AND a.confirmed_at IS NULL
  ), attn AS (
    SELECT DISTINCT n.customer_id AS cid FROM public.patient_needs_attention(p_branch) n WHERE p_attention AND n.customer_id IN (SELECT base.id FROM base)
  )
  SELECT b.id, lv.d, nx.d, nx.t, COALESCE(nx.dentist_id, lv.dentist_id), CASE WHEN v_money THEN COALESCE(bal.due, 0) END,
         COALESCE(agg.f_today, false), COALESCE(agg.f_upcoming, false), attn.cid IS NOT NULL,
         v_money AND COALESCE(bal.due, 0) > 0,
         lv.d IS NOT NULL AND lv.d < (v_today - interval '6 months')::date AND nx.d IS NULL,
         (b.created_at AT TIME ZONE 'Asia/Kathmandu')::date >= date_trunc('month', v_today)::date,
         mine.cid IS NOT NULL, al.cid IS NOT NULL
    FROM base b
    LEFT JOIN agg ON agg.cid = b.id LEFT JOIN lv ON lv.cid = b.id LEFT JOIN nx ON nx.cid = b.id LEFT JOIN bal ON bal.cid = b.id
    LEFT JOIN mine ON mine.cid = b.id LEFT JOIN al ON al.cid = b.id LEFT JOIN attn ON attn.cid = b.id;
END $$;

-- 2. the list ---------------------------------------------------------------------------------------------------------------------
-- p_view: all | mine | today | upcoming | attention | owes | lapsed | new | alerts_to_confirm.
--   today = a booking today that is not Cancelled / No Show. upcoming = a Pending / Confirmed booking from tomorrow within 30 days.
--   lapsed = last COMPLETED visit more than 6 months ago and no Pending / Confirmed booking from today on (never visited = never lapsed).
--   new = created this Kathmandu month. owes = balance > 0 (refused without money access).
-- p_practitioner: the practitioner shown in the row (next booking's, else the last completed visit's). p_treatment: a treatments.id,
--   matched against the patient's non-void bookings. p_last_visit: 30d | 90d | 6m (completed visit within) | older (over 6 months ago) | never.
-- p_sort: name | next_visit | last_visit | balance (refused without money) | created; ties by patient number.
CREATE FUNCTION public.patient_list(p_branch uuid DEFAULT NULL, p_view text DEFAULT 'all', p_q text DEFAULT NULL, p_practitioner uuid DEFAULT NULL,
                                    p_treatment text DEFAULT NULL, p_last_visit text DEFAULT NULL, p_sort text DEFAULT 'next_visit', p_dir text DEFAULT 'asc',
                                    p_limit integer DEFAULT 50, p_offset integer DEFAULT 0, p_archived boolean DEFAULT false)
RETURNS TABLE (id uuid, patient_no integer, full_name text, full_name_ne text, phone text, email text, gender text, date_of_birth date,
               home_branch_id uuid, branch_name text, family_id uuid, family_label text, old_file_no text, created_at timestamptz, archived_at timestamptz,
               last_visit date, next_visit date, next_visit_time time, next_visit_today boolean, visit_count bigint, unconfirmed_alerts bigint,
               max_severity text, alerts jsonb, is_mine boolean, practitioner_name text, balance numeric, total_count bigint)
    LANGUAGE plpgsql STABLE SET search_path = public
    AS $$
DECLARE v_role text := public.get_user_role()::text; v_money boolean := public.can_read_money(); v_order text; v_dir text; v_tie text;
BEGIN
  IF v_role IS NULL THEN RAISE EXCEPTION 'patient_list: staff only' USING ERRCODE = '42501'; END IF;
  IF p_view NOT IN ('all', 'mine', 'today', 'upcoming', 'attention', 'owes', 'lapsed', 'new', 'alerts_to_confirm') THEN RAISE EXCEPTION 'patient_list: unknown view %', p_view USING ERRCODE = '22023'; END IF;
  IF p_last_visit IS NOT NULL AND p_last_visit NOT IN ('30d', '90d', '6m', 'older', 'never') THEN RAISE EXCEPTION 'patient_list: unknown last-visit filter %', p_last_visit USING ERRCODE = '22023'; END IF;
  IF (p_view = 'owes' OR p_sort = 'balance') AND NOT v_money THEN RAISE EXCEPTION 'patient_list: money is not available to your role' USING ERRCODE = '42501'; END IF;
  v_dir := CASE lower(COALESCE(p_dir, 'asc')) WHEN 'asc' THEN 'ASC' WHEN 'desc' THEN 'DESC' ELSE NULL END;
  v_order := CASE p_sort WHEN 'name' THEN 'lower(c.full_name)' WHEN 'next_visit' THEN 'f.next_visit' WHEN 'last_visit' THEN 'f.last_visit'
                         WHEN 'balance' THEN 'f.balance' WHEN 'created' THEN 'c.created_at' ELSE NULL END;
  IF v_dir IS NULL OR v_order IS NULL THEN RAISE EXCEPTION 'patient_list: unknown sort % %', p_sort, p_dir USING ERRCODE = '22023'; END IF;
  -- next_visit is a date: on one day the earlier time comes first (same direction), then the patient number
  v_tie := CASE WHEN p_sort = 'next_visit' THEN 'f.next_visit_time ' || v_dir || ' NULLS LAST, ' ELSE '' END;
  -- v_order, v_dir and v_tie come from the whitelists above: the only text put into the statement
  RETURN QUERY EXECUTE format($q$
    WITH sel AS (
      SELECT f.id, f.last_visit, f.next_visit, f.next_visit_time, f.pract_id, f.balance, f.f_mine, count(*) OVER () AS total,
             row_number() OVER (ORDER BY %1$s %2$s NULLS LAST, %3$s c.patient_no) AS rn
        FROM public._patient_facts($1, $3, $9, $2 = 'attention') f JOIN public.customers c ON c.id = f.id
       WHERE (CASE $2 WHEN 'all' THEN true WHEN 'mine' THEN f.f_mine WHEN 'today' THEN f.f_today WHEN 'upcoming' THEN f.f_upcoming
                      WHEN 'attention' THEN f.f_attention WHEN 'owes' THEN f.f_owes WHEN 'lapsed' THEN f.f_lapsed WHEN 'new' THEN f.f_new
                      WHEN 'alerts_to_confirm' THEN f.f_alerts END)
         AND ($4 IS NULL OR f.pract_id = $4)
         AND ($5 IS NULL OR EXISTS (SELECT 1 FROM public.bookings k WHERE k.customer_id = f.id AND k.treatment_id::text = $5 AND k.status NOT IN ('Cancelled', 'No Show')))
         AND ($6 IS NULL OR CASE $6 WHEN '30d' THEN f.last_visit >= public._home_today() - 30 WHEN '90d' THEN f.last_visit >= public._home_today() - 90
                                    WHEN '6m' THEN f.last_visit >= (public._home_today() - interval '6 months')::date
                                    WHEN 'older' THEN f.last_visit < (public._home_today() - interval '6 months')::date WHEN 'never' THEN f.last_visit IS NULL END)
       ORDER BY rn LIMIT $7 OFFSET $8)
    SELECT c.id, c.patient_no, c.full_name, c.full_name_ne, c.phone, c.email, c.gender, c.date_of_birth, c.branch_id, br.name, c.family_id, fam.name, c.old_file_no,
           c.created_at, c.archived_at, s.last_visit, s.next_visit, s.next_visit_time, s.next_visit = public._home_today(),
           (SELECT count(*) FROM public.bookings k WHERE k.customer_id = c.id AND k.status = 'Completed'),
           (SELECT count(*) FROM public.patient_alerts a WHERE a.customer_id = c.id AND a.removed_at IS NULL AND a.confirmed_at IS NULL),
           (SELECT (array_agg(a.severity ORDER BY CASE a.severity WHEN 'danger' THEN 0 WHEN 'caution' THEN 1 ELSE 2 END))[1]
              FROM public.patient_alerts a WHERE a.customer_id = c.id AND a.removed_at IS NULL),
           (SELECT COALESCE(jsonb_agg(jsonb_build_object('type', t.type, 'text', t.text, 'severity', t.severity, 'confirmed', t.confirmed_at IS NOT NULL)
                                      ORDER BY CASE t.severity WHEN 'danger' THEN 0 WHEN 'caution' THEN 1 ELSE 2 END, t.created_at), '[]'::jsonb)
              FROM (SELECT a.type, a.text, a.severity, a.confirmed_at, a.created_at FROM public.patient_alerts a
                     WHERE a.customer_id = c.id AND a.removed_at IS NULL
                     ORDER BY CASE a.severity WHEN 'danger' THEN 0 WHEN 'caution' THEN 1 ELSE 2 END, a.created_at LIMIT 3) t),
           s.f_mine, dn.name, s.balance, s.total
      FROM sel s
      JOIN public.customers c ON c.id = s.id
      LEFT JOIN public.branches br ON br.id = c.branch_id
      LEFT JOIN public.families fam ON fam.id = c.family_id
      LEFT JOIN public.dentists dn ON dn.id = s.pract_id
     ORDER BY s.rn
  $q$, v_order, v_dir, v_tie)
  USING p_branch, p_view, p_q, p_practitioner, p_treatment, p_last_visit,
        LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200), GREATEST(COALESCE(p_offset, 0), 0), p_archived;
END $$;

-- 4. duplicates -------------------------------------------------------------------------------------------------------------------
-- Pairs of one organisation, manager / owner only. A manager sees a pair when EITHER side's home branch is one of theirs (_home_scope); the
-- owner sees all. Kinds, first rule that fits:
--   same email + same name, different phones                   -> same   (email_name)
--   same phone, both birth dates known and > 12 years apart     -> family (phone_age)   (a father and son can share a name and a phone)
--   same phone, names alike (_pt_name_alike)                    -> same   (phone_name)
--   same phone, different names                                 -> family (phone_family)
-- Left out: members of one family, dismissed pairs, erased patients. 019's customer_duplicate_candidates stays for the old screen.
CREATE FUNCTION public.patient_duplicate_pairs()
RETURNS TABLE (customer_id_a uuid, customer_id_b uuid, patient_no_a integer, patient_no_b integer, name_a text, name_b text, phone_a text, phone_b text,
               email_a text, email_b text, dob_a date, dob_b date, gender_a text, gender_b text, branch_id_a uuid, branch_id_b uuid,
               visit_count_a bigint, visit_count_b bigint, last_visit_a date, last_visit_b date, kind text, reason_code text, reason_text text)
    LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
    AS $$
#variable_conflict use_column
DECLARE v_org uuid := public.get_user_org_id(); v_scope uuid[];
BEGIN
  IF public.get_user_role()::text IS NULL OR public.get_user_role()::text NOT IN ('manager', 'admin') OR v_org IS NULL THEN
    RAISE EXCEPTION 'patient_duplicate_pairs: managers and the owner only' USING ERRCODE = '42501';
  END IF;
  v_scope := public._home_scope(NULL);
  RETURN QUERY
  WITH norm AS (
    SELECT c.id, c.patient_no AS pno, c.full_name AS nm, c.phone AS ph, c.email AS em0, c.date_of_birth AS dob, c.gender AS gd, c.branch_id AS br, c.created_at AS cr, c.family_id AS fam,
           public.normalize_phone_e164(c.phone) AS np, NULLIF(lower(btrim(c.email)), '') AS em, public._norm_name(c.full_name) AS nn
      FROM public.customers c WHERE c.org_id = v_org AND c.erased_at IS NULL
  ), cand AS (
    SELECT a.id AS ia, b.id AS ib FROM norm a JOIN norm b ON a.np = b.np AND (a.cr, a.id) < (b.cr, b.id) WHERE a.np IS NOT NULL
    UNION
    SELECT a.id, b.id FROM norm a JOIN norm b ON a.em = b.em AND a.nn = b.nn AND (a.cr, a.id) < (b.cr, b.id)
     WHERE a.em IS NOT NULL AND a.nn <> '' AND a.np IS DISTINCT FROM b.np
  ), cls AS (
    SELECT na.id AS ia, nb.id AS ib,
           CASE WHEN na.np IS DISTINCT FROM nb.np THEN 'email_name'
                WHEN na.dob IS NOT NULL AND nb.dob IS NOT NULL AND abs(na.dob - nb.dob) > 4383 THEN 'phone_age'
                WHEN public._pt_name_alike(na.nn, nb.nn) THEN 'phone_name'
                ELSE 'phone_family' END AS code
      FROM cand JOIN norm na ON na.id = cand.ia JOIN norm nb ON nb.id = cand.ib
     WHERE NOT (na.fam IS NOT NULL AND na.fam = nb.fam)
       AND (na.br = ANY (v_scope) OR nb.br = ANY (v_scope))
       AND NOT EXISTS (SELECT 1 FROM public.customer_duplicate_dismissals d
                        WHERE d.org_id = v_org AND d.customer_id_lo = LEAST(cand.ia, cand.ib) AND d.customer_id_hi = GREATEST(cand.ia, cand.ib))
  )
  SELECT cls.ia, cls.ib, na.pno, nb.pno, na.nm, nb.nm, na.ph, nb.ph, na.em0, nb.em0, na.dob, nb.dob, na.gd, nb.gd, na.br, nb.br,
         va.n, vb.n, va.d, vb.d,
         CASE WHEN cls.code IN ('email_name', 'phone_name') THEN 'same' ELSE 'family' END, cls.code,
         CASE cls.code WHEN 'email_name' THEN 'Same name and email, different phone numbers'
                       WHEN 'phone_age' THEN 'Same phone number, but their ages differ by more than 12 years: probably family'
                       WHEN 'phone_name' THEN 'Same phone number and the same name'
                       ELSE 'Same phone number, different names: probably family' END
    FROM cls JOIN norm na ON na.id = cls.ia JOIN norm nb ON nb.id = cls.ib
    CROSS JOIN LATERAL (SELECT count(*) FILTER (WHERE k.status = 'Completed') AS n, max(k.date) FILTER (WHERE k.status = 'Completed') AS d
                          FROM public.bookings k WHERE k.customer_id = cls.ia) va
    CROSS JOIN LATERAL (SELECT count(*) FILTER (WHERE k.status = 'Completed') AS n, max(k.date) FILTER (WHERE k.status = 'Completed') AS d
                          FROM public.bookings k WHERE k.customer_id = cls.ib) vb
   ORDER BY (CASE WHEN cls.code IN ('email_name', 'phone_name') THEN 0 ELSE 1 END), na.nm, cls.ia, cls.ib;
END $$;

-- What a merge would do, before anyone clicks: both values of every field the merge can pick, and what moves from the dropped record.
-- Counts and dates only: no note text (the front-desk wall stays whole; managers and the owner may read notes anyway).
CREATE FUNCTION public.patient_merge_preview(p_keep uuid, p_drop uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
    AS $$
DECLARE v_org uuid := public.get_user_org_id(); v_scope uuid[]; k public.customers; d public.customers; v_today date := public._home_today();
BEGIN
  IF public.get_user_role()::text IS NULL OR public.get_user_role()::text NOT IN ('manager', 'admin') OR v_org IS NULL THEN
    RAISE EXCEPTION 'patient_merge_preview: managers and the owner only' USING ERRCODE = '42501';
  END IF;
  v_scope := public._home_scope(NULL);
  SELECT * INTO k FROM public.customers WHERE id = p_keep AND org_id = v_org AND erased_at IS NULL;
  SELECT * INTO d FROM public.customers WHERE id = p_drop AND org_id = v_org AND erased_at IS NULL;
  IF k.id IS NULL OR d.id IS NULL OR p_keep = p_drop THEN RAISE EXCEPTION 'patient_merge_preview: choose two different patients of this clinic group' USING ERRCODE = '22023'; END IF;
  IF NOT (k.branch_id = ANY (v_scope) OR d.branch_id = ANY (v_scope)) THEN RAISE EXCEPTION 'patient_merge_preview: that pair is outside your clinics' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object(
    'fields', (SELECT jsonb_agg(jsonb_build_object('field', v.f, 'keep', v.kv, 'drop', v.dv, 'differs', v.kv IS DISTINCT FROM v.dv) ORDER BY v.o)
                 FROM (VALUES (1, 'full_name', k.full_name, d.full_name), (2, 'full_name_ne', k.full_name_ne, d.full_name_ne),
                              (3, 'date_of_birth', k.date_of_birth::text, d.date_of_birth::text), (4, 'email', k.email, d.email),
                              (5, 'old_file_no', k.old_file_no, d.old_file_no), (6, 'gender', k.gender, d.gender), (7, 'address', k.address, d.address)) v(o, f, kv, dv)),
    'moves', jsonb_build_object(
      'bookings', (SELECT count(*) FROM public.bookings b WHERE b.customer_id = p_drop),
      'next_booking', (SELECT min(b.date) FROM public.bookings b WHERE b.customer_id = p_drop AND b.status IN ('Pending', 'Confirmed') AND b.date >= v_today),
      'message_threads', (SELECT count(*) FROM public.conversations cv WHERE cv.customer_id = p_drop),
      'alerts', (SELECT count(*) FROM public.patient_alerts a WHERE a.customer_id = p_drop AND a.removed_at IS NULL),
      'forms', (SELECT count(*) FROM public.form_submissions s WHERE s.customer_id = p_drop),
      'consent_date', (SELECT max((ch.recorded_at AT TIME ZONE 'Asia/Kathmandu')::date) FROM public.patient_channels ch
                        WHERE ch.customer_id = p_drop AND ch.purpose = 'marketing' AND ch.status = 'agreed'),
      'notes', (SELECT count(*) FROM public.treatment_notes tn WHERE tn.customer_id = p_drop)));
END $$;

-- merge with picks. p_picks: { field: "drop" | "keep" } over a fixed whitelist; "drop" takes the dropped record's value for that field (when it
-- has one), anything else keeps the kept record's value and fills blanks from the dropped one, as in 019. Nothing is ever interpolated.
-- A manager may only merge a pair that touches one of their branches (the owner: any pair). The audit row holds field NAMES, never values.
-- The arity changes (p_picks is new), so 019's 3-argument function is dropped; the rollback puts it back.
DROP FUNCTION public.act_duplicates_merge(uuid, uuid, jsonb);
CREATE FUNCTION public.act_duplicates_merge(p_keep uuid, p_drop uuid, p_ctx jsonb DEFAULT NULL, p_picks jsonb DEFAULT NULL) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb; v_org uuid; v_inputs jsonb; v_res jsonb; v_code text; v_msg text; k public.customers; d public.customers; v_bad text; v_from_drop text[] := '{}';
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN RETURN public._pt_err(ctx); END IF;
  v_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('keep', p_keep, 'drop', p_drop) || public._act_ctx_inputs(p_ctx, ctx);
  IF NOT public._pt_ok(ctx, ARRAY['manager', 'admin']) THEN
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can merge patients.', p_keep, NULL, 'customers');
  END IF;
  IF p_picks IS NOT NULL THEN
    IF jsonb_typeof(p_picks) <> 'object' THEN
      RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'INVALID_INPUT', 'Picks must be an object of field: "keep" or "drop".', p_keep, NULL, 'customers');
    END IF;
    SELECT e.key INTO v_bad FROM jsonb_each(p_picks) e
     WHERE e.key NOT IN ('full_name', 'full_name_ne', 'email', 'date_of_birth', 'old_file_no', 'gender', 'address') OR e.value NOT IN ('"keep"'::jsonb, '"drop"'::jsonb) LIMIT 1;
    IF v_bad IS NOT NULL THEN
      RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'INVALID_INPUT', 'That field or choice cannot be picked.', p_keep, NULL, 'customers');
    END IF;
    v_from_drop := ARRAY(SELECT e.key FROM jsonb_each_text(p_picks) e WHERE e.value = 'drop' ORDER BY e.key);
    v_inputs := v_inputs || jsonb_build_object('picked_from_drop', to_jsonb(v_from_drop));
  END IF;
  SELECT * INTO k FROM public.customers WHERE id = p_keep AND org_id = v_org AND erased_at IS NULL;
  SELECT * INTO d FROM public.customers WHERE id = p_drop AND org_id = v_org AND erased_at IS NULL;
  IF k.id IS NULL OR d.id IS NULL OR p_keep = p_drop THEN
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'INVALID_INPUT', 'Choose two different patients of this clinic group.', p_keep, NULL, 'customers');
  END IF;
  -- scope rule: must agree with patient_merge_preview, which uses _home_scope(NULL) (same meaning: either side in one of the manager's branches)
  IF ctx ->> 'role' = 'manager' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(ctx -> 'branch_ids') b WHERE b::uuid IN (k.branch_id, d.branch_id)) THEN
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'FORBIDDEN', 'That pair is outside your clinics.', p_keep, NULL, 'customers');
  END IF;
  BEGIN
    v_res := public._merge_customer_rows(p_keep, p_drop, (ctx ->> 'user_id')::uuid);
    IF cardinality(v_from_drop) > 0 THEN
      UPDATE public.customers c SET
        full_name     = CASE WHEN 'full_name' = ANY (v_from_drop)     THEN COALESCE(NULLIF(btrim(d.full_name), ''), c.full_name) ELSE c.full_name END,
        full_name_ne  = CASE WHEN 'full_name_ne' = ANY (v_from_drop)  THEN COALESCE(NULLIF(btrim(d.full_name_ne), ''), c.full_name_ne) ELSE c.full_name_ne END,
        email         = CASE WHEN 'email' = ANY (v_from_drop)         THEN COALESCE(NULLIF(btrim(d.email), ''), c.email) ELSE c.email END,
        date_of_birth = CASE WHEN 'date_of_birth' = ANY (v_from_drop) THEN COALESCE(d.date_of_birth, c.date_of_birth) ELSE c.date_of_birth END,
        old_file_no   = CASE WHEN 'old_file_no' = ANY (v_from_drop)   THEN COALESCE(NULLIF(btrim(d.old_file_no), ''), c.old_file_no) ELSE c.old_file_no END,
        gender        = CASE WHEN 'gender' = ANY (v_from_drop)        THEN COALESCE(NULLIF(btrim(d.gender), ''), c.gender) ELSE c.gender END,
        address       = CASE WHEN 'address' = ANY (v_from_drop)       THEN COALESCE(NULLIF(btrim(d.address), ''), c.address) ELSE c.address END
       WHERE c.id = p_keep;
    END IF;
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, v_code, v_msg, p_keep, NULL, 'customers');
  END;
  RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, true, v_res, NULL, NULL, p_keep, NULL, 'customers');   -- not undoable
END $$;

-- 4b. the tab counts (after patient_duplicate_pairs, which it counts): one row; owes is NULL without money access, duplicates NULL unless manager / owner ------------------------------
-- Counts follow the branch and the search, not the practitioner / treatment / last-visit filters.
CREATE FUNCTION public.patient_view_counts(p_branch uuid DEFAULT NULL, p_q text DEFAULT NULL)
RETURNS TABLE ("all" bigint, today bigint, upcoming bigint, attention bigint, owes bigint, lapsed bigint, "new" bigint, mine bigint, alerts_to_confirm bigint, duplicates bigint)
    LANGUAGE sql STABLE SET search_path = public
    AS $$
  SELECT count(*), count(*) FILTER (WHERE f.f_today), count(*) FILTER (WHERE f.f_upcoming), count(*) FILTER (WHERE f.f_attention),
         CASE WHEN public.can_read_money() THEN count(*) FILTER (WHERE f.f_owes) END,
         count(*) FILTER (WHERE f.f_lapsed), count(*) FILTER (WHERE f.f_new), count(*) FILTER (WHERE f.f_mine), count(*) FILTER (WHERE f.f_alerts),
         CASE WHEN public.get_user_role()::text IN ('manager', 'admin') THEN (SELECT count(*) FROM public.patient_duplicate_pairs()) END
    FROM public._patient_facts(p_branch, p_q, false, true) f;
$$;

-- 5. practitioner "My patients today" --------------------------------------------------------------------------------------------
-- One row per live booking today (not Cancelled / No Show) where the caller is the dentist (bookings.dentist_id or booking_dentists).
-- Practitioner, manager and owner only: front desk is refused (the last note is clinical). INVOKER, so the note policy decides the last
-- note: a role that may not read notes gets NULL there, not an error. form_state: done (every required form signed and in date) |
-- not_signed (a link was sent and is still open) | due (nothing sent). A caller with no practitioner profile gets no rows.
CREATE FUNCTION public.practitioner_today()
RETURNS TABLE (booking_id uuid, start_time time, end_time time, status text, in_chair boolean, customer_id uuid, patient_no integer, patient_name text,
               treatment_name text, chair_name text, alerts jsonb, form_state text, last_note_on date, last_note_excerpt text)
    LANGUAGE plpgsql STABLE SET search_path = public
    AS $$
#variable_conflict use_column
DECLARE v_role text := public.get_user_role()::text; v_me uuid := public.get_user_dentist_id(); v_today date := public._home_today(); v_org uuid := public.get_user_org_id();
BEGIN
  IF v_role IS NULL OR v_role NOT IN ('practitioner', 'manager', 'admin') THEN RAISE EXCEPTION 'practitioner_today: practitioners, managers and the owner only' USING ERRCODE = '42501'; END IF;
  IF v_me IS NULL THEN RETURN; END IF;
  RETURN QUERY
  SELECT b.id, b.start_time, b.end_time, b.status::text, b.status = 'In-Progress', c.id, c.patient_no, c.full_name,
         COALESCE(b.treatment_name_snapshot, tr.name), COALESCE(ch.name, b.chair_name_snapshot),
         (SELECT COALESCE(jsonb_agg(jsonb_build_object('type', t.type, 'text', t.text, 'severity', t.severity, 'confirmed', t.confirmed_at IS NOT NULL)
                                    ORDER BY CASE t.severity WHEN 'danger' THEN 0 WHEN 'caution' THEN 1 ELSE 2 END, t.created_at), '[]'::jsonb)
            FROM (SELECT a.type, a.text, a.severity, a.confirmed_at, a.created_at FROM public.patient_alerts a
                   WHERE a.customer_id = c.id AND a.removed_at IS NULL
                   ORDER BY CASE a.severity WHEN 'danger' THEN 0 WHEN 'caution' THEN 1 ELSE 2 END, a.created_at LIMIT 3) t),
         CASE WHEN NOT EXISTS (SELECT 1 FROM public.form_templates ft WHERE ft.required AND ft.is_active AND (ft.org_id IS NULL OR ft.org_id = v_org)
                                  AND NOT EXISTS (SELECT 1 FROM public.form_submissions s WHERE s.customer_id = c.id AND s.template_id = ft.id AND s.status = 'signed'
                                                     AND s.signed_at > now() - make_interval(days => ft.valid_days))) THEN 'done'
              WHEN EXISTS (SELECT 1 FROM public.form_submissions s WHERE s.customer_id = c.id AND s.status = 'sent' AND (s.expires_at IS NULL OR s.expires_at > now())) THEN 'not_signed'
              ELSE 'due' END,
         ln.d, ln.x
    FROM public.bookings b
    JOIN public.customers c ON c.id = b.customer_id AND c.org_id = v_org AND c.erased_at IS NULL
    LEFT JOIN public.treatments tr ON tr.id = b.treatment_id
    LEFT JOIN public.chairs ch ON ch.id = b.chair_id
    LEFT JOIN LATERAL (SELECT (tn.created_at AT TIME ZONE 'Asia/Kathmandu')::date AS d, left(split_part(tn.note, E'\n', 1), 160) AS x
                         FROM public.treatment_notes tn WHERE tn.customer_id = c.id ORDER BY tn.created_at DESC LIMIT 1) ln ON true
   WHERE b.date = v_today AND b.status NOT IN ('Cancelled', 'No Show')
     AND (b.dentist_id = v_me OR EXISTS (SELECT 1 FROM public.booking_dentists bd WHERE bd.booking_id = b.id AND bd.dentist_id = v_me))
   ORDER BY b.start_time, c.full_name;
END $$;

-- 6. grants -----------------------------------------------------------------------------------------------------------------------
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.patient_list(uuid, text, text, uuid, text, text, text, text, integer, integer, boolean)', 'public.patient_view_counts(uuid, text)',
    'public.patient_duplicate_pairs()', 'public.patient_merge_preview(uuid, uuid)', 'public.act_duplicates_merge(uuid, uuid, jsonb, jsonb)',
    'public.practitioner_today()',
    -- INVOKER helpers the readers above call as the caller: they return nothing the caller could not read
    'public._patient_facts(uuid, text, boolean, boolean)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', f);
  END LOOP;
  REVOKE ALL ON FUNCTION public._pt_name_alike(text, text) FROM PUBLIC, anon, authenticated, service_role;   -- only patient_duplicate_pairs (DEFINER) calls it
END $$;

-- Index: none. bookings (customer_id) exists (013) and every per-patient subquery above starts from it. Add one only with EXPLAIN evidence
-- (CMD-101 brief: p95 of the list read at 1,000+ patients per branch over 300 ms); that evidence is in the ticket, not here.

COMMIT;
