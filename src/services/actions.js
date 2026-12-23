import { supabase } from '../lib/supabase';

/**
 * Client wrapper for the server-side action layer (migration-012, CMD-78).
 *
 * An action is one thing the clinic can do, run in the database: permission check, validation against live data, the change,
 * one audit row (action_log) and, where possible, an undo. Screens and `api.js` call actions through `runAction`; they never
 * decide permissions or lifecycle rules themselves.
 *
 * Every action returns `{ ok, actionId, data, error }`; `error` is `{ code, message }` or null. `runAction` never throws for an
 * action refusal or an RPC/transport error: both come back as `ok: false` with an error object.
 */
const ACTIONS = {
  'booking.set_status': {
    rpc: 'act_booking_set_status',
    args: ({ bookingId, status, reason }) => ({ p_booking: bookingId, p_status: status, p_reason: reason ?? null }),
  },
  // `changes` may hold dentist_id and chair_id (id, or null to clear). A missing key means "leave as is".
  'booking.reschedule': {
    rpc: 'act_booking_reschedule',
    args: ({ bookingId, date, startTime, changes }) => ({ p_booking: bookingId, p_date: date, p_start_time: startTime, p_changes: changes ?? {} }),
  },
  // Migration 041 (CMD-216): the patient reached the front desk. Today's Confirmed bookings only; not staff attendance (CMD-196).
  'booking.check_in': { rpc: 'act_booking_check_in', args: ({ bookingId }) => ({ p_booking: bookingId }) },
  'booking.check_in_undo': { rpc: 'act_booking_check_in_undo', args: ({ bookingId }) => ({ p_booking: bookingId }) },
  'booking.flag_not_confirmed': {
    rpc: 'act_booking_flag_not_confirmed',
    args: ({ bookingId, reason }) => ({ p_booking: bookingId, p_reason: reason ?? null }),
  },
  undo: {
    rpc: 'act_undo',
    args: ({ actionId, reason }) => ({ p_action_id: actionId, p_reason: reason ?? null }),
  },

  // ── Home (CMD-76): approve or reject an agent draft, and take over or assign a hand-off. Existing RPCs (016, 013); permissions stay in them. ──
  // `editedInputs` is the edited draft for "Edit and approve" (null = approve as drafted).
  'approval.approve': {
    rpc: 'act_work_approve',
    args: ({ itemId, editedInputs }) => ({ p_item: itemId, p_edited_inputs: editedInputs ?? null }),
  },
  'approval.reject': {
    rpc: 'act_work_reject',
    args: ({ itemId, reason }) => ({ p_item: itemId, p_reason: reason ?? null }),
  },
  // A failed outgoing message is sent again as a NEW message linked by meta.retry_of (only a message whose status is failed; once).
  'message.retry': { rpc: 'act_message_retry', args: ({ messageId }) => ({ p_message: messageId }) },
  'conversation.take_over': { rpc: 'act_conversation_take_over', args: ({ conversationId }) => ({ p_conversation: conversationId }) },
  'conversation.assign': {
    rpc: 'act_conversation_assign',
    args: ({ conversationId, userId, note }) => ({ p_conversation: conversationId, p_user: userId, p_note: note ?? null }),
  },

  // ── Team (migration-028, CMD-180; window and undo: migration-038, CMD-196): a manager or the owner marks one person on leave for one day (default today), approved at once.
  // Only today and the past 7 days (OUT_OF_WINDOW otherwise); undoable for 24 hours (undo cancels the leave). ──
  // Give exactly one of userId (a login) and dentistId (a practitioner). `kind` defaults to 'other', `part` to 'full' (full | morning | afternoon).
  'attendance.mark_leave': {
    rpc: 'act_attendance_mark_leave',
    args: ({ userId, dentistId, date, kind, part, note }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_date: date ?? null, p_kind: kind ?? 'other', p_part: part ?? 'full', p_note: note ?? null }),
  },
  // ── Team attendance (migration-038, CMD-196). A manager (their branches) or the owner, today and the past 7 days, undoable for 24 hours. Exactly one of userId and dentistId. ──
  // mark_present: `time` is 'HH:MM' on the Kathmandu clock; omit it for now (today only: an earlier day needs it). `branchId` = the branch where they worked (default their own).
  'attendance.mark_present': {
    rpc: 'act_attendance_mark_present',
    args: ({ userId, dentistId, date, time, branchId }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_date: date ?? null, p_time: time ?? null, p_branch: branchId ?? null }),
  },
  // add_note: sets the day's note (1 to 500 characters); a new note replaces the old one.
  'attendance.add_note': {
    rpc: 'act_attendance_add_note',
    args: ({ userId, dentistId, date, note, branchId }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_date: date ?? null, p_note: note ?? null, p_branch: branchId ?? null }),
  },
  // ── Team leave (migration-035, CMD-191). Who may do what is decided in the database (a manager never decides their own or another manager's leave; the owner does). ──
  'leave.request': { rpc: 'act_leave_request', args: ({ kind, from, to, part, note }) => ({ p_kind: kind, p_from: from, p_to: to, p_part: part ?? 'full', p_note: note ?? null }) },
  // Give exactly one of userId (a login) and dentistId (a practitioner). Approved at once, source manager.
  'leave.add': {
    rpc: 'act_leave_add',
    args: ({ userId, dentistId, kind, from, to, part, note }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_kind: kind ?? 'other', p_from: from, p_to: to, p_part: part ?? 'full', p_note: note ?? null }),
  },
  'leave.approve': { rpc: 'act_leave_approve', args: ({ leaveId }) => ({ p_leave: leaveId }) },
  'leave.decline': { rpc: 'act_leave_decline', args: ({ leaveId, reason }) => ({ p_leave: leaveId, p_reason: reason }) },
  'leave.cancel': { rpc: 'act_leave_cancel', args: ({ leaveId }) => ({ p_leave: leaveId }) },
  // ── Team schedule (migration-034, CMD-185): a manager or the owner edits hours. Give exactly one of userId (a login) and dentistId (a practitioner). Nothing in the past. ──
  // days = [{ weekday 0-6 (0 = Sunday), start 'HH:MM', end, break_start?, break_end? }]; a weekday not listed is a day off.
  'team.set_pattern': {
    rpc: 'act_team_set_pattern',
    args: ({ userId, dentistId, branchId, days, appliesFrom, everyNWeeks }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_branch_id: branchId, p_days: days ?? [], p_applies_from: appliesFrom ?? null, p_every_n_weeks: everyNWeeks ?? 1 }),
  },
  // kind: hours | off | extra | other_branch; all but off need start and end. The change sits at branchId, the branch where the person works that day.
  'team.set_day': {
    rpc: 'act_team_set_day',
    args: ({ userId, dentistId, branchId, date, kind, start, end, reason }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_branch_id: branchId, p_date: date, p_kind: kind, p_start: start ?? null, p_end: end ?? null, p_reason: reason ?? null }),
  },
  'team.clear_day': {
    rpc: 'act_team_clear_day',
    args: ({ userId, dentistId, branchId, date }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_branch_id: branchId, p_date: date }),
  },
  'team.copy_week': { rpc: 'act_team_copy_week', args: ({ branchId, week }) => ({ p_branch_id: branchId, p_week: week ?? null }) },
  // ── Home Setup checklist (CMD-162): "Turn on confirmations and reminders" switches the follow-up agent on, then its playbooks. Existing RPCs (016); permissions stay in them. ──
  'agent.set_enabled': {
    rpc: 'act_agent_set_enabled',
    args: ({ agent, branchId, enabled }) => ({ p_agent: agent, p_branch: branchId ?? null, p_enabled: enabled }),
  },
  'playbook.set_enabled': { rpc: 'act_playbook_set_enabled', args: ({ playbookId, enabled }) => ({ p_playbook: playbookId, p_enabled: enabled }) },
  // ── Home autonomy suggestion (CMD-164): "Move to level 2" is the existing 016 playbook action; "Not now" writes one audit row (031) that starts a 14-day quiet period. ──
  'playbook.set_level': { rpc: 'act_playbook_set_level', args: ({ playbookId, level }) => ({ p_playbook: playbookId, p_level: level }) },
  'autonomy.dismiss': { rpc: 'act_autonomy_dismiss', args: ({ playbookId }) => ({ p_playbook: playbookId }) },

  // ── Patients (migration-019, CMD-100). Every write is an action with an audit row; nothing here writes the tables directly. ──
  // `data` is the patient's fields (full_name, phone, ...). An existing phone comes back as ok:false, error.code PHONE_EXISTS and
  // data.matches (the screen asks "same family?"); call again with joinCustomerId to add the new patient to that family.
  'patient.create': {
    rpc: 'act_patient_create',
    args: ({ data, branchId, joinCustomerId }) => ({ p_data: data ?? {}, p_branch: branchId ?? null, p_join_customer: joinCustomerId ?? null }),
  },
  'patient.update': {
    rpc: 'act_patient_update',
    args: ({ customerId, changes }) => ({ p_customer: customerId, p_changes: changes ?? {} }),
  },
  'alert.add': {
    rpc: 'act_alert_add',
    args: ({ customerId, type, text, details, severity }) => ({ p_customer: customerId, p_type: type, p_text: text, p_details: details ?? null, p_severity: severity ?? 'note' }),
  },
  'alert.confirm': { rpc: 'act_alert_confirm', args: ({ alertId }) => ({ p_alert: alertId }) },
  'alert.update': { rpc: 'act_alert_update', args: ({ alertId, changes }) => ({ p_alert: alertId, p_changes: changes ?? {} }) },
  'alert.remove': { rpc: 'act_alert_remove', args: ({ alertId }) => ({ p_alert: alertId }) },
  // give familyId (an existing family) or withCustomerId (a patient to start or join a family with)
  'family.link': {
    rpc: 'act_family_link',
    args: ({ customerId, familyId, withCustomerId }) => ({ p_customer: customerId, p_family: familyId ?? null, p_with_customer: withCustomerId ?? null }),
  },
  'family.unlink': { rpc: 'act_family_unlink', args: ({ customerId }) => ({ p_customer: customerId }) },
  'family.set_contact': { rpc: 'act_family_set_contact', args: ({ familyId, customerId }) => ({ p_family: familyId, p_customer: customerId }) },
  // send_link / start_on_device return data.token ONCE (the server keeps only its hash); build the URL from it and show it, never store it
  'form.send_link': { rpc: 'act_form_send_link', args: ({ customerId, templateId }) => ({ p_customer: customerId, p_template: templateId }) },
  'form.start_on_device': { rpc: 'act_form_start_on_device', args: ({ customerId, templateId }) => ({ p_customer: customerId, p_template: templateId }) },
  'form.record_typed': {
    rpc: 'act_form_record_typed',
    args: ({ customerId, templateId, answers }) => ({ p_customer: customerId, p_template: templateId, p_answers: answers ?? {} }),
  },
  // `evidence` is what the patient said, in their words (required)
  'consent.record_marketing_yes': {
    rpc: 'act_consent_marketing_yes',
    args: ({ customerId, channel, address, evidence }) => ({ p_customer: customerId, p_channel: channel ?? 'sms', p_address: address ?? null, p_evidence: evidence ?? '' }),
  },
  'patient.archive': { rpc: 'act_patient_archive', args: ({ customerId, reason }) => ({ p_customer: customerId, p_reason: reason ?? null }) },
  'patient.restore': { rpc: 'act_patient_restore', args: ({ customerId }) => ({ p_customer: customerId }) },
  // Erase goes through the `patient-erase` edge function: it deletes the recordings through the Storage API, then runs act_patient_erase.
  // The owner uploads the written request to the erase-requests bucket first (path "<org>/<customer>/<file>"), then passes that path.
  'patient.erase': {
    fn: 'patient-erase',
    args: ({ customerId, requestPath, typedName }) => ({ customerId, requestPath, typedName }),
  },
  // picks: { field: 'keep' | 'drop' } over the server's whitelist (full_name, full_name_ne, email, date_of_birth, old_file_no, gender, address)
  'duplicates.merge': { rpc: 'act_duplicates_merge', args: ({ keepId, dropId, picks }) => ({ p_keep: keepId, p_drop: dropId, p_picks: picks ?? null }) },
  'duplicates.dismiss': { rpc: 'act_duplicates_dismiss', args: ({ aId, bId }) => ({ p_a: aId, p_b: bId }) },
  'duplicates.link_family': { rpc: 'act_duplicates_link_family', args: ({ aId, bId }) => ({ p_a: aId, p_b: bId }) },
  // ── Team people (migration-037, CMD-195). Owner-only rules (deactivate / reactivate) and "blocked while there are live bookings" (code HAS_BOOKINGS) are decided in the database. ──
  // add_person makes a person with NO login (a practitioner or support profile). gender is 'Male' | 'Female' (the column requires it).
  'team.add_person': {
    rpc: 'act_team_add_person',
    args: ({ name, branchId, title, gender, specialties, takesBookings }) => ({ p_name: name, p_branch_id: branchId, p_title: title ?? null, p_gender: gender, p_specialties: specialties ?? [], p_takes_bookings: takesBookings ?? false }),
  },
  // Give exactly one of userId (a login with no profile: name, phone) and dentistId (a profile). A field left out is left alone; title '' clears it.
  'team.update_profile': {
    rpc: 'act_team_update_profile',
    args: ({ userId, dentistId, name, title, gender, specialties, phone, takesBookings }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null, p_name: name ?? null, p_title: title ?? null, p_gender: gender ?? null,
      p_specialties: specialties ?? null, p_phone: phone ?? null, p_takes_bookings: takesBookings ?? null }),
  },
  'team.deactivate': { rpc: 'act_team_deactivate', args: ({ userId, dentistId }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null }) },
  'team.reactivate': { rpc: 'act_team_reactivate', args: ({ userId, dentistId }) => ({ p_user_id: userId ?? null, p_dentist_id: dentistId ?? null }) },
  // Undo for the patient actions above (alert add / confirm / remove, family link / unlink), within 24 hours. Booking actions use `undo`.
  'patient.undo': { rpc: 'act_patient_undo', args: ({ actionId }) => ({ p_action_id: actionId }) },
};

