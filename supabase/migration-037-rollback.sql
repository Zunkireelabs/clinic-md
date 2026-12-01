-- rollback of migration-037-team-people (CMD-195): drops the team-people reads and actions and puts the five access helpers and the own-profile policy back as schema.sql / 011 had them
-- (without the is_active test: after this a deactivated login has access again, which is the bug 037 fixed. Roll forward instead unless 037 itself is broken).
-- NOT undone, on purpose: people added by act_team_add_person (dentists rows) and people deactivated or reactivated stay as they are. action_log rows stay (append-only).
BEGIN;
DROP FUNCTION IF EXISTS public.act_team_reactivate(uuid, uuid, jsonb);
DROP FUNCTION IF EXISTS public.act_team_deactivate(uuid, uuid, jsonb);
DROP FUNCTION IF EXISTS public._team_set_active(jsonb, text, uuid, uuid, boolean);
DROP FUNCTION IF EXISTS public.act_team_update_profile(uuid, uuid, text, text, text, text[], text, boolean, jsonb);
DROP FUNCTION IF EXISTS public.act_team_add_person(text, uuid, text, text, text[], boolean, jsonb);
DROP FUNCTION IF EXISTS public.team_person_bookings(uuid, uuid);
DROP FUNCTION IF EXISTS public.team_people(uuid);
DROP FUNCTION IF EXISTS public._team_user_in_scope(jsonb, uuid);
DROP FUNCTION IF EXISTS public._team_future_booking_ids(uuid);

DROP POLICY "Users can read own profile" ON public.users;
CREATE POLICY "Users can read own profile" ON public.users FOR SELECT TO authenticated USING ((id = auth.uid()));

-- the originals. Every policy depends on these functions, so they are replaced, not dropped. CREATE OR REPLACE cannot remove a SET clause, hence the two ALTER ... RESET below
-- (get_user_role and get_user_branch_id had no search_path in schema.sql).
CREATE OR REPLACE FUNCTION public.get_user_role() RETURNS public.user_role LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT role FROM users WHERE id = auth.uid();
$$;
CREATE OR REPLACE FUNCTION public.get_user_org_id() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT org_id FROM users WHERE id = auth.uid();
$$;
CREATE OR REPLACE FUNCTION public.get_user_branch_id() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT branch_id FROM users WHERE id = auth.uid();
$$;
CREATE OR REPLACE FUNCTION public.get_user_branch_ids() RETURNS uuid[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT ARRAY(
    SELECT branch_id FROM public.users WHERE id = auth.uid() AND branch_id IS NOT NULL
    UNION
    SELECT branch_id FROM public.user_branches WHERE user_id = auth.uid()
  );
$$;
CREATE OR REPLACE FUNCTION public.get_user_dentist_id() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT dentist_id FROM public.users WHERE id = auth.uid();
$$;
ALTER FUNCTION public.get_user_role() RESET search_path;
ALTER FUNCTION public.get_user_branch_id() RESET search_path;

DELETE FROM public.schema_migrations WHERE version = '037';
COMMIT;
