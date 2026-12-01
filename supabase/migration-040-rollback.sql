-- migration-040 rollback (CMD-101): drops what 040 adds and puts 019's 3-argument act_duplicates_merge back (copied from 019, same grants).
BEGIN;
DROP FUNCTION IF EXISTS public.practitioner_today();
DROP FUNCTION IF EXISTS public.patient_merge_preview(uuid, uuid);
DROP FUNCTION IF EXISTS public.patient_duplicate_pairs();
DROP FUNCTION IF EXISTS public.patient_view_counts(uuid, text);
DROP FUNCTION IF EXISTS public.patient_list(uuid, text, text, uuid, text, text, text, text, integer, integer, boolean);
DROP FUNCTION IF EXISTS public._patient_facts(uuid, text, boolean, boolean);
DROP FUNCTION IF EXISTS public._pt_name_alike(text, text);
DROP FUNCTION IF EXISTS public.act_duplicates_merge(uuid, uuid, jsonb, jsonb);

CREATE FUNCTION public.act_duplicates_merge(p_keep uuid, p_drop uuid, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ctx jsonb; v_org uuid; v_inputs jsonb; v_res jsonb; v_code text; v_msg text; k public.customers; d public.customers;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN RETURN public._pt_err(ctx); END IF;
  v_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('keep', p_keep, 'drop', p_drop) || public._act_ctx_inputs(p_ctx, ctx);
  IF NOT public._pt_ok(ctx, ARRAY['manager', 'admin']) THEN
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'FORBIDDEN', 'Only a manager or the owner can merge patients.', p_keep, NULL, 'customers');
  END IF;
  SELECT * INTO k FROM public.customers WHERE id = p_keep AND org_id = v_org AND erased_at IS NULL;
  SELECT * INTO d FROM public.customers WHERE id = p_drop AND org_id = v_org AND erased_at IS NULL;
  IF k.id IS NULL OR d.id IS NULL OR p_keep = p_drop THEN
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'INVALID_INPUT', 'Choose two different patients of this clinic group.', p_keep, NULL, 'customers');
  END IF;
  BEGIN
    v_res := public._merge_customer_rows(p_keep, p_drop, (ctx ->> 'user_id')::uuid);
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, false, NULL, v_code, v_msg, p_keep, NULL, 'customers');
  END;
  RETURN public._act_finish(ctx, 'duplicates.merge', v_org, public._pt_branch(ctx), v_inputs, true, v_res, NULL, NULL, p_keep, NULL, 'customers');   -- not undoable
END $$;
REVOKE ALL ON FUNCTION public.act_duplicates_merge(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.act_duplicates_merge(uuid, uuid, jsonb) TO authenticated, service_role;
COMMIT;