export const ACTION_NAMES = Object.keys(ACTIONS);

/**
 * @param {string} name - one of ACTION_NAMES
 * @param {object} inputs - the action's inputs (see ACTIONS above)
 * @returns {Promise<{ok: boolean, actionId: string|null, data: any, error: {code: string, message: string}|null}>}
 */
export async function runAction(name, inputs = {}) {
  const def = ACTIONS[name];
  if (!def) throw new Error(`Unknown action: ${name}`); // a programming error, not a runtime refusal

  let data; let error;
  if (def.fn) {
    ({ data, error } = await supabase.functions.invoke(def.fn, { body: def.args(inputs) }));
    if (error) {   // a non-2xx reply still carries the action's JSON body
      let body = null;
      try { body = await error.context?.json?.(); } catch { /* not JSON */ }
      if (body && typeof body === 'object' && 'ok' in body) { data = body; error = null; }
    }
  } else {
    ({ data, error } = await supabase.rpc(def.rpc, def.args(inputs)));
  }
  if (error) {
    return { ok: false, actionId: null, data: null, error: { code: error.code || 'ACTION_FAILED', message: error.message || 'The action failed.' } };
  }
  if (!data || typeof data !== 'object') {
    return { ok: false, actionId: null, data: null, error: { code: 'ACTION_FAILED', message: 'The action returned nothing.' } };
  }
  return {
    ok: data.ok === true,
    actionId: data.action_id ?? null,
    data: data.data ?? null,
    error: data.ok === true ? null : { code: data.error?.code || 'ACTION_FAILED', message: data.error?.message || 'The action failed.' },
  };
}
