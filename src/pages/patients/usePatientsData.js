import { useCallback, useEffect, useRef, useState } from 'react';
import { fetchPatientList, fetchPatientViewCounts } from '../../services/api';
import { toApiQuery } from './patientsCopy';
import { demoRow } from './demoData';

// The list and the tab counts for one screen state. A newer request wins: a slow answer to an older search never overwrites a newer one.
// The counts follow the branch and the search only (migration 040), so they are asked for again only when those change.
export function usePatientsData({ branchId, view, q, sort, lastVisit, practitionerId, treatmentId, page, withOrgTotal }) {
  const [list, setList] = useState({ loading: true, error: null, rows: [], total: 0 });
  const [counts, setCounts] = useState(null);
  const [orgTotal, setOrgTotal] = useState(null);
  const [tick, setTick] = useState(0);
  const listReq = useRef(0);
  const countReq = useRef(0);
  const query = toApiQuery({ branchId, view, q, sort, lastVisit, practitionerId, treatmentId, page });
  const key = JSON.stringify(query);
  const countKey = `${branchId || ''}|${query.q || ''}|${tick}`;

  useEffect(() => {
    const id = ++listReq.current;
    if (view === 'duplicates') { setList({ loading: false, error: null, rows: [], total: 0 }); return; } // the Duplicates tab reads its own pairs
    setList((s) => ({ ...s, loading: true, error: null }));
    fetchPatientList(JSON.parse(key)).then(({ data, error }) => {
      if (id !== listReq.current) return;
      setList(error ? { loading: false, error, rows: [], total: 0 } : { loading: false, error: null, rows: data.rows, total: data.total });
    });
  }, [key, tick]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    const id = ++countReq.current;
    fetchPatientViewCounts({ branchId: branchId || null, q: query.q }).then(({ data }) => { if (id === countReq.current) setCounts(data); });
  }, [countKey]); // eslint-disable-line react-hooks/exhaustive-deps

  // "1,284 patients across both branches": the whole-organisation total, asked once per retry, and only when the screen shows it
  useEffect(() => {
    if (!withOrgTotal) { setOrgTotal(null); return; }
    let live = true;
    fetchPatientViewCounts({ branchId: null, q: null }).then(({ data }) => { if (live) setOrgTotal(data ? data.all : null); });
    return () => { live = false; };
  }, [withOrgTotal, tick]);

  const retry = useCallback(() => setTick((t) => t + 1), []);
  return { ...list, rows: list.rows.map(demoRow), counts, orgTotal, retry };
}

/** A value that follows `value` after `ms` of quiet (the search box asks the database once the typing pauses). */
export function useDebounced(value, ms = 250) {
  const [v, setV] = useState(value);
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t); }, [value, ms]);
  return v;
}
