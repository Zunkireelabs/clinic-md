import type { EraseDeps } from './patient-erase.ts';

// Builds the real dependencies for runPatientErase from two supabase-js clients: `user` acts as the caller (their JWT) and `service` is the
// service-role client. No imports of supabase-js here, so the edge function (Deno, esm.sh) and the local integration script (Node) share it.
export const AUDIO_BUCKET = 'consultation-audio';
export const IMAGE_BUCKET = 'consultation-images';

export function buildEraseDeps(user: any, service: any, orgId: string, log: EraseDeps['log']): EraseDeps {
  return {
    eraseRpc: (i) => user.rpc('act_patient_erase', { p_customer: i.customerId, p_request_path: i.requestPath, p_typed_name: i.typedName }),
    listAudioPaths: (customerId) => listPaths(service, orgId, customerId, AUDIO_BUCKET, ['audio_paths']),
    removeAudio: (paths) => removeFrom(service, AUDIO_BUCKET, paths),
    listImagePaths: (customerId) => listPaths(service, orgId, customerId, IMAGE_BUCKET, ['xray_image_paths', 'photo_image_paths']),
    removeImages: (paths) => removeFrom(service, IMAGE_BUCKET, paths),
    deleteAuthUser: async (id) => !(await service.auth.admin.deleteUser(id)).error,
    log,
  };
}

// Paths named on the patient's consultation rows plus anything under their bookings' folders in the bucket.
async function listPaths(service: any, orgId: string, customerId: string, bucket: string, columns: string[]): Promise<string[]> {
  const paths = new Set<string>();
  const { data: cons } = await service.from('consultations').select(columns.join(',')).eq('customer_id', customerId);
  for (const c of cons ?? []) for (const col of columns) for (const p of (c[col] ?? []) as string[]) if (p.startsWith(`${orgId}/`)) paths.add(p);
  const { data: bks } = await service.from('bookings').select('id').eq('customer_id', customerId);
  for (const b of bks ?? []) {
    const { data: objs } = await service.storage.from(bucket).list(`${orgId}/${b.id}`, { limit: 1000 });
    for (const o of objs ?? []) if (o.name) paths.add(`${orgId}/${b.id}/${o.name}`);
  }
  // Only files that still exist: a path on a row whose file is already gone (an earlier failed erase, retention) must not make the erase fail.
  const byDir = new Map<string, Set<string>>();
  for (const p of paths) {
    const dir = p.split('/').slice(0, -1).join('/');
    if (!byDir.has(dir)) {
      const { data: objs } = await service.storage.from(bucket).list(dir, { limit: 1000 });
      byDir.set(dir, new Set((objs ?? []).map((o: { name: string }) => `${dir}/${o.name}`)));
    }
  }
  return [...paths].filter((p) => byDir.get(p.split('/').slice(0, -1).join('/'))?.has(p));
}

async function removeFrom(service: any, bucket: string, paths: string[]): Promise<{ removed: string[]; error: string | null }> {
  const removed: string[] = [];
  for (let i = 0; i < paths.length; i += 100) {
    const { data, error } = await service.storage.from(bucket).remove(paths.slice(i, i + 100));
    if (error) return { removed, error: error.message };
    for (const o of data ?? []) removed.push(o.name);
  }
  return { removed, error: null };
}
