// Offline tests for the ListenBrainz "Better picks" plugin. ./fixtures holds
// trimmed real replies from ListenBrainz Labs (7 Dec 2026) and a hand-written
// MusicBrainz artist search.
//
//   node --experimental-vm-modules --no-warnings --test plugins/listenbrainz/test/plugin.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin, loadManifest } from "../../../plugin-sdk/runner/loader.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, "..");
const fx = (name) => readFileSync(join(HERE, "fixtures", name), "utf8");
const SONG = "1a67e215-a19e-40c9-9b12-732de134bf5f";
const WEEKND = "c8b03190-306c-4120-bb0b-6f2ebfc06ea9";

function fakeNet(route) {
  const seen = [];
  globalThis.fetch = async (url, init = {}) => {
    const u = new URL(String(url));
    seen.push({ u, ua: new Headers(init.headers ?? {}).get("user-agent") });
    const r = route(u) ?? [502, "{}"];
    return new Response(r[1], { status: r[0], headers: { "content-type": "application/json" } });
  };
  return seen;
}

const labs = (u) => {
  if (u.pathname === "/recording-search/json") return [200, fx("recording-search.json")];
  if (u.pathname === "/similar-recordings/json") return [200, fx("similar-recordings.json")];
  if (u.pathname === "/similar-artists/json") return [200, fx("similar-artists.json")];
  if (u.host === "musicbrainz.org") return [200, fx("mb-artist.json")];
};
const load = () => loadPlugin(PLUGIN, { log: () => {} });

test("manifest is valid and needs no key", async () => {
  const { errors, manifest } = await loadManifest(PLUGIN);
  assert.deepEqual(errors, []);
  assert.equal(manifest.id, "serene.listenbrainz");
  assert.deepEqual(manifest.provides, ["related"]);
  assert.equal(manifest.settings, undefined);
});

test("similar songs: finds the recording, then songs played with it", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  const r = await p.call("related", { type: "track", id: "", title: "Blinding Lights", artist: "The Weeknd", limit: 4 });
  assert.deepEqual(seen.map((s) => s.u.pathname), ["/recording-search/json", "/similar-recordings/json"]);
  assert.equal(seen[0].u.searchParams.get("query"), "The Weeknd Blinding Lights");
  assert.equal(seen[1].u.searchParams.get("recording_mbids"), SONG);
  assert.match(seen[1].ua, /serene-plugins/, "MusicBrainz projects ask for a named user-agent");

  assert.deepEqual(r.tracks.map((t) => `${t.title} — ${t.artists[0].name}`), [
    "Don’t Start Now — Dua Lipa",
    "Levitating — Dua Lipa",
    "Watermelon Sugar — Harry Styles",
    "Physical — Dua Lipa",
  ]);
  const t = r.tracks[0];
  assert.equal(t.id, "6090c671-606f-4704-85c6-8a0c33763a3d");
  assert.equal(t.mbid, t.id);
  assert.equal(t.album.title, "Future Nostalgia");
  assert.equal(t.artwork[0].url, "https://coverartarchive.org/release/57bc5762-baa9-48d8-93ec-7858d8350880/25777832070-500.jpg");

  await p.call("related", { type: "track", id: "", title: "Blinding Lights", artist: "The Weeknd", limit: 4 });
  assert.equal(seen.length, 2, "cached");
});

test("feat. tags are left out of the song search", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  const r = await p.call("related", { type: "track", id: "", title: "Blinding Lights (feat. Nobody)", artist: "The Weeknd", limit: 1 });
  assert.equal(seen[0].u.searchParams.get("query"), "The Weeknd Blinding Lights");
  assert.equal(r.tracks.length, 1);
});

test("a recording with no listening data moves on to the next match", async () => {
  const COMP = "345e4a72-46b4-48ba-8541-27c6b23c3b8c";
  const rows = [
    { recording_name: "Blinding Lights", recording_mbid: COMP, artist_credit_name: "The Weeknd", release_name: "Hits 2020" },
    { recording_name: "Blinding Lights", recording_mbid: SONG, artist_credit_name: "The Weeknd", release_name: "After Hours" },
  ];
  const seen = fakeNet((u) => {
    if (u.pathname === "/recording-search/json") return [200, JSON.stringify(rows)];
    if (u.pathname === "/similar-recordings/json") return [200, u.searchParams.get("recording_mbids") === COMP ? "[]" : fx("similar-recordings.json")];
  });
  const p = await load();
  const r = await p.call("related", { type: "track", id: "", title: "Blinding Lights", artist: "The Weeknd", limit: 2 });
  assert.deepEqual(seen.slice(1).map((s) => s.u.searchParams.get("recording_mbids")), [COMP, SONG]);
  assert.equal(r.tracks.length, 2);
});

test("a recording id from this plugin skips the search", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  const r = await p.call("related", { type: "track", id: SONG, limit: 2 });
  assert.deepEqual(seen.map((s) => s.u.pathname), ["/similar-recordings/json"]);
  assert.equal(r.tracks.length, 2);
});

test("a song ListenBrainz can't find gives an empty list", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  const r = await p.call("related", { type: "track", id: "", title: "Some Song Nobody Has", artist: "The Weeknd" });
  assert.deepEqual(r, { tracks: [] });
  assert.equal(seen.length, 1, "no similar call without a recording");
});

test("similar artists: MusicBrainz id for the exact name, then Labs", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  const r = await p.call("related", { type: "artist", id: "", artist: "The Weeknd", limit: 3 });
  assert.deepEqual(seen.map((s) => s.u.host + s.u.pathname), ["musicbrainz.org/ws/2/artist/", "labs.api.listenbrainz.org/similar-artists/json"]);
  assert.equal(seen[1].u.searchParams.get("artist_mbids"), WEEKND);
  assert.deepEqual(r.artists.map((a) => a.name), ["Daft Punk", "Kendrick Lamar", "Lana Del Rey"]);
  assert.equal(r.artists[0].mbid, r.artists[0].id);
});

test("a busy MusicBrainz is a rate-limit error the core can skip", async () => {
  fakeNet((u) => (u.host === "musicbrainz.org" ? [503, '{"error":"busy"}'] : labs(u)));
  const p = await load();
  await assert.rejects(p.call("related", { type: "artist", id: "", artist: "The Weeknd" }), (e) => e.code === "rate_limited");
});

test("albums give nothing", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  assert.deepEqual(await p.call("related", { type: "album", id: "x", title: "After Hours", artist: "The Weeknd" }), {});
  assert.equal(seen.length, 0);
});

test("a remaster suffix does not hide the song", async () => {
  const seen = fakeNet(labs);
  const p = await load();
  const r = await p.call("related", { type: "track", id: "", title: "Blinding Lights - Remastered 2009", artist: "The Weeknd", limit: 4 });
  assert.doesNotMatch(seen[0].u.search, /remaster/i);
  assert.ok(r.tracks.length > 0);
});
