import { describe, it, expect, vi } from 'vitest';

vi.mock('../lib/supabase', () => ({ supabase: { auth: { onAuthStateChange: vi.fn() } } }));
vi.mock('../lib/analytics', () => ({ identify: vi.fn(), reset: vi.fn(), setGroup: vi.fn() }));
const { accessOffMessage, takeAccessOff } = await import('./AuthContext');

describe('access turned off message', () => {
  it('names the clinic when it is known and says "this clinic" when it is not', () => {
    expect(accessOffMessage('Bright Smile')).toBe('Your access to Bright Smile was turned off. Ask the owner.');
    expect(accessOffMessage(null)).toBe('Your access to this clinic was turned off. Ask the owner.');
  });
  it('is read once and then gone', () => {
    const store = new Map();
    vi.stubGlobal('sessionStorage', { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => store.set(k, v), removeItem: (k) => store.delete(k) });
    store.set('clinicmd.accessOff', 'x');
    expect(takeAccessOff()).toBe('x');
    expect(takeAccessOff()).toBeNull();
    vi.unstubAllGlobals();
  });
});
