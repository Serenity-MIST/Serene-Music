// Opens a log sent with "Send log" in Serene (app/lib/diagnostics/log_sender.dart).
//   SUPABASE_URL=... SUPABASE_ANON_KEY=... node scripts/read-log.mjs K7QM-4XPA-9TRD > log.md
import { createDecipheriv, hkdfSync } from 'node:crypto';
import { gunzipSync } from 'node:zlib';
import { pathToFileURL } from 'node:url';

const derive = (code, what, n) =>
  Buffer.from(hkdfSync('sha256', code.toUpperCase().replace(/[^A-Z0-9]/g, ''), 'serene-log-v1', what, n));

export const logId = (code) => derive(code, 'id', 16).toString('hex');

export function openLog(body, code) {
  const b = Buffer.from(body, 'base64');
  const d = createDecipheriv('chacha20-poly1305', derive(code, 'key', 32), b.subarray(0, 12), { authTagLength: 16 });
  d.setAuthTag(b.subarray(-16));
  return gunzipSync(Buffer.concat([d.update(b.subarray(12, -16)), d.final()]));
}

async function main() {
  const code = process.argv[2];
  const { SUPABASE_URL: url, SUPABASE_ANON_KEY: key } = process.env;
  if (!code || !url || !key) throw new Error('Give the code, and set SUPABASE_URL and SUPABASE_ANON_KEY');
  const res = await fetch(new URL('/rest/v1/rpc/serene_read_log', url), {
    method: 'POST',
    headers: { apikey: key, 'content-type': 'application/json' },
    body: JSON.stringify({ p_id: logId(code) }),
  });
  if (!res.ok) throw new Error(`The server answered ${res.status}`);
  const body = await res.json();
  if (!body) throw new Error('No log with that code: check it, or it is older than 3 days');
  process.stdout.write(openLog(body, code));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => { console.error(e.message); process.exitCode = 1; });
}
