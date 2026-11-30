-- migration-027 (CMD-175): patient erase also removes the X-ray and photo files and clears their paths.
--
-- NOT applied to production. Requires 019 (act_patient_erase). Rollback: migration-027-rollback.sql. Apply to prod right BEFORE the new
-- patient-erase edge function is deployed: the old function does not know IMAGE_FILES_REMAIN, so between the two an erase of a patient who
-- has images is refused (nothing is lost; the owner retries once the function is live). The new function on the old SQL is harmless.
-- THIS CHANGES THE 020 LOCK TRIGGER (consultation_lock_signed) as well as act_patient_erase: 020 blocked erase from relabelling a SIGNED note, so
-- erasing any patient with a signed note failed with SIGNED_LOCKED, after their files were already deleted. The trigger gets one narrow branch.
-- Changes act_patient_erase and consultation_lock_signed (CREATE OR REPLACE; grants stay); touches no rows, so no preflight.
--
-- The gap: 019 refused (AUDIO_FILES_REMAIN) while a recording of the patient existed, and cleared audio_paths, but never looked at
-- consultation-images: X-rays and clinical photos stayed in Storage and on the row, still shown in the chart after an erase.
-- Now, same order as audio: refuse with IMAGE_FILES_REMAIN while any file listed in xray_image_paths / photo_image_paths still exists in
-- consultation-images; the edge function deletes them through the Storage API (service_role bypasses the 026 signed-note lock), asks again,
-- and this function then clears both path columns. SQL never deletes storage.objects.
BEGIN;

-- The signed-note guard: erase must be able to relabel a SIGNED note (019 could not: SIGNED_LOCKED, after the files were already deleted).
CREATE OR REPLACE FUNCTION public.consultation_lock_signed() RETURNS trigger
    LANGUAGE plpgsql SET search_path = public      -- NOT security definer (see the header)
    AS $$
DECLARE
  v_client boolean := current_user IN ('authenticated', 'anon');
  v_fn_only text[] := ARRAY['recording_consent', 'recording_consent_at', 'recording_consent_by', 'recording_consent_device', 'recording_consent_script',
                            'transcript_segments', 'ai_drafted_at', 'ai_provider', 'ai_model', 'ai_inputs', 'ai_draft', 'note_sources',
                            'signed_at', 'signed_by', 'signed_by_name', 'edited_sections', 'audio_deleted_at'];
  v_free text[] := ARRAY['additional_notes', 'attended_by_names', 'updated_at'];
  v_new jsonb := to_jsonb(NEW); v_old jsonb; k text;
