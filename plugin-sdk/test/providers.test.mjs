// Offline tests for the song-info plugins: the network is a small fake.
//
//   node --experimental-vm-modules --no-warnings --test test/providers.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin } from "../runner/loader.mjs";

const PLUGINS = join(dirname(fileURLToPath(import.meta.url)), "..", "plugins");
async function plugin(name, route) {
  globalThis.fetch = async (url) => {
    const body = route(new URL(String(url)));
    return new Response(JSON.stringify(body ?? {}), { status: body ? 200 : 404 });
  };
  return loadPlugin(join(PLUGINS, name), { settings: {}, log: () => {} });
}

const row = (more) => ({ trackName: "Song", artistName: "A", duration: 200, ...more });
const lyrics = async (get, rows) => {
  const p = await plugin("lrclib", (u) => (u.pathname.endsWith("/get") ? get : rows));
  return p.call("getLyrics", { title: "Song", artist: "A", durationMs: 200000 });
};

test("words win over an entry marked instrumental", async () => {
  assert.equal((await lyrics(row({ instrumental: true, plainLyrics: "la la" }), [])).plain, "la la");
  const l = await lyrics(null, [row({ instrumental: true }), row({ duration: 230, plainLyrics: "la la" })]);
  assert.equal(l.plain, "la la");
});

test("instrumental only when the length fits", async () => {
  assert.equal(await lyrics(null, [row({ instrumental: true, duration: 260 })]), null);
  assert.equal((await lyrics(null, [row({ instrumental: true })])).instrumental, true);
});

test("iTunes: the next page is asked for", async () => {
  let asked;
  const p = await plugin("itunes", (u) => ((asked = u.searchParams.get("offset")), { results: [] }));
  await p.call("search", { text: "x", types: ["track"], limit: 20, offset: 20 });
  assert.equal(asked, "20");
});
