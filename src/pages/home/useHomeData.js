import { useCallback, useEffect, useRef, useState } from 'react';
import { getHomeCounts, getHomeNumber, getHomeNeedsYou, getHomeToday, getHomeDoneByAgents, getHomeAgentsStatus, homeMarkSeen } from '../../services/homeApi';

// One section = one request = its own { data, error, loading, retry }, so one failing section never blocks the others (brief §4, Error).
function useSection(load, deps) {
  const [state, setState] = useState({ data: null, error: null, loading: true });
  const run = useRef(0);
  const fetchIt = useCallback(async () => {
    const id = ++run.current;
    setState((s) => ({ ...s, loading: true, error: null }));
    const { data, error } = await load();
    if (id === run.current) setState({ data, error, loading: false });
  }, deps); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { fetchIt(); return () => { run.current += 1; }; }, [fetchIt]);
  return { ...state, retry: fetchIt };
}

export function useHomeData(branchId) {
  const counts = useSection(() => getHomeCounts(branchId), [branchId]);
  const number = useSection(() => getHomeNumber(branchId), [branchId]);
  const needsYou = useSection(() => getHomeNeedsYou(branchId), [branchId]);
  const today = useSection(() => getHomeToday(branchId), [branchId]);
  const status = useSection(() => getHomeAgentsStatus(branchId), [branchId]);
  // Done by agents loads first with the stored last view, THEN the view time moves to now (homeApi.js header).
  const [doneState, setDoneState] = useState({ data: null, error: null, loading: true });
  const seenRun = useRef(0);
  const loadDone = useCallback(async () => {
    const id = ++seenRun.current;
    setDoneState((s) => ({ ...s, loading: true, error: null }));
    const r = await getHomeDoneByAgents(branchId, null);
    if (id !== seenRun.current) return;
    setDoneState({ data: r.data, error: r.error, loading: false });
    if (!r.error) homeMarkSeen();
  }, [branchId]);
  useEffect(() => { loadDone(); return () => { seenRun.current += 1; }; }, [loadDone]);
  return { counts, number, needsYou, today, status, done: { ...doneState, retry: loadDone } };
}
