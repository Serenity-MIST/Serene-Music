// Offline tests for the Last.fm "Better picks" plugin. Saved replies in
// ./fixtures follow Last.fm's documented format; the API key is fake.
//
//   node --experimental-vm-modules --no-warnings --test plugins/lastfm/test/plugin.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin, loadManifest } from "../../../plugin-sdk/runner/loader.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, "..");
const fx = (name) => readFileSync(join(HERE, "fixtures", name), "utf8");
const KEY = "0123456789abcdef0123456789abcdef";

function fakeNet(route) {
  const seen = [];
  globalThis.fetch = async (url) => {
    const u = new URL(String(url));
    seen.push(u);
    const r = route(u) ?? [502, "{}"];
    return new Response(r[1], { status: r[0], headers: { "content-type": "application/json" } });
  };
  return seen;
}

const load = (settings = { apiKey: KEY }) => loadPlugin(PLUGIN, { log: () => {}, settings });
const song = { type: "track", id: "", title: "Blinding Lights", artist: "The Weeknd", limit: 10 };

test("manifest is valid and asks for a secret key", async () => {
  const { errors, manifest } = await loadManifest(PLUGIN);
  assert.deepEqual(errors, []);
  assert.equal(manifest.id, "serene.lastfm");
  assert.deepEqual(manifest.provides, ["related"]);
  assert.deepEqual(manifest.settings.map((s) => [s.key, s.type, s.required]), [["apiKey", "secret", true]]);
});

test("similar songs come from track.getSimilar with autocorrect", async () => {
  const seen = fakeNet((u) => (u.searchParams.get("method") === "track.getSimilar" ? [200, fx("track-similar.json")] : undefined));
  const p = await load();
  const r = await p.call("related", { ...song, title: "Blinding Lights (feat. Nobody) " });
  const q = seen[0].searchParams;
  assert.equal(seen[0].host, "ws.audioscrobbler.com");
  assert.equal(q.get("track"), "Blinding Lights", "feat. tags are dropped");
  assert.equal(q.get("artist"), "The Weeknd");
  assert.equal(q.get("api_key"), KEY);
  assert.equal(q.get("autocorrect"), "1");
  assert.equal(q.get("format"), "json");

  assert.equal(r.tracks.length, 2, "the nameless row is dropped");
  assert.deepEqual(r.tracks[0], {
    id: "The+Weeknd/_/Save+Your+Tears",
    title: "Save Your Tears",
    artists: [{ id: "The Weeknd", name: "The Weeknd", mbid: "c8b03190-306c-4120-bb0b-6f2ebfc06ea9" }],
    url: "https://www.last.fm/music/The+Weeknd/_/Save+Your+Tears",
    durationMs: 215000,
  });
  assert.equal(r.tracks[1].mbid, "957df7c5-9c3a-4dbc-b139-f339f2378986");
  assert.equal(r.tracks[1].durationMs, undefined, "a 0 length is left out");

  await p.call("related", { ...song, title: "Blinding Lights (feat. Nobody) " });
  assert.equal(seen.length, 1, "cached");
});

test("similar artists come from artist.getSimilar", async () => {
  const seen = fakeNet((u) => (u.searchParams.get("method") === "artist.getSimilar" ? [200, fx("artist-similar.json")] : undefined));
  const p = await load();
  const r = await p.call("related", { type: "artist", id: "", artist: "The Weeknd", limit: 5 });
  assert.equal(seen[0].searchParams.get("limit"), "5");
  assert.deepEqual(r.artists, [
    { id: "Dua Lipa", name: "Dua Lipa", mbid: "6f1a58bf-9b1b-49cf-a44a-6cefad7ae04f" },
    { id: "Doja Cat", name: "Doja Cat" },
  ]);
});

test("a song Last.fm doesn't know gives an empty list", async () => {
  fakeNet(() => [200, fx("not-found.json")]);
  const p = await load();
  assert.deepEqual(await p.call("related", song), { tracks: [] });
});

test("no key or a bad key is an auth error, and no key makes no request", async () => {
  const seen = fakeNet(() => [403, fx("bad-key.json")]);
  await assert.rejects((await load({})).call("related", song), (e) => e.code === "auth" && /API key/.test(e.message));
  assert.equal(seen.length, 0);
  await assert.rejects((await load()).call("related", song), (e) => e.code === "auth" && /Invalid API key/.test(e.message));
});

test("albums and empty seeds make no requests", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  assert.deepEqual(await p.call("related", { type: "album", id: "x", title: "After Hours", artist: "The Weeknd" }), {});
  assert.deepEqual(await p.call("related", { type: "track", id: "", title: "", artist: "" }), { tracks: [] });
  assert.equal(seen.length, 0);
});
