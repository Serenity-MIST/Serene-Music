// Offline tests for Serene DLP. The plugin runs in the SDK runner's sandbox
// (same rules as the core); the network is replaced by saved YouTube replies
// in ./fixtures (links and visitor id in them are fake).
//
//   node --experimental-vm-modules --no-warnings --test plugins/serene-dlp/test/plugin.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin, loadManifest } from "../../../plugin-sdk/runner/loader.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, "..");
// Saved links carry a fixed expire time; move it six hours ahead of now so
// the tests don't depend on when they run.
const EXPIRE = Math.floor(Date.now() / 1000) + 6 * 3600;
const fx = (name) =>
  readFileSync(join(HERE, "fixtures", name), "utf8").replace(/expire([=/])\d+/g, (_, sep) => `expire${sep}${EXPIRE}`);

const SW = "https://www.youtube.com/sw.js_data";
const PLAYER = "https://www.youtube.com/youtubei/v1/player";
const SEARCH = "https://music.youtube.com/youtubei/v1/search";
const VISITOR = "CgtGQUtFVklTSVRPUg%3D%3D";
const ID = "H64a2ggVIWc";

/**
 * Replace fetch with a router: ({url, body, headers}) => [status, text] or
 * undefined for 502. Returns the list of requests seen.
 */
function fakeNet(route) {
  const seen = [];
  globalThis.fetch = async (url, init = {}) => {
    const h = Object.fromEntries(new Headers(init.headers ?? {}).entries());
    const req = { url: String(url), body: init.body ? JSON.parse(init.body) : undefined, headers: h };
    seen.push(req);
    const r = route(req) ?? [502, "error code: 502"];
    return new Response(r[1], { status: r[0], headers: { "content-type": "application/json" } });
  };
  return seen;
}

const quiet = { log: () => {} };
const load = () => loadPlugin(PLUGIN, { ...quiet });
const songQuery = { title: "Blinding Lights", artist: "The Weeknd", durationMs: 200000, types: ["track"], limit: 10 };
const bySearch = (req, fixtures) => req.url.startsWith(SEARCH) ? [200, fx(fixtures[req.body.query] ?? "search-songs.json")] : undefined;

test("manifest is valid", async () => {
  const { errors, manifest } = await loadManifest(PLUGIN);
  assert.deepEqual(errors, []);
  assert.equal(manifest.id, "serene.dlp");
  assert.equal(manifest.name, "Serene DLP");
  assert.deepEqual(manifest.kinds, ["source"]);
  assert.deepEqual(manifest.provides, ["search", "resolveStream"]);
});

test("song search reads YouTube Music songs into clean tracks", async () => {
  const seen = fakeNet((req) => bySearch(req, {}));
  const p = await load();
  const r = await p.call("search", songQuery);
  assert.equal(seen.length, 1, "no ISRC, so one request");
  assert.equal(seen[0].body.query, "The Weeknd Blinding Lights");
  assert.equal(seen[0].body.params, "EgWKAQIIAWoMEA4QChADEAQQCRAF", "songs filter");
  assert.equal(seen[0].body.context.client.clientName, "WEB_REMIX");
  assert.equal(seen[0].headers["x-youtube-client-name"], "67");

  assert.equal(r.tracks.length, 8);
  const t = r.tracks[0];
  assert.equal(t.id, "J7p4bzqLvCw");
  assert.equal(t.title, "Blinding Lights");
  assert.deepEqual(t.artists, [{ name: "The Weeknd" }]);
  assert.equal(t.album.id, "MPREb_4U7yfKKFZLv");
  assert.equal(t.durationMs, 202000);
  assert.match(t.artwork[0].url, /=w544-h544-l90-rj$/);
  assert.equal(t.url, "https://music.youtube.com/watch?v=J7p4bzqLvCw");
  assert.ok(r.tracks.every((x) => /^[A-Za-z0-9_-]{11}$/.test(x.id)));

  // Cached: the same search makes no request; offset and limit still apply.
  const page = await p.call("search", { ...songQuery, offset: 2, limit: 3 });
  assert.equal(seen.length, 1);
  assert.deepEqual(page.tracks.map((x) => x.id), r.tracks.slice(2, 5).map((x) => x.id));
});

test("an ISRC hit with the right title goes first and carries the ISRC", async () => {
  const seen = fakeNet((req) => bySearch(req, { USUG11904206: "search-isrc.json" }));
  const p = await load();
  const r = await p.call("search", { ...songQuery, isrc: "usug11904206" });
  assert.deepEqual(seen.map((x) => x.body.query).sort(), ["The Weeknd Blinding Lights", "USUG11904206"]);
  assert.equal(r.tracks[0].id, ID);
  assert.equal(r.tracks[0].isrc, "USUG11904206");
  assert.equal(r.tracks.filter((x) => x.id === ID).length, 1, "no duplicate");
});

test("an ISRC hit with the wrong title is ignored", async () => {
  fakeNet((req) => bySearch(req, { USUG11904206: "search-isrc.json" }));
  const p = await load();
  const r = await p.call("search", { ...songQuery, title: "Save Your Tears", isrc: "USUG11904206" });
  assert.equal(r.tracks[0].id, "J7p4bzqLvCw");
  assert.ok(r.tracks.every((x) => !x.isrc));
});