BEGIN
  -- Rule A
  IF v_client THEN
    IF TG_OP = 'INSERT' THEN
      FOREACH k IN ARRAY v_fn_only LOOP
        IF k = 'transcript_segments' THEN
          IF NEW.transcript_segments IS DISTINCT FROM '[]'::jsonb THEN
            RAISE EXCEPTION 'FUNCTION_ONLY_COLUMN: % is written by the server only', k USING ERRCODE = '42501';
          END IF;
        ELSIF v_new -> k IS DISTINCT FROM 'null'::jsonb THEN
          RAISE EXCEPTION 'FUNCTION_ONLY_COLUMN: % is written by the server only', k USING ERRCODE = '42501';
        END IF;
      END LOOP;
    ELSE
      v_old := to_jsonb(OLD);
      FOREACH k IN ARRAY v_fn_only LOOP
        IF v_new -> k IS DISTINCT FROM v_old -> k THEN
          RAISE EXCEPTION 'FUNCTION_ONLY_COLUMN: % is written by the server only', k USING ERRCODE = '42501';
        END IF;
      END LOOP;
    END IF;
  END IF;

  -- Rule B
  IF TG_OP = 'UPDATE' AND OLD.signed_at IS NOT NULL THEN
    v_old := coalesce(v_old, to_jsonb(OLD));
    IF NEW.signed_at IS NULL AND current_user NOT IN ('authenticated', 'anon', 'service_role') THEN
      RETURN NEW;                                    -- consultation_unsign (it enforces the signer and the 15-minute window)
    END IF;
    IF current_user = 'service_role'
       AND NEW.audio_paths <@ OLD.audio_paths
       AND (v_new - v_free - 'audio_paths' - 'audio_deleted_at') = (v_old - v_free - 'audio_paths' - 'audio_deleted_at') THEN
      RETURN NEW;                                    -- retention: audio fields only, and only removing paths
    END IF;
    -- 027 (CMD-175): patient erase (act_patient_erase) may blank a signed note: relabel it and clear transcript, audio and image paths. Only when the
    -- patient row is already erased (erase writes customers first), only those five columns change, and the NEW values are the erase values
    -- (the erased label, no transcript, empty arrays), so this can blank a row but never write content into it. Not a client: authenticated/anon
    -- are excluded (any other SECURITY DEFINER function runs as the owner too, but none of them can produce these exact values; see the handoff).
    IF current_user NOT IN ('authenticated', 'anon')
       AND NEW.transcript IS NULL AND NEW.audio_paths = '{}' AND NEW.xray_image_paths = '{}' AND NEW.photo_image_paths = '{}'
       AND EXISTS (SELECT 1 FROM public.customers cu WHERE cu.id = NEW.customer_id AND cu.erased_at IS NOT NULL AND cu.full_name LIKE 'Erased patient P-%' AND cu.full_name = NEW.patient_name)
       AND (v_new - v_free - 'patient_name' - 'transcript' - 'audio_paths' - 'xray_image_paths' - 'photo_image_paths')
           = (v_old - v_free - 'patient_name' - 'transcript' - 'audio_paths' - 'xray_image_paths' - 'photo_image_paths') THEN
      RETURN NEW;
    END IF;
    IF (v_new - v_free) IS DISTINCT FROM (v_old - v_free) THEN
      RAISE EXCEPTION 'SIGNED_LOCKED: this consultation note is signed and can no longer be changed' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION public.act_patient_erase(p_customer uuid, p_request_path text, p_typed_name text, p_ctx jsonb DEFAULT NULL) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  ctx jsonb; v_org uuid; v_inputs jsonb; c public.customers; v_label text; v_prefix text; v_n_conv int; v_n_ch int; v_n_book int; v_n_cons int; v_n_out int;
  v_auth uuid[]; v_code text; v_msg text;
