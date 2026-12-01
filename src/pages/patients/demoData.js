import { PATIENTS_DEMO_DATA } from '../../lib/featureFlags';

// Dev-only stand-ins for what the boards show and the local database does not have (one branch, few patients). Everything here is OFF unless
// VITE_PATIENTS_DEMO_DATA=true (never in a production build, see featureFlags.patientsDemo.test.js). Real data always wins: a value is filled only when it is missing.
export const DEMO = PATIENTS_DEMO_DATA;

/** A list row with a family label and a birth date filled in when the database has none. */
export function demoRow(r) {
  if (!DEMO) return r;
  const n = Number(r.patient_no) || 1;
  const last = (r.full_name || '').trim().split(/\s+/).pop();
  const age = 22 + ((n * 7) % 45);
  return {
    ...r,
    date_of_birth: r.date_of_birth || `${new Date().getFullYear() - age}-03-15`,
    family_label: r.family_label || (n % 4 === 1 && last ? `${last} family` : r.family_label),
  };
}

export const DEMO_ORG_TOTAL = 1284;

/** Attention rows the boards show and the local data cannot produce (shared phone, bounced number, an alert from an intake form). */
export const demoAttention = (today) => [
  { key: 'demo-intake', customerId: 'demo', name: 'Suman Khadka', patientNo: 1287, nextDate: today, nextTime: '12:15:00', what: 'Alert to confirm: diabetes, from his intake form', how: 'Practitioner confirms', chip: { text: 'To confirm' }, demo: true },
  { key: 'demo-shared', customerId: 'demo', name: 'Pooja Shrestha', patientNo: 1244, nextDate: null, what: 'Same phone as Ramesh Maharjan', how: 'Link as family, or mark as not related', chip: { text: 'Check' }, demo: true },
  { key: 'demo-bounced', customerId: 'demo', name: 'Bimala Thapa Magar', patientNo: 655, nextDate: null, what: 'Phone number bounced twice', how: 'Ask for a new number at the next visit', chip: { text: 'Failed', tone: 'red' }, demo: true },
];

/** The Baneshwor near-match on the No results board. */
export const demoNearMatch = () => ({ id: 'demo', full_name: 'Sushma Pradhan', patient_no: 761, gender: 'female', date_of_birth: `${new Date().getFullYear() - 36}-03-15`, last_visit: `${new Date().getFullYear() - 1}-09-09`, branch_name: 'Baneshwor' });

/** Duplicate pairs shown to roles whose database read is refused (front desk, read-only). Display only. */
export const DEMO_PAIRS = [
  { demo: true, kind: 'same_person', reason_code: 'phone_name', customer_id_a: 'da', customer_id_b: 'db', name_a: 'Ram Bahadur Thapa', name_b: 'Ram B. Thapa', patient_no_a: 512, patient_no_b: 1299, phone_a: '9841233091', phone_b: '9841233091', dob_a: '1971-01-01', dob_b: null, email_a: null, email_b: null, visit_count_a: 9, visit_count_b: 0, last_visit_a: null },
  { demo: true, kind: 'family', reason_code: 'phone_family', customer_id_a: 'dc', customer_id_b: 'dd', name_a: 'Pooja Shrestha', name_b: 'Ramesh Maharjan', patient_no_a: 1244, patient_no_b: 872, phone_a: '9841120087', phone_b: '9841120087', dob_a: '1998-03-03', dob_b: '1974-05-05', gender_a: 'female', gender_b: 'male', email_a: null, email_b: null, visit_count_a: 3, visit_count_b: 11, last_visit_a: null },
];
