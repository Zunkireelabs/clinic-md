-- migration-028-rollback (CMD-180): undo migration-028. Revert the CLIENT first (nothing in src/ uses these yet; CMD-163 will).
-- Drops team_day, act_attendance_mark_leave and the four tables: every schedule, one-day change, leave row and team rule is LOST, and so is users.phone (the phone numbers).
-- action_log rows for attendance.mark_leave stay (the log is append-only); their target rows are gone. users / branches keep nothing from 028. Run as postgres, local first.
BEGIN;
DROP FUNCTION IF EXISTS public.act_attendance_mark_leave(uuid, uuid, date, text, text, text, jsonb);
DROP FUNCTION IF EXISTS public.team_day(uuid, date);
DROP TABLE IF EXISTS public.leave_request;
DROP TABLE IF EXISTS public.staff_shift_override;
DROP TABLE IF EXISTS public.staff_shift_pattern;
DROP TABLE IF EXISTS public.team_rules;
DROP FUNCTION IF EXISTS public._leave_no_overlap();
DROP FUNCTION IF EXISTS public._team_person_guard();
ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_phone_format;
ALTER TABLE public.users DROP COLUMN IF EXISTS phone;
ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_id_org_id_key;
ALTER TABLE public.branches DROP CONSTRAINT IF EXISTS branches_id_org_id_key;
DELETE FROM public.schema_migrations WHERE version = '028';
COMMIT;
