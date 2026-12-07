// Renders every mockup phone (.phone, 1080 x 1920) to its own PNG with headless Edge.
//
//   node tool/compare/render_mockups.mjs            (from app/)  -> all boards
//   node tool/compare/render_mockups.mjs 01 05      only boards 01 and 05
//   node tool/compare/render_mockups.mjs --html some/page.html --out dir
//                                                   any page whose phones use the
//                                                   same .slot/.phone markup
//
// Output: design/mobile/renders/<board>-<slot-name>.png (gitignored), plus
// index.json listing every file. Uses the Chrome DevTools Protocol over the
// built-in WebSocket of Node 22+; no npm packages.
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync, readdirSync, rmSync, existsSync } from 'node:fs';
import { join, resolve, basename, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, '../../..');
const EDGE = process.env.EDGE ?? 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
const mockDir = join(repo, 'design/handoff/serene-design/mobile');

const args = process.argv.slice(2);
let outDir = join(repo, 'design/mobile/renders');
let pages = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--out') outDir = resolve(args[++i]);
  else if (args[i] === '--html') pages.push(resolve(args[++i]));
  else pages.push(...readdirSync(mockDir).filter((f) => f.startsWith(args[i]) && f.endsWith('.html')).map((f) => join(mockDir, f)));
}
if (pages.length === 0) pages = readdirSync(mockDir).filter((f) => /^0\d-.*\.html$/.test(f)).map((f) => join(mockDir, f));
mkdirSync(outDir, { recursive: true });

const port = 9300 + Math.floor(Math.random() * 500);
const profile = join(tmpdir(), `serene-edge-${port}`);
const edge = spawn(EDGE, [
  '--headless=new', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`,
  '--hide-scrollbars', '--force-device-scale-factor=1', '--disable-gpu', '--no-first-run',
  '--font-render-hinting=none', 'about:blank',
], { stdio: 'ignore' });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const deadline = setTimeout(() => { console.error('timed out'); edge.kill(); process.exit(2); }, 180000);

async function target() {
  for (let i = 0; i < 100; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      const page = list.find((t) => t.type === 'page');
      if (page) return page.webSocketDebuggerUrl;
    } catch { /* not up yet */ }
    await sleep(100);
  }
  throw new Error('Edge did not start');
}

const ws = new WebSocket(await target());
await new Promise((r) => ws.addEventListener('open', r, { once: true }));
let nextId = 1;
const waiting = new Map();
const events = [];
ws.addEventListener('message', (m) => {
  const msg = JSON.parse(m.data);
  if (msg.id && waiting.has(msg.id)) {
    const { ok, fail } = waiting.get(msg.id);
    waiting.delete(msg.id);
    msg.error ? fail(new Error(msg.error.message)) : ok(msg.result);
  } else if (msg.method) events.push(msg.method);
});
const cdp = (method, params = {}) => new Promise((ok, fail) => {
  const id = nextId++;
  waiting.set(id, { ok, fail });
  ws.send(JSON.stringify({ id, method, params }));
});
const evaluate = async (expression) => (await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })).result.value;

await cdp('Page.enable');
await cdp('Emulation.setDeviceMetricsOverride', { width: 1080, height: 1920, deviceScaleFactor: 1, mobile: false });

const slug = (s) => s.toLowerCase().replace(/[·,]/g, ' ').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const index = [];

for (const page of pages) {
  const board = basename(page, '.html').slice(0, 2);
  events.length = 0;
  await cdp('Page.navigate', { url: pathToFileURL(page).href });
  for (let i = 0; i < 100 && !events.includes('Page.loadEventFired'); i++) await sleep(50);
  await evaluate('document.fonts.ready.then(() => true)');
  // Lay every phone out at full size, one under the other, with nothing else visible.
  const names = await evaluate(`(() => {
    const css = document.createElement('style');
    css.textContent = 'body{background:#000!important;margin:0!important}' +
      '.board-head,.board-nav,.slot h2,.slot p{display:none!important}' +
      '.board{display:block!important;padding:0!important}' +
      '.slot{width:1080px!important;margin:0!important}' +
      '.slot .frame{width:1080px!important;height:1920px!important;border-radius:0!important;box-shadow:none!important}' +
      '.slot .phone{transform:none!important}';
    document.head.appendChild(css);
    return [...document.querySelectorAll('.slot')].filter(s => s.querySelector('.phone')).map((s, i) => {
      const h = s.querySelector('h2');
      return { name: h ? h.textContent.trim() : 'phone-' + (i + 1), y: s.querySelector('.phone').getBoundingClientRect().top + scrollY };
    });
  })()`);
  await sleep(150);
  for (const { name, y } of names) {
    const file = `${board}-${slug(name)}.png`;
    const shot = await cdp('Page.captureScreenshot', {
      format: 'png', captureBeyondViewport: true, clip: { x: 0, y, width: 1080, height: 1920, scale: 1 },
    });
    writeFileSync(join(outDir, file), Buffer.from(shot.data, 'base64'));
    index.push({ board, name, file });
    console.log(file);
  }
}

writeFileSync(join(outDir, 'index.json'), JSON.stringify(index, null, 1));
clearTimeout(deadline);
ws.close();
edge.kill();
await sleep(300);
try { if (existsSync(profile)) rmSync(profile, { recursive: true, force: true }); } catch { /* Edge may still hold it */ }
console.log(`${index.length} phones -> ${outDir}`);
