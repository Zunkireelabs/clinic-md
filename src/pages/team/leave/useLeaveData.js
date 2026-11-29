import { useCallback, useEffect, useRef, useState } from 'react';

// One section = one request = its own { data, error, loading, retry }: one failing section never blocks the others (same shape as Home's sections).
export function useLeaveSection(fetcher, deps) {
  const [state, setState] = useState({ data: null, error: null, loading: true });
  const run = useRef(0);
  const load = useCallback(async () => {
    const id = ++run.current;
    setState((s) => ({ ...s, loading: true, error: null }));
    const { data, error } = await fetcher();
    if (id === run.current) setState({ data, error, loading: false });
  }, deps); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { load(); return () => { run.current += 1; }; }, [load]);
  return { ...state, retry: load };
}
