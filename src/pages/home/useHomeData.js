import { useCallback, useEffect, useRef, useState } from 'react';
import { getHomeCounts, getHomeNumber, getHomeNeedsYou, getHomeToday, getHomeDoneByAgents, getHomeAgentsStatus, getHomeSetup, getTeamDay, homeMarkSeen } from '../../services/homeApi';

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

// `withSetup`: only the owner asks for the Setup checklist (home_setup raises 42501 for everyone else).
// `withTeam`: only the manager's Today shows attendance (CMD-163), so only then is team_day asked; its own failure never touches the other sections.
export function useHomeData(branchId, withSetup = false, withTeam = false) {
  const counts = useSection(() => getHomeCounts(branchId), [branchId]);
  const number = useSection(() => getHomeNumber(branchId), [branchId]);
  const needsYou = useSection(() => getHomeNeedsYou(branchId), [branchId]);
  const today = useSection(() => getHomeToday(branchId), [branchId]);
  const status = useSection(() => getHomeAgentsStatus(branchId), [branchId]);
  const team = useSection(() => (withTeam ? getTeamDay(branchId) : Promise.resolve({ data: null, error: null })), [branchId, withTeam]);
  const setup = useSection(() => (withSetup ? getHomeSetup() : Promise.resolve({ data: null, error: null })), [withSetup]);
  // Done by agents loads first with the stored last view, THEN the view time moves to now (homeApi.js header).
  const [doneState, setDoneState] = useState({ data: null, error: null, loading: true });
  const seenRun = useRef(0);
  const sinceRef = useRef(null); // the window of THIS visit: the first load's `since`, reused by retries (a retry must not see the view time that home_mark_seen just moved)
  const loadDone = useCallback(async () => {
    const id = ++seenRun.current;
    setDoneState((s) => ({ ...s, loading: true, error: null }));
    const first = sinceRef.current === null;
    const r = await getHomeDoneByAgents(branchId, sinceRef.current);
    if (id !== seenRun.current) return;
    setDoneState({ data: r.data, error: r.error, loading: false });
    if (!r.error && first) { sinceRef.current = r.data?.since ?? null; homeMarkSeen(); }
  }, [branchId]);
  useEffect(() => { loadDone(); return () => { seenRun.current += 1; }; }, [loadDone]);
  return { counts, number, needsYou, today, status, setup, team, done: { ...doneState, retry: loadDone } };
}
