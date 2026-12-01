import { describe, expect, it } from 'vitest';
import { DEMO, demoRow } from './demoData';
import { reasonText } from './patientsCopy';

describe('patients demo stand-ins (VITE_PATIENTS_DEMO_DATA)', () => {
  it('are off in tests and in production, so a row passes through untouched', () => {
    const r = { id: 'x', full_name: 'Ramesh Adhikari', patient_no: 1, date_of_birth: null, family_label: null };
    expect(DEMO).toBe(false);
    expect(demoRow(r)).toBe(r);
  });
});

describe('duplicate reason follows the names', () => {
  it('calls phone_age with different names family, with the same name keeps "same name"', () => {
    expect(reasonText({ reason_code: 'phone_age', name_a: 'Pooja Rai', name_b: 'Ramesh Adhikari', dob_a: '1998-01-01', dob_b: '1974-01-01' })).toBe('Same phone, different names and ages: probably family');
    expect(reasonText({ reason_code: 'phone_age', name_a: 'Ram Thapa', name_b: 'Ram B. Thapa' })).toMatch(/^Same phone and name, but the ages/);
    // the pair from the local seed: a shared "CMD-101 dup" prefix must not make different people look alike
    expect(reasonText({ reason_code: 'phone_age', name_a: 'CMD-101 dup Pooja Shrestha', name_b: 'CMD-101 dup Ramesh Maharjan', dob_a: '1998-03-03', dob_b: '1974-05-05' })).toBe('Same phone, different names and ages: probably family');
    expect(reasonText({ reason_code: 'phone_age', name_a: 'Pooja Rai', name_b: 'Pooja  Rai.' })).toMatch(/^Same phone and name/);
  });
});
