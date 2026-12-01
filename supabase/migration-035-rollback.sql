-- rollback of migration-035-team-leave (CMD-191): drops the leave actions and reads. leave_request itself (028) is untouched, so every request stays; only the screens' API goes.
-- action_log rows written by these actions stay (append-only).
BEGIN;
DROP FUNCTION IF EXISTS public.leave_booked_count(date, date, uuid);
DROP FUNCTION IF EXISTS public.leave_balances(uuid, date);
DROP FUNCTION IF EXISTS public.leave_bookings(uuid);
DROP FUNCTION IF EXISTS public.leave_list(uuid, boolean);
DROP FUNCTION IF EXISTS public.act_leave_cancel(uuid, jsonb);
DROP FUNCTION IF EXISTS public.act_leave_decline(uuid, text, jsonb);
DROP FUNCTION IF EXISTS public.act_leave_approve(uuid, jsonb);
DROP FUNCTION IF EXISTS public._leave_decide(jsonb, text, uuid, boolean, text, jsonb);
DROP FUNCTION IF EXISTS public.act_leave_add(uuid, uuid, text, date, date, text, text, jsonb);
DROP FUNCTION IF EXISTS public.act_leave_request(text, date, date, text, text, jsonb);
DROP FUNCTION IF EXISTS public._leave_check_input(text, date, date, text, text);
DROP FUNCTION IF EXISTS public._leave_may_manage(text, uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public._leave_is_self(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public._leave_target_role(uuid, uuid);
DROP FUNCTION IF EXISTS public._leave_used(uuid, uuid, text, date, date);
DROP FUNCTION IF EXISTS public._leave_days(date, date, text, date, date);
DROP FUNCTION IF EXISTS public._leave_year(uuid, date);
DELETE FROM public.schema_migrations WHERE version = '035';
COMMIT;