test("a failing ISRC lookup does not break the search", async () => {
  fakeNet((req) => (req.body?.query === "USUG11904206" ? [500, "{}"] : bySearch(req, {})));
  const p = await load();
  const r = await p.call("search", { ...songQuery, isrc: "USUG11904206" });
  assert.equal(r.tracks[0].id, "J7p4bzqLvCw");
});

test("non-track searches make no requests", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  const r = await p.call("search", { text: "weeknd", types: ["album", "artist"] });
  assert.deepEqual(r, { albums: [], artists: [] });
  assert.equal(seen.length, 0);
});

/** A minimal YouTube Music search reply with the given [id, title, artist, seconds] rows. */
function musicReply(rows) {
  const row = ([id, title, artist, secs]) => ({
    musicResponsiveListItemRenderer: {
      playlistItemData: { videoId: id },
      thumbnail: { musicThumbnailRenderer: { thumbnail: { thumbnails: [{ url: `https://i.ytimg.com/vi/${id}/sddefault.jpg`, width: 640, height: 480 }] } } },
      flexColumns: [
        { musicResponsiveListItemFlexColumnRenderer: { text: { runs: [{ text: title }] } } },
        {
          musicResponsiveListItemFlexColumnRenderer: {
            text: { runs: [{ text: artist }, { text: " • " }, { text: "1M views" }, { text: " • " }, { text: `${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, "0")}` }] },
          },
        },
      ],
    },
  });
  return JSON.stringify({
    contents: { tabbedSearchResultsRenderer: { tabs: [{ tabRenderer: { content: { sectionListRenderer: { contents: [{ musicShelfRenderer: { contents: rows.map(row) } }] } } } }] } },
  });
}

test("versions: true returns remixes, slowed, sped up, live and covers, not the original", async () => {
  const VIDEOS = "EgWKAQIQAWoMEA4QChADEAQQCRAF";
  const replies = {
    "Blinding Lights The Weeknd": [
      ["J7p4bzqLvCw", "Blinding Lights", "The Weeknd", 202], // the original: left out
      ["DFulMvsb6Y0", "Blinding Lights", "Loi", 147], // a cover
      ["8E0GXu9d0tk", "The Weeknd - Blinding Lights", "Some Uploader", 203], // a re-upload: left out
      ["ZAz3rnLGthg", "Flashing Lights", "Kanye West", 238], // another song: left out
    ],
    "Blinding Lights The Weeknd remix": [
      ["hTAojo7-56w", "Blinding Lights (Remix)", "The Weeknd", 217],
      ["5Y8WzYBNoTA", "Blinding Lights (made popular by The Weeknd) [backing version]", "Party Tyme", 202], // karaoke: left out
    ],
    "Blinding Lights The Weeknd live acoustic": [["ewfdRy5jfF8", "Blinding Lights (Live On The 2020 MTV VMAs)", "The Weeknd", 199]],
    "Blinding Lights The Weeknd slowed reverb": [
      ["iDVKMdnvgl8", "the weeknd - blinding lights (slowed + reverb)", "PLAYYYPRETEND", 232],
      ["AWGoEqoZsDY", "The Weeknd - Blinding Lights Remix 20 Minute Loop", "PushaMusik", 1170], // a loop: left out
    ],
    "Blinding Lights The Weeknd sped up": [["yMd34W9DvkI", "The weeknd - blinding lights (sped up+reverb)", "D R E X K E N", 183]],
  };
  const seen = fakeNet((req) => (req.url.startsWith(SEARCH) ? [200, musicReply(replies[req.body.query] ?? [])] : undefined));
  const p = await load();
  const r = await p.call("search", { title: "Blinding Lights", artist: "The Weeknd", versions: true, types: ["track"], limit: 20 });

  assert.equal(seen.length, 5);
  const params = Object.fromEntries(seen.map((x) => [x.body.query, x.body.params]));
  assert.equal(params["Blinding Lights The Weeknd slowed reverb"], VIDEOS, "slowed and sped up are mostly videos");
  assert.equal(params["Blinding Lights The Weeknd sped up"], VIDEOS);
  assert.notEqual(params["Blinding Lights The Weeknd remix"], VIDEOS);

  // Takes turns between the searches, so each kind is near the top.
  assert.deepEqual(r.tracks.map((t) => t.id), ["hTAojo7-56w", "ewfdRy5jfF8", "iDVKMdnvgl8", "yMd34W9DvkI", "DFulMvsb6Y0"]);
  assert.equal(r.tracks[2].artwork[0].url, "https://i.ytimg.com/vi/iDVKMdnvgl8/sddefault.jpg", "video stills keep their own size");
  assert.equal(r.tracks[2].artwork[0].width, 640);

  // Cached, and paging still works.
  const page = await p.call("search", { title: "Blinding Lights", artist: "The Weeknd", versions: true, types: ["track"], offset: 1, limit: 2 });
  assert.equal(seen.length, 5);
  assert.deepEqual(page.tracks.map((t) => t.id), ["ewfdRy5jfF8", "iDVKMdnvgl8"]);
});

