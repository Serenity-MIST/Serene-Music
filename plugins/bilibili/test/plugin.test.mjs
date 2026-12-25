// Offline tests for Bilibili audio. The plugin runs in the SDK runner's sandbox
// (same rules as the core); the network is replaced by saved Bilibili replies
// in ./fixtures (trimmed real answers).
//
//   node --experimental-vm-modules --no-warnings --test plugins/bilibili/test/plugin.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin, loadManifest } from "../../../plugin-sdk/runner/loader.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, "..");
// Saved links carry a fixed deadline; move it six hours ahead of now so the
// tests don't depend on when they run.
const DEADLINE = Math.floor(Date.now() / 1000) + 6 * 3600;
const fx = (name) => readFileSync(join(HERE, "fixtures", name), "utf8").replace(/deadline=\d+/g, `deadline=${DEADLINE}`);
const fxJson = (name) => JSON.parse(fx(name));

const NAV = "https://api.bilibili.com/x/web-interface/nav";
const SEARCH = "https://api.bilibili.com/x/web-interface/wbi/search/type";
const PAGELIST = "https://api.bilibili.com/x/player/pagelist";
const PLAYURL = "https://api.bilibili.com/x/player/playurl";
const BVID = "BV1ye411H7Gn";
const CID = 1408222946;

const md5 = (s) => createHash("md5").update(s, "utf8").digest("hex");
const MIXIN_TAB = [
  46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
  37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
];
// Keys in nav.json: the file names of img_url and sub_url.
const IMG_KEY = "7cd084941338484aae1ad9425b84077c";
const SUB_KEY = "4932caff0ff746eab6f01bf08b70ac45";
const MIXIN = MIXIN_TAB.map((i) => (IMG_KEY + SUB_KEY)[i]).join("").slice(0, 32);

/** Replace fetch with a router: ({url, headers}) => [status, text] or undefined for 502. Returns the requests seen. */
function fakeNet(route) {
  const seen = [];
  globalThis.fetch = async (url, init = {}) => {
    const h = Object.fromEntries(new Headers(init.headers ?? {}).entries());
    const req = { url: String(url), headers: h };
    seen.push(req);
    const r = route(req) ?? [502, "error code: 502"];
    return new Response(r[1], { status: r[0], headers: { "content-type": "application/json" } });
  };
  return seen;
}

const quiet = { log: () => {} };
const load = () => loadPlugin(PLUGIN, { ...quiet });
const startsWith = (req, base) => req.url === base || req.url.startsWith(`${base}?`);
const happy = (req) => {
  if (startsWith(req, NAV)) return [200, fx("nav.json")];
  if (startsWith(req, SEARCH)) return [200, fx("search-blinding.json")];
  if (startsWith(req, PAGELIST)) return [200, fx("pagelist.json")];
  if (startsWith(req, PLAYURL)) return [200, fx("playurl.json")];
};
const songQuery = { title: "Blinding Lights", artist: "The Weeknd", durationMs: 200000, types: ["track"], limit: 20 };
const params = (url) => Object.fromEntries(new URL(url).searchParams.entries());
// A search reply with the given result rows.
const searchReply = (rows) =>
  JSON.stringify({
    code: 0,
    data: { result: rows.map(([bvid, title, duration, author = "Someone"], i) => ({ bvid, title, duration, author, pic: `//i0.hdslb.com/bfs/archive/${i}.jpg` })) },
  });

test("manifest is valid", async () => {
  const { errors, manifest } = await loadManifest(PLUGIN);
  assert.deepEqual(errors, []);
  assert.equal(manifest.id, "serene.bilibili");
  assert.equal(manifest.name, "Bilibili audio");
  assert.deepEqual(manifest.kinds, ["source"]);
  assert.deepEqual(manifest.provides, ["search", "resolveStream"]);
  assert.deepEqual(manifest.domains, ["api.bilibili.com"]);
  assert.deepEqual(manifest.rateLimit, { requests: 2, perSeconds: 1 });
  assert.ok(manifest.description.length <= 300);
});

