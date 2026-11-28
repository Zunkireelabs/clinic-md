# CMD-150 step 0: Home data inventory (Builder C, 2026-11-27)

Read-only inventory of the data Home (CMD-76) needs, from `origin/main` @ d70cf85 and the approved Home boards (canvas page "home", 20 desktop boards; the
front-desk Normal board is `Main.dc.html`). Nothing was run against a DB: every EXISTS is from reading migration files. Line numbers are in the file named.
The lead's decisions that followed this inventory are in `CMD-150-home-data.md` §2; where the two differ, the brief wins.

## 0. Headline
- EXISTS: bookings, chairs, payments, attendance, dentist_attendance (schema.sql); action_log (012:27), booking_flags (012:86), conversations + hand-offs
  (013:63, :742), agent_work_items (016:56), the work_queue view (016:155), ai_budgets / ai_spend (016:88/:104), ai_budget_status() (016:539),
  _ai_block_reason() (016:440), patient_alerts (019:230), consultations.signed_at (020:45, :292).
- MISSING: a stored "handled by agents" share, per-user "last looked at Home", Setup checklist steps, a Collections agent, Scribe style suggestions, autonomy
  suggestions/requests, double-booking detection, a walk-in flag, pre-visit summaries, staff shift/due time, leave records, an "AI service is not responding" state.

## 1. Roles and scoping that already exist
- user_role = admin, admin_viewer, manager, staff, practitioner. Front desk = staff; owner = admin / admin_viewer.
- Caller helpers (STABLE SECURITY DEFINER): get_user_role() schema.sql:2226, get_user_org_id() :2207, get_user_branch_ids() :2196 (users.branch_id UNION
  user_branches), get_user_dentist_id() 011:43.
- RLS read scope: admin / admin_viewer whole org; staff and manager their branches; practitioner only own bookings (is_my_booking 011:54) or own patients
  (is_my_patient 013:185).

## 2. Section by section (item | roles | board copy | status / where / scope | ambiguity)
HEADER
- H1 | all | "Good morning|afternoon|evening, {first name}"; practitioner "Dr. {surname}" | users.full_name; from the session, no query.
- Count line, front desk | staff | "Saturday 21 November · 14 patients today · 4 things need you"; Empty "· day done · nothing needs you"; Error drops the patients count.
- Count line, practitioner | practitioner | "· 7 patients today · 2 notes to sign"; Empty "· all 7 patients seen · every note signed".
- Count line, manager | manager | "· Lalitpur branch · 31 bookings today · 5 things need you"; Empty "· day closed at 6:10 pm" (source of "closed" UNVERIFIED).
- Count line, owner | admin / admin_viewer | "· 2 branches · 52 bookings today · 3 things need you"; first day "… 4 of 8 setup steps done" (Setup is out of v1).
- Number + badge, front desk / manager / owner | "Handled by agents this week 68% / Up from 61%" (owner "…, both branches 64% / Up from 58%") | MISSING (no stored definition).
- Number + badge, practitioner | "Notes signed the same day 92% / Up from 85%" | consultations.signed_at (020:45; sign sets status='completed', signed_at=now() at 020:325).
  Front desk is blocked from consultations by the RESTRICTIVE policy frontdesk_no_consultations (019:330).
NEEDS YOU (urgent first; badge = items shown). View work_queue (016:155) = open agent_work_items + conversations in state needs_person, security_invoker.
- Urgent hand-off, discount hand-off, clinical hand-off: conversations (013:63: urgent, handoff_reason, handoff_summary, practitioner_id, assigned_to/by/at/note);
  written by act_conversation_handoff (013:742). Practitioner RLS is is_my_patient(customer_id), not practitioner_id.
- Draft to approve: agent_work_items kind='approval' (proposed_action, proposed_inputs, sources, customer_id). Approve/Edit/Reject = act_work_approve/act_work_reject (016:830/:916).
- Not confirmed: booking_flags kind='not_confirmed' (012:86; one open per booking; raised by agent_scan_not_confirmed 017:249 / act_booking_flag_not_confirmed 012:481).
  A grouped card (one card, N bookings). Not in work_queue.
- Rule card (paused): count of conversations state='needs_person' (needs_person_since).
- Collections batch: MISSING (no Collections agent, no dues-reminder playbook, no dues table).
- Double booking: MISSING detection; computable from bookings (chair_id, start/end).
- Attendance: PARTIAL (attendance, dentist_attendance with a 'Leave' value exist); MISSING shift/due time and non-dentist leave.
- Autonomy suggestion / request: PARTIAL (playbooks.level, agent_settings.max_level, approved vs edited work items give the stats); MISSING suggestion, request and dismissal records.
- Notes to sign: consultations with ai_draft / ai_drafted_at (020:39/:43) and signed_at IS NULL; RLS 006:261 + 011. Not an agent_work_item, not in work_queue.
- Scribe style suggestion, morning briefing: MISSING.
- Budget warning: ai_budget_status(p_org) returns spent, amount, pct, state (none|ok|warn|used_up), month (016:539) but is granted to service_role only (016:1028-1030);
  _ai_block_reason(org, branch, agent) (016:440) returns NULL | AI_OFF | AGENT_OFF | BUDGET_USED_UP and is revoked from everyone (016:1012). Home needs wrappers.