const playerNet = (playerFixtures, extra = () => undefined) => {
  let n = 0;
  return fakeNet((req) => {
    if (req.url === SW) return [200, fx("sw.js_data.txt")];
    if (req.url.startsWith(PLAYER)) return [200, fx(playerFixtures[Math.min(n++, playerFixtures.length - 1)])];
    return extra(req);
  });
};

test("resolveStream asks as VISIONOS with the visitor id and picks AAC for normal", async () => {
  const seen = playerNet(["player-ok.json"]);
  const p = await load();
  const s = await p.call("resolveStream", { id: ID, quality: "normal" });
  assert.deepEqual(seen.map((x) => x.url.split("?")[0]), [SW, PLAYER]);
  const player = seen[1];
  assert.equal(player.body.videoId, ID);
  assert.equal(player.body.context.client.clientName, "VISIONOS");
  assert.equal(player.body.context.client.visitorData, VISITOR);
  assert.equal(player.headers["x-goog-visitor-id"], VISITOR);
  assert.equal(player.headers["x-youtube-client-name"], "101");

  assert.equal(s.format, "m4a");
  assert.equal(s.bitrateKbps, 131);
  assert.match(s.url, /itag=140/);
  assert.equal(s.expiresAt, EXPIRE * 1000);
  assert.equal(s.headers, undefined, "YouTube links need no extra headers");

  // Visitor id and stream are both cached.
  assert.deepEqual(await p.call("resolveStream", { id: ID, quality: "normal" }), s);
  assert.equal(seen.length, 2);
  await p.call("resolveStream", { id: ID, quality: "low" });
  assert.equal(seen.length, 3, "new quality: one player call, visitor id reused");
});

test("quality picks: low is the smallest, high prefers Opus, never video", async () => {
  playerNet(["player-ok.json"]);
  const p = await load();
  const low = await p.call("resolveStream", { id: ID, quality: "low" });
  assert.match(low.url, /itag=139/);
  const high = await p.call("resolveStream", { id: ID, quality: "high" });
  assert.equal(high.format, "webm");
  assert.match(high.url, /itag=251/);
  const lossless = await p.call("resolveStream", { id: ID, quality: "lossless" });
  assert.match(lossless.url, /itag=251/);
});

test("a bot check gets a fresh visitor id and one retry", async () => {
  const seen = playerNet(["player-bot.json", "player-ok.json"]);
  const p = await load();
  const s = await p.call("resolveStream", { id: ID, quality: "normal" });
  assert.equal(s.format, "m4a");
  assert.deepEqual(seen.map((x) => x.url.split("?")[0]), [SW, PLAYER, SW, PLAYER]);
});

test("a bot check twice is an error, not a silent miss", async () => {
  playerNet(["player-bot.json"]);
  const p = await load();
  await assert.rejects(p.call("resolveStream", { id: ID }), /bot/i);
});

test("an unavailable video gives no stream", async () => {
  const seen = playerNet(["player-unavailable.json"]);
  const p = await load();
  assert.equal(await p.call("resolveStream", { id: ID }), null);
  assert.equal(seen.length, 2, "no retry for a gone video");
});

test("with no direct audio it falls back to the HLS audio playlist", async () => {
  const noAudio = JSON.parse(fx("player-ok.json"));
  noAudio.streamingData.adaptiveFormats = noAudio.streamingData.adaptiveFormats.filter((f) => f.mimeType.startsWith("video/"));
  const master = [
    "#EXTM3U",
    '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/a/233/index.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default"',
    '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/a/234/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default"',
    "#EXT-X-STREAM-INF:BANDWIDTH=300000,AUDIO=\"234\"",
    "https://manifest.googlevideo.com/v/1.m3u8",
  ].join("\n");
  const seen = fakeNet((req) => {
    if (req.url === SW) return [200, fx("sw.js_data.txt")];
    if (req.url.startsWith(PLAYER)) return [200, JSON.stringify(noAudio)];
    if (req.url.startsWith("https://manifest.googlevideo.com/api/manifest/hls_variant/")) return [200, master];
  });
  const p = await load();
  const s = await p.call("resolveStream", { id: ID, quality: "normal" });
  assert.deepEqual(s, {
    url: "https://manifest.googlevideo.com/a/234/index.m3u8",
    format: "hls",
    bitrateKbps: 128,
    expiresAt: EXPIRE * 1000,
  });
  const low = await p.call("resolveStream", { id: ID, quality: "low" });
  assert.equal(low.url, "https://manifest.googlevideo.com/a/233/index.m3u8");
  assert.equal(seen.filter((x) => x.url === SW).length, 1);
});

test("bad ids give no stream and make no requests", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  for (const id of ["", "short", "has spaces!", "../../etc/pass", "AAAAAAAAAAAA"]) {
    assert.equal(await p.call("resolveStream", { id }), null);
  }
  assert.equal(seen.length, 0);
});