test("md5 matches node's crypto, including Chinese and long input", async () => {
  // md5 is not exported; read it through the search signature instead, one
  // keyword at a time. The keyword is part of the signed text, so each one
  // exercises a different input to the hash.
  const keywords = ["a", "abc", "晴天 周杰伦", "x".repeat(60), "😀 emoji + 中文", "The Weeknd Blinding Lights", "y".repeat(130)];
  for (const kw of keywords) {
    const seen = fakeNet(happy);
    const p = await load();
    await p.call("search", { text: kw, types: ["track"] });
    const url = seen.find((r) => startsWith(r, SEARCH)).url;
    const rid = /&w_rid=([0-9a-f]{32})$/.exec(url)?.[1];
    assert.ok(rid, `w_rid present for ${kw}`);
    const unsigned = url.slice(url.indexOf("?") + 1, url.lastIndexOf("&w_rid="));
    assert.equal(rid, md5(unsigned + MIXIN), `signature for ${kw}`);
  }
});

test("search sends a correctly signed WBI request with browser headers", async () => {
  const seen = fakeNet(happy);
  const p = await load();
  await p.call("search", songQuery);
  assert.equal(seen.length, 2, "nav, then search");
  assert.ok(startsWith(seen[0], NAV));
  const req = seen[1];
  assert.ok(startsWith(req, SEARCH));
  assert.match(req.headers["user-agent"], /Mozilla\/5\.0 .*Chrome/);
  assert.equal(req.headers.referer, "https://www.bilibili.com/");

  const q = params(req.url);
  assert.equal(q.search_type, "video");
  assert.equal(q.keyword, "The Weeknd Blinding Lights");
  assert.equal(q.page, "1");
  const wts = Number(q.wts);
  assert.ok(Math.abs(wts - Date.now() / 1000) < 10, "wts is unix seconds, now");

  // Independent signature: sorted keys, the exact query text, md5 over query + mixin key.
  const query = `keyword=The%20Weeknd%20Blinding%20Lights&page=1&search_type=video&wts=${wts}`;
  assert.equal(req.url, `${SEARCH}?${query}&w_rid=${md5(query + MIXIN)}`);
  assert.equal(q.w_rid, md5(query + MIXIN));
});

test("WBI signing strips !'()* from values and encodes spaces as %20", async () => {
  const seen = fakeNet(happy);
  const p = await load();
  await p.call("search", { text: "it's (a) test! *x*", types: ["track"] });
  const url = seen.find((r) => startsWith(r, SEARCH)).url;
  const wts = params(url).wts;
  const query = `keyword=its%20a%20test%20x&page=1&search_type=video&wts=${wts}`;
  assert.equal(url, `${SEARCH}?${query}&w_rid=${md5(query + MIXIN)}`);
});

test("the WBI keys are cached: a second search makes one request", async () => {
  const seen = fakeNet(happy);
  const p = await load();
  await p.call("search", { text: "one", types: ["track"] });
  await p.call("search", { text: "two", types: ["track"] });
  assert.equal(seen.filter((r) => startsWith(r, NAV)).length, 1);
  assert.equal(seen.filter((r) => startsWith(r, SEARCH)).length, 2);
});

test("search cleans titles, makes https artwork and keeps real fields", async () => {
  fakeNet(happy);
  const p = await load();
  const r = await p.call("search", songQuery);
  assert.equal(r.tracks.length, 8);
  const t = r.tracks[0];
  assert.equal(t.id, BVID);
  assert.equal(t.title, "见证历史！B榜第一神曲《Blinding Lights》破40亿播放量");
  assert.deepEqual(t.artists, [{ name: "MusicK1字幕痴汉" }]);
  assert.equal(t.durationMs, 263000);
  assert.deepEqual(t.artwork, [{ url: "https://i2.hdslb.com/bfs/archive/8255a28a8b67beaf98d7526d4391866b637c7324.jpg" }]);
  assert.equal(t.url, `https://www.bilibili.com/video/${BVID}`);
  assert.ok(r.tracks.every((x) => !/<|em class/.test(x.title)));
  assert.ok(r.tracks.every((x) => /^BV[0-9A-Za-z]{10}$/.test(x.id)));
  assert.ok(r.tracks.every((x) => x.kind !== "official_audio"));
  // A live video is found by its Chinese title word.
  assert.equal(r.tracks.find((x) => x.id === "BV11s4y1E7CL").kind, "live");
  assert.equal(r.tracks.find((x) => x.id === "BV1DmJC6ZECw").kind, "upload");
});

