import { describe, it, expect } from 'vitest';
import { PATIENTS_DEMO_DATA } from './featureFlags';

describe('Patients demo data flag', () => {
  it('is off unless VITE_PATIENTS_DEMO_DATA=true is set (so never in a production build)', () => {
    expect(PATIENTS_DEMO_DATA).toBe(false);
  });
  it('is not turned on in the deploy workflow or in .env.example', async () => {
    const fs = await import('node:fs');
    for (const f of ['.github/workflows/deploy.yml', '.env.example']) {
      expect(fs.readFileSync(f, 'utf8')).not.toMatch(/VITE_PATIENTS_DEMO_DATA/);
    }
  });
});
