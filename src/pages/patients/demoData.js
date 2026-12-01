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
