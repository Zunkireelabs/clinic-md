// One-off operator script (CMD-175): for patients erased BEFORE migration 027, remove their X-ray/photo files from Storage and clear the
// image paths on their consultations. Needs 027 applied first (its guard change lets this clear paths on a signed note of an erased patient).
//   Dry run (default, changes nothing):  API_URL=... SERVICE_KEY=... node scripts/cleanup-erased-images.mjs
//   Do it:                               API_URL=... SERVICE_KEY=... node scripts/cleanup-erased-images.mjs --apply
// Only touches consultations whose patient has erased_at set. A path is cleared only after the file is confirmed gone; anything else stays and
// the script can simply be run again. Prints counts only, never paths. Production runs are the owner's (Sadin's), after QC.
import { createClient } from '@supabase/supabase-js';

const URL = process.env.API_URL; const KEY = process.env.SERVICE_KEY; const apply = process.argv.includes('--apply');
if (!URL || !KEY) { console.error('Set API_URL and SERVICE_KEY.'); process.exit(2); }
const db = createClient(URL, KEY, { auth: { persistSession: false } });
const bucket = db.storage.from('consultation-images');

const { data: rows, error } = await db.from('consultations')
  .select('id, xray_image_paths, photo_image_paths, customers!inner(erased_at)')
  .not('customers.erased_at', 'is', null)
  .or('xray_image_paths.neq.{},photo_image_paths.neq.{}');
if (error) { console.error('Could not list consultations:', error.message); process.exit(1); }

const total = rows.reduce((n, r) => n + r.xray_image_paths.length + r.photo_image_paths.length, 0);
console.log(`${rows.length} consultations of erased patients list ${total} image paths.${apply ? '' : ' (dry run: nothing changed)'}`);
if (!apply || !rows.length) process.exit(0);

let cleared = 0; let failed = 0;
for (const r of rows) {
  const paths = [...r.xray_image_paths, ...r.photo_image_paths];
  const { error: rmErr } = await bucket.remove(paths);
  const dirs = [...new Set(paths.map((p) => p.split('/').slice(0, -1).join('/')))];
  const left = new Set();
  for (const d of dirs) { const { data } = await bucket.list(d, { limit: 1000 }); for (const o of data ?? []) left.add(`${d}/${o.name}`); }
  if (rmErr || paths.some((p) => left.has(p))) { failed++; continue; }   // a file is still there: keep the paths, run again
  const { error: upErr } = await db.from('consultations').update({ xray_image_paths: [], photo_image_paths: [] }).eq('id', r.id);
  if (upErr) { failed++; console.error('Could not clear paths for one consultation:', upErr.message); } else cleared++;
}
console.log(`cleared ${cleared} consultations, ${failed} left (run again).`);
process.exit(failed ? 1 : 0);