test("search decodes HTML entities and strips every tag", async () => {
  fakeNet((req) =>
    startsWith(req, SEARCH)
      ? [200, searchReply([["BV1aaaaaaaaa", `Tom &amp; Jerry &#39;s <em class="keyword">Song</em> &quot;x&quot;`, "3:00"]])]
      : happy(req),
  );
  const p = await load();
  const r = await p.call("search", songQuery);
  assert.equal(r.tracks[0].title, `Tom & Jerry 's Song "x"`);
});

test("search drops mixes over 20 minutes when the query has an artist, keeps them for search-box text", async () => {
  const rows = [
    ["BV1aaaaaaaaa", "Song", "3:30"],
    ["BV1bbbbbbbbb", "Song full album mix", "83:54"],
    ["BV1ccccccccc", "Song 20 min", "20:00"],
    ["BV1ddddddddd", "Song 1:01:00", "1:01:00"],
  ];
  fakeNet((req) => (startsWith(req, SEARCH) ? [200, searchReply(rows)] : happy(req)));
  const p = await load();
  const withArtist = await p.call("search", songQuery);
  assert.deepEqual(withArtist.tracks.map((t) => t.id), ["BV1aaaaaaaaa", "BV1ccccccccc"]);
  assert.equal(withArtist.tracks[0].durationMs, 210000);
  const plain = await p.call("search", { text: "lofi", types: ["track"] });
  assert.deepEqual(plain.tracks.map((t) => t.id), rows.map((r) => r[0]));
  assert.equal(plain.tracks[1].durationMs, (83 * 60 + 54) * 1000);
  assert.equal(plain.tracks[3].durationMs, 3660000);
});

test("search maps title words to kinds, and never to official_audio", async () => {
  const cases = [
    ["Song (Live at Wembley)", "live"],
    ["周杰伦 晴天 演唱会 现场版", "live"],
    ["晴天 翻唱 女声", "cover"],
    ["Song (cover by me)", "cover"],
    ["Song 伴奏", "cover"],
    ["Song instrumental", "cover"],
    ["Song Remix 2024", "remix"],
    ["Song lyrics video", "lyric_video"],
    ["晴天 歌词版", "lyric_video"],
    ["Song sped up", "sped_up"],
    ["晴天 加速版", "sped_up"],
    ["Song 1小时循环", "extended"],
    ["Song 10 hours loop", "extended"],
    ["Song (Official Video)", "upload"],
    ["Song", "upload"],
  ];
  fakeNet((req) =>
    startsWith(req, SEARCH)
      ? [200, searchReply(cases.map(([title], i) => [`BV1${String(i).padStart(9, "0")}`, title, "3:00"]))]
      : happy(req),
  );
  const p = await load();
  const r = await p.call("search", songQuery);
  assert.deepEqual(r.tracks.map((t) => [t.title, t.kind]), cases);
});

test("search results are cached for repeats, paging works, and bad rows are skipped", async () => {
  const rows = [["BV1aaaaaaaaa", "One", "1:00"], ["bad", "Bad id", "1:00"], ["BV1bbbbbbbbb", "Two", "1:00"], ["BV1ccccccccc", "Three", "1:00"]];
  const seen = fakeNet((req) => (startsWith(req, SEARCH) ? [200, searchReply(rows)] : happy(req)));
  const p = await load();
  const all = await p.call("search", songQuery);
  assert.deepEqual(all.tracks.map((t) => t.title), ["One", "Two", "Three"]);
  const n = seen.length;
  const page = await p.call("search", { ...songQuery, offset: 1, limit: 1 });
  assert.deepEqual(page.tracks.map((t) => t.title), ["Two"]);
  assert.equal(seen.length, n, "cached: no new request");
});

