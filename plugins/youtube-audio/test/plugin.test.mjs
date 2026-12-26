// Offline tests for the YouTube audio source. The plugin runs in the SDK
// runner's sandbox (same rules as the core); the network is replaced by
// saved server replies in ./fixtures.
//
//   node --experimental-vm-modules --no-warnings --test plugins/youtube-audio/test/plugin.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin, loadManifest } from "../../../plugin-sdk/runner/loader.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, "..");
// Saved links carry a fixed expire= time; move it six hours ahead of now so
// the tests don't depend on when they run.
const EXPIRE = Math.floor(Date.now() / 1000) + 6 * 3600;
const fx = (name) => readFileSync(join(HERE, "fixtures", name), "utf8").replace(/expire=\d+/g, `expire=${EXPIRE}`);

const INV = "https://yt.chocolatemoo53.com";
const PIPED1 = "https://api.piped.private.coffee";
const PIPED2 = "https://pipedapi.ducks.party";
const ID = "4D7u5KF7SP8";

/** Replace fetch with a router: (url) => [status, body] or undefined for 502. */
function fakeNet(route) {
  const seen = [];
  globalThis.fetch = async (url) => {
    seen.push(String(url));
    const r = route(String(url)) ?? [502, "error code: 502"];
    return new Response(r[1], { status: r[0], headers: { "content-type": "application/json" } });
  };
  return seen;
}

const quiet = { log: () => {} };
const load = (settings = {}) => loadPlugin(PLUGIN, { ...quiet, settings });
const songQuery = { title: "Get Lucky", artist: "Daft Punk", durationMs: 369000, types: ["track"], limit: 10 };

test("manifest is valid", async () => {
  const { errors, manifest } = await loadManifest(PLUGIN);
  assert.deepEqual(errors, []);
  assert.deepEqual(manifest.kinds, ["source"]);
  assert.deepEqual(manifest.provides, ["search", "resolveStream"]);
});

test("song search uses Piped music search first and returns clean tracks", async () => {
  const seen = fakeNet((u) => (u.startsWith(PIPED1 + "/search") ? [200, fx("piped-search.json")] : undefined));
  const p = await load();
  const r = await p.call("search", songQuery);
  assert.equal(seen.length, 1);
  assert.match(seen[0], /^https:\/\/api\.piped\.private\.coffee\/search\?q=Daft%20Punk%20Get%20Lucky&filter=music_songs$/);
  assert.equal(r.tracks.length, 8, "the short is dropped");
  assert.deepEqual(r.tracks[0].artists, [{ name: "Daft Punk" }]);
  assert.equal(r.tracks[0].id, ID);
  assert.equal(r.tracks[0].durationMs, 370000);
  assert.ok(r.tracks.every((t) => /^[A-Za-z0-9_-]{11}$/.test(t.id)));

  // Cached: the same search makes no request.
  await p.call("search", songQuery);
  assert.equal(seen.length, 1);
});

test("search falls back to Invidious and drops live streams and channels", async () => {
  const seen = fakeNet((u) => (u.startsWith(INV + "/api/v1/search") ? [200, fx("invidious-search.json")] : undefined));
  const p = await load();
  const r = await p.call("search", { text: "daft punk get lucky", types: ["track", "album"] });
  assert.deepEqual(seen.map((u) => new URL(u).host), ["api.piped.private.coffee", "pipedapi.ducks.party", "yt.chocolatemoo53.com"]);
  assert.equal(r.tracks.length, 8);
  assert.deepEqual(r.albums, []);
  assert.ok(!r.tracks.some((t) => t.id === "LIVE0000000"));
  assert.equal(r.tracks[0].id, "5NV6Rdv1a3I");

  // The server that worked is tried first next time.
  await p.call("search", { text: "something else", types: ["track"] });
  assert.equal(new URL(seen[3]).host, "yt.chocolatemoo53.com");
  assert.equal(seen.length, 4);
});

test("non-track searches make no request", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  const r = await p.call("search", { text: "x", types: ["album", "artist", "playlist"] });
  assert.deepEqual(r, { albums: [], artists: [], playlists: [] });
  assert.equal(seen.length, 0);
});

test("ISRC-only searches return nothing without a request", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  const r = await p.call("search", { isrc: "USQX91300108", types: ["track"] });
  assert.deepEqual(r.tracks, []);
  assert.equal(seen.length, 0);
});