TODAY
- Front desk schedule rows: bookings (date, start_time, status Pending|Confirmed|In-Progress|Completed|Cancelled|No Show, chair_id, dentist_id, *_snapshot names, customer_name).
- Practitioner "My patients today": bookings via is_my_booking; chips from patient_alerts (019:230; readable by every role with a role, 019:310); "New patient" derivable;
  "Scribe prepared summaries" MISSING.
- Manager tiles: Bookings, Confirmed, Chairs in use %, Collected of expected, Not confirmed. payments (amount, created_at) under can_read_money (014:13: no practitioner).
  Walk-in MISSING (no column). Branch hours: branches.open_time / close_time.
- Manager staff list: users + dentists + attendance + dentist_attendance + bookings; MISSING due time, lateness, assistant title.
- Owner branch rows and "My patients": per-branch counts from the same tables; "My patients" needs users.dentist_id on an admin (011:87 set_user_access: UNVERIFIED).
DONE BY AGENTS
- action_log (012:27): actor_kind person|agent|rule|system|patient, actor_agent, action, ok, inputs, result, target_table/target_id, created_at, undo jsonb
  (kind, expires_at, min_role, rows), undone_by_action. RLS 012:58: admin org-wide, staff/manager branch, practitioner only rows targeting their own bookings.
  Undo available = undo IS NOT NULL AND undone_by_action IS NULL AND (undo->>'expires_at')::timestamptz > now() AND the caller's role meets min_role (016:310/:637).
- The sentences are NOT stored; the board aggregates ("11 patients confirmed"); window "since 6:00 pm yesterday / since you last looked" needs a last-view store: MISSING.
AGENTS PAUSED
- _ai_block_reason (see above). "AI service is not responding" has no source. "Paused at {time}" has no stored timestamp for a budget block (derivable from cumulative ai_spend).
SETUP CHECKLIST (owner, new clinic): MISSING as stored data; no pack, brain, import or weekday-hours tables found.

## 3. Needs-you is a union, not one query
work_queue covers hand-offs and approvals/exceptions only. Not in it: not-confirmed bookings (booking_flags), notes to sign (consultations), double bookings, attendance,
autonomy items, briefing, budget warning, Scribe suggestions; the rule card is derived. The count badge must be computed after the union and the role filter.
work_queue exposes no agent for conversation rows and no channel, patient name or phone.

## 4. Conventions for a new read function
- INVOKER vs DEFINER: tables/views read by RLS (work_queue is security_invoker, GRANT SELECT to authenticated, service_role, 016:164). Aggregates across RLS-hidden data use
  STABLE SECURITY DEFINER SET search_path = public with their own authorisation (is_my_patient 013:185, get_user_* schema.sql:2196-2226, can_read_money 014:13).
  Caller resolution in actions: ctx := public._act_resolve(p_ctx) (012:114; replaced 013:1244, 016:183). For plain reads use the get_user_* helpers.
- All branches: client OVERALL_BRANCH_ID = '__overall__' (api.js:34; isOverallBranch :35); api.js:49 omits the branch filter and lets RLS decide.
- GRANT/REVOKE (009): 009:27-61 revokes EXECUTE on every function from PUBLIC/anon/authenticated and re-grants anon only on v_public_allow (009:30-33); 009:292
  ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC. New functions: REVOKE ALL ... FROM PUBLIC, anon; GRANT EXECUTE ... TO authenticated (024 tail; 012:638-645).
- schema_migrations: schema.sql:1848; each migration ends INSERT INTO public.schema_migrations (version, name) VALUES (...) ON CONFLICT DO NOTHING; inside BEGIN/COMMIT.
  Rollback style: migration-024-rollback.sql (comment header, BEGIN; DROP FUNCTION IF EXISTS ...; DELETE FROM public.schema_migrations WHERE version = ...; COMMIT).
- tenant-isolation.sql: static FUNC section (about 298-315) fails anon/PUBLIC-executable functions; READ matrix (~224-233); work_queue rows ~2085-2113 show the (caller, table, filter,
  expected) matrix; section 3c2 (~1330-1362) shows the pg_temp helper style; pg_temp.fn_try (:321) returns 'denied'.
- src/services: writes in actions.js (runAction), reads in api.js (fetch*), platformApi.js is the precedent for a separate service file. Recommendation: src/services/homeApi.js.

## 5. Decisions the inventory asked for
Resolved in `CMD-150-home-data.md` §2 (the "handled by agents" definition, hiding what has no feature, no Setup checklist, and the lead's table).

## 6. Not verified (as of the inventory)
No SQL was run; later migrations (021 absent, 022, 023, 024) were not read in full for Home tables; board numbers are drawn examples; Loading and phone boards not read;
users.dentist_id for admin roles, consultations.session_date / dentist_id exact columns, branch weekday hours, whether Scribe drafts write action_log and the full actions.js map were unchecked.