test("a search with no results gives an empty list; other types give nothing", async () => {
  const seen = fakeNet((req) => (startsWith(req, SEARCH) ? [200, JSON.stringify({ code: 0, data: { numResults: 0 } })] : happy(req)));
  const p = await load();
  assert.deepEqual(await p.call("search", songQuery), { tracks: [] });
  const n = seen.length;
  assert.deepEqual(await p.call("search", { text: "x", types: ["album"] }), {});
  assert.deepEqual(await p.call("search", { types: ["track"] }), { tracks: [] });
  assert.equal(seen.length, n, "no request for those");
});

test("resolveStream picks the file by quality and returns headers and expiresAt", async () => {
  const want = { low: [30216, 47], normal: [30232, 97], high: [30280, 151], lossless: [30280, 151] };
  for (const [quality, [id, kbps]] of Object.entries(want)) {
    const seen = fakeNet(happy);
    const p = await load();
    const s = await p.call("resolveStream", { id: BVID, quality });
    assert.ok(s.url.includes(`-1-${id}.m4s`), `${quality} gives ${id}`);
    assert.equal(s.format, "m4a");
    assert.equal(s.bitrateKbps, kbps);
    assert.equal(s.expiresAt, DEADLINE * 1000);
    assert.equal(s.headers["referer"], "https://www.bilibili.com/");
    assert.match(s.headers["user-agent"], /Mozilla\/5\.0 .*Chrome/);
    assert.equal(seen.length, 2, "pagelist, then playurl; no WBI");
    assert.ok(startsWith(seen[0], PAGELIST) && seen[0].url.endsWith(`bvid=${BVID}`));
    assert.equal(seen[1].url, `${PLAYURL}?bvid=${BVID}&cid=${CID}&fnval=16&otype=json`);
    assert.equal(seen[1].headers.referer, "https://www.bilibili.com/");
  }
});

test("lossless uses flac only when it is present and not null", async () => {
  const flacUrl = `https://upos-hz-mirrorakam.akamaized.net/upgcxcode/x/${CID}-1-30251.m4s?deadline=${DEADLINE}`;
  const withFlac = fxJson("playurl.json");
  withFlac.data.dash.flac = { display: true, audio: { id: 30251, bandwidth: 900000, codecs: "fLaC", baseUrl: flacUrl, backupUrl: [] } };
  fakeNet((req) => (startsWith(req, PLAYURL) ? [200, JSON.stringify(withFlac)] : happy(req)));
  let p = await load();
  const lossless = await p.call("resolveStream", { id: BVID, quality: "lossless" });
  assert.equal(lossless.url, flacUrl);
  assert.equal(lossless.format, "flac");
  assert.equal(lossless.bitrateKbps, 900);
  const high = await p.call("resolveStream", { id: BVID, quality: "high" });
  assert.equal(high.format, "m4a", "high stays on AAC");

  const nullFlac = fxJson("playurl.json");
  nullFlac.data.dash.flac = { display: false, audio: null };
  fakeNet((req) => (startsWith(req, PLAYURL) ? [200, JSON.stringify(nullFlac)] : happy(req)));
  p = await load();
  const s = await p.call("resolveStream", { id: BVID, quality: "lossless" });
  assert.equal(s.format, "m4a");
  assert.ok(s.url.includes("-30280.m4s"));
});

test("expiresAt falls back to about an hour when the link has no deadline", async () => {
  const noDeadline = fx("playurl.json").replace(/deadline=\d+/g, "x=1");
  fakeNet((req) => (startsWith(req, PLAYURL) ? [200, noDeadline] : happy(req)));
  const p = await load();
  const before = Date.now();
  const s = await p.call("resolveStream", { id: BVID, quality: "normal" });
  assert.ok(Math.abs(s.expiresAt - (before + 3600 * 1000)) < 5000);
});