test("resolveStream picks AAC near 128 kbps by default, with expiry and player headers", async () => {
  const seen = fakeNet((u) => (u.startsWith(`${INV}/api/v1/videos/${ID}`) ? [200, fx("invidious-video.json")] : undefined));
  const p = await load();
  const s = await p.call("resolveStream", { id: ID, quality: "normal" });
  assert.equal(seen[0], `${INV}/api/v1/videos/${ID}?local=true`);
  assert.equal(s.format, "m4a");
  assert.equal(s.bitrateKbps, 137);
  assert.match(s.url, /itag=140/);
  assert.equal(s.expiresAt, EXPIRE * 1000);
  assert.match(s.headers["User-Agent"], /Android/);

  // Cached until shortly before the link expires.
  await p.call("resolveStream", { id: ID, quality: "normal" });
  assert.equal(seen.length, 1);
});

test("resolveStream quality: low is smallest, high prefers Opus, video is never picked", async () => {
  fakeNet((u) => (u.startsWith(`${INV}/api/v1/videos/`) ? [200, fx("invidious-video.json")] : undefined));
  const p = await load();
  const low = await p.call("resolveStream", { id: ID, quality: "low" });
  assert.equal(low.bitrateKbps, 51);
  const high = await p.call("resolveStream", { id: ID, quality: "high" });
  assert.equal(high.format, "webm");
  assert.equal(high.bitrateKbps, 146);
  const lossless = await p.call("resolveStream", { id: ID, quality: "lossless" });
  assert.notEqual(lossless.bitrateKbps, 900);
});

test("resolveStream fails with a network error when every server is blocked", async () => {
  const seen = fakeNet((u) => (u.includes("/streams/") ? [500, fx("piped-bot-error.json")] : [500, '{"error":"Sign in to confirm you\'re not a bot"}']));
  const p = await load();
  // Its own id: a late second request of an earlier test may still come in.
  await assert.rejects(p.call("resolveStream", { id: "BLOCKED0000", quality: "normal" }), (e) => e.code === "network" && /No YouTube server worked/.test(e.message));
  assert.deepEqual(seen.filter((u) => u.includes("BLOCKED0000")).map((u) => new URL(u).host), ["yt.chocolatemoo53.com", "api.piped.private.coffee", "pipedapi.ducks.party"]);
});

test("a removed video gives null without asking the third server", async () => {
  const seen = fakeNet(() => [404, '{"error":"This video is unavailable"}']);
  const p = await load();
  assert.equal(await p.call("resolveStream", { id: "REMOVED0000", quality: "normal" }), null);
  assert.equal(seen.filter((u) => u.includes("REMOVED0000")).length, 2);
});

test("bad ids give null without a request", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  assert.equal(await p.call("resolveStream", { id: "../../etc", quality: "normal" }), null);
  assert.equal(await p.call("resolveStream", { id: "short", quality: "normal" }), null);
  assert.equal(seen.length, 0);
});

test("a chosen server is the only one used", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load({ server: "piped:pipedapi.ducks.party" });
  await assert.rejects(p.call("search", songQuery));
  assert.deepEqual(seen.map((u) => new URL(u).host), ["pipedapi.ducks.party"]);
});

test("a server that hangs does not hold up the audio of another", async () => {
  fakeNet((u) => (u.startsWith(PIPED1 + "/streams") ? [200, JSON.stringify({ audioStreams: [{ url: "https://p.example/a", mimeType: "audio/mp4", bitrate: 128000 }] })] : undefined));
  const quick = globalThis.fetch;
  globalThis.fetch = (url, init) => (String(url).startsWith(INV) ? new Promise(() => {}) : quick(url, init));
  const p = await load();
  assert.ok((await p.call("resolveStream", { id: ID, quality: "normal" })).url);
});

test("a stable volume copy is told by its link when the server doesn't say so", async () => {
  const link = (tags) => `https://p.example/videoplayback?itag=140&expire=${EXPIRE}${tags}`;
  const list = (url, type) => [link("&xtags=drc%3D1"), link("&xtags=acont%3Doriginal")].map((u) => ({ [url]: u, [type]: "audio/mp4", bitrate: 128000 }));
  const audioStreams = list("url", "mimeType");
  const adaptiveFormats = list("url", "type");
  for (const from of [PIPED1, INV]) {
    fakeNet((u) => {
      if (!u.startsWith(from)) return undefined;
      return [200, JSON.stringify(from === INV ? { adaptiveFormats } : { audioStreams })];
    });
    const p = await load();
    const s = await p.call("resolveStream", { id: ID, quality: "normal" });
    assert.match(s.url, /original/);
  }
});