BEGIN
  ctx := public._act_resolve(p_ctx);
  IF NOT (ctx ->> 'ok')::boolean THEN RETURN public._pt_err(ctx); END IF;
  v_org := (ctx ->> 'org_id')::uuid;
  v_inputs := jsonb_build_object('customer_id', p_customer, 'request_path', p_request_path) || public._act_ctx_inputs(p_ctx, ctx);   -- the typed name is never logged
  IF NOT public._pt_ok(ctx, ARRAY['admin']) THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'FORBIDDEN', 'Only the owner can erase a patient.', p_customer, NULL, 'customers');
  END IF;
  SELECT * INTO c FROM public.customers WHERE id = p_customer AND org_id = v_org FOR UPDATE;
  IF c.id IS NULL THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'PATIENT_NOT_FOUND', 'Patient not found.', p_customer, NULL, 'customers');
  END IF;
  IF c.erased_at IS NOT NULL THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'ALREADY_ERASED', 'This patient was already erased.', p_customer, NULL, 'customers');
  END IF;
  v_prefix := v_org::text || '/' || c.id::text || '/';
  IF p_request_path IS NULL OR left(p_request_path, length(v_prefix)) <> v_prefix
     OR NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'erase-requests' AND o.name = p_request_path) THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'REQUEST_FILE_MISSING', 'Upload the patient''s written request first.', p_customer, NULL, 'customers');
  END IF;
  IF public._norm_name(p_typed_name) <> public._norm_name(c.full_name) THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'NAME_MISMATCH', 'The typed name does not match the patient.', p_customer, NULL, 'customers');
  END IF;
  IF EXISTS (SELECT 1 FROM public.consultations cs CROSS JOIN LATERAL unnest(cs.audio_paths) p
              JOIN storage.objects o ON o.bucket_id = 'consultation-audio' AND o.name = p WHERE cs.customer_id = c.id) THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'AUDIO_FILES_REMAIN',
                              'The recordings must be deleted first (use the erase service).', p_customer, NULL, 'customers');
  END IF;
  IF EXISTS (SELECT 1 FROM public.consultations cs CROSS JOIN LATERAL unnest(cs.xray_image_paths || cs.photo_image_paths) p
              JOIN storage.objects o ON o.bucket_id = 'consultation-images' AND o.name = p WHERE cs.customer_id = c.id) THEN
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, 'IMAGE_FILES_REMAIN',
                              'The X-rays and photos must be deleted first (use the erase service).', p_customer, NULL, 'customers');
  END IF;
  v_label := public._pt_label(c.patient_no);
  BEGIN
    -- threads and recordings' transcripts
    SELECT count(*) INTO v_n_conv FROM public.conversations WHERE customer_id = c.id;
    DELETE FROM public.conversations WHERE customer_id = c.id;                       -- messages cascade
    SELECT count(*) INTO v_n_ch FROM public.patient_channels WHERE customer_id = c.id;
    DELETE FROM public.patient_channels WHERE customer_id = c.id;
    DELETE FROM public.outreach_messages WHERE customer_id = c.id;
    UPDATE public.agent_jobs SET status = 'skipped', last_error = 'PATIENT_ERASED' WHERE customer_id = c.id AND status = 'queued';
    UPDATE public.agent_work_items SET status = 'expired' WHERE customer_id = c.id AND status = 'open';
    -- patient login: the account row goes; the edge function removes the auth user (ids returned)
    SELECT COALESCE(array_agg(auth_user_id), '{}') INTO v_auth FROM public.customer_accounts WHERE customer_id = c.id;
    UPDATE public.bookings SET customer_account_id = NULL WHERE customer_id = c.id AND customer_account_id IS NOT NULL;
    DELETE FROM public.customer_accounts WHERE customer_id = c.id;
    -- the clinical and money rows stay; only the name / contact copies on them are relabelled
    UPDATE public.bookings SET customer_name = v_label, customer_phone = NULL, customer_email = NULL, special_requests = NULL WHERE customer_id = c.id;
    GET DIAGNOSTICS v_n_book = ROW_COUNT;
    UPDATE public.families SET contact_customer_id = NULL WHERE contact_customer_id = c.id;
    UPDATE public.customers SET full_name = v_label, full_name_ne = NULL, phone = NULL, email = NULL, notes = NULL, gender = NULL, date_of_birth = NULL, dob_bs = NULL,
           old_file_no = NULL, address = NULL, found_us = NULL, emergency_contact_name = NULL, emergency_contact_phone = NULL, language = NULL, preferred_channel = NULL,
           family_id = NULL, is_active = false, erased_at = now(), erased_by = (ctx ->> 'user_id')::uuid, erase_request_path = p_request_path
     WHERE id = c.id;
    -- after the customer row: the signed-note guard (consultation_lock_signed, below) only lets erase touch a note once its patient is erased
    UPDATE public.consultations SET patient_name = v_label, transcript = NULL, audio_paths = '{}', xray_image_paths = '{}', photo_image_paths = '{}' WHERE customer_id = c.id;
    GET DIAGNOSTICS v_n_cons = ROW_COUNT;
    INSERT INTO public.patient_erasures (org_id, customer_id, patient_no, request_path, erased_by, fields_wiped, counts)
    VALUES (v_org, c.id, c.patient_no, p_request_path, (ctx ->> 'user_id')::uuid,
            ARRAY['full_name', 'full_name_ne', 'phone', 'email', 'notes', 'gender', 'date_of_birth', 'dob_bs', 'old_file_no', 'address', 'found_us', 'emergency_contact',
                  'language', 'preferred_channel', 'family_link', 'message_threads', 'patient_channels', 'recordings', 'images', 'transcripts', 'patient_login'],
            jsonb_build_object('conversations', v_n_conv, 'channels', v_n_ch, 'bookings_relabelled', v_n_book, 'consultations_relabelled', v_n_cons));
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, false, NULL, v_code, v_msg, p_customer, NULL, 'customers');
  END;
  RETURN public._act_finish(ctx, 'patient.erase', v_org, public._pt_branch(ctx), v_inputs, true,
    jsonb_build_object('customer_id', c.id, 'label', v_label, 'auth_user_ids', to_jsonb(v_auth)), NULL, NULL, c.id, NULL, 'customers');   -- not undoable
END $$;

INSERT INTO public.schema_migrations (version, name) VALUES ('027', 'erase-images') ON CONFLICT DO NOTHING;

COMMIT;