test("a stream is cached until 10 minutes before it expires", async () => {
  const seen = fakeNet(happy);
  const p = await load();
  const a = await p.call("resolveStream", { id: BVID, quality: "normal" });
  const n = seen.length;
  const b = await p.call("resolveStream", { id: BVID, quality: "normal" });
  assert.deepEqual(b, a);
  assert.equal(seen.length, n, "second call is served from the cache");
  await p.call("resolveStream", { id: BVID, quality: "low" });
  assert.equal(seen.filter((r) => startsWith(r, PAGELIST)).length, 1, "the cid is remembered across qualities");

  // A link that expires within 10 minutes is not cached.
  const soon = fx("playurl.json").replace(/deadline=\d+/g, `deadline=${Math.floor(Date.now() / 1000) + 300}`);
  const seen2 = fakeNet((req) => (startsWith(req, PLAYURL) ? [200, soon] : happy(req)));
  const p2 = await load();
  await p2.call("resolveStream", { id: BVID, quality: "normal" });
  const n2 = seen2.length;
  await p2.call("resolveStream", { id: BVID, quality: "normal" });
  assert.ok(seen2.length > n2, "asked again");
});

test("risk control (-412, -352 or HTTP 412) gives rate_limited, on search and on stream", async () => {
  for (const reply of [[200, JSON.stringify({ code: -412, message: "request was banned" })], [200, JSON.stringify({ code: -352 })], [412, "<html>blocked</html>"]]) {
    const seen = fakeNet((req) => (startsWith(req, SEARCH) || startsWith(req, PAGELIST) ? reply : happy(req)));
    const p = await load();
    await assert.rejects(p.call("search", songQuery), { code: "rate_limited" });
    await assert.rejects(p.call("resolveStream", { id: BVID, quality: "normal" }), { code: "rate_limited" });
    assert.equal(seen.filter((r) => startsWith(r, SEARCH)).length, 1, "no retry tricks");
  }
  fakeNet((req) => (startsWith(req, PLAYURL) ? [200, JSON.stringify({ code: -412 })] : happy(req)));
  const p = await load();
  await assert.rejects(p.call("resolveStream", { id: BVID, quality: "normal" }), { code: "rate_limited" });
});

test("a missing video (-404, 62002 or -400) gives null", async () => {
  for (const code of [-404, 62002, -400]) {
    fakeNet((req) => (startsWith(req, PAGELIST) ? [200, JSON.stringify({ code, message: "gone" })] : happy(req)));
    const p = await load();
    assert.equal(await p.call("resolveStream", { id: BVID, quality: "normal" }), null);
  }
  fakeNet((req) => (startsWith(req, PLAYURL) ? [200, JSON.stringify({ code: -404 })] : happy(req)));
  const p = await load();
  assert.equal(await p.call("resolveStream", { id: BVID, quality: "normal" }), null);
});

test("a bad id makes no requests", async () => {
  const seen = fakeNet(happy);
  const p = await load();
  for (const id of ["", "dQw4w9WgXcQ", "BV1ye411H7G", "BV1ye411H7Gn1", "BV1ye411H7G!", "../x", "av170001"]) {
    assert.equal(await p.call("resolveStream", { id, quality: "normal" }), null, id);
  }
  assert.equal(seen.length, 0);
  assert.equal(p.stats.requests, 0);
});

test("a non-JSON or unexpected reply is bad_response", async () => {
  fakeNet((req) => (startsWith(req, NAV) ? [200, "<html>hi</html>"] : happy(req)));
  let p = await load();
  await assert.rejects(p.call("search", songQuery), { code: "bad_response" });
  fakeNet((req) => (startsWith(req, NAV) ? [200, JSON.stringify({ code: -101, data: {} })] : happy(req)));
  p = await load();
  await assert.rejects(p.call("search", songQuery), { code: "bad_response" });
});

test("a request to prove you are human is rate_limited, not 'nothing found'", async () => {
  fakeNet((req) => (startsWith(req, SEARCH) ? [200, JSON.stringify({ code: 0, data: { v_voucher: "voucher_x" } })] : happy(req)));
  const p = await load();
  await assert.rejects(p.call("search", songQuery), { code: "rate_limited" });
});
