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
const SONGS = "EgWKAQIIAWoMEA4QChADEAQQCRAF";
const VIDEOS = "EgWKAQIQAWoMEA4QChADEAQQCRAF";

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
  assert.equal(seen.length, 2, "songs and videos");
  assert.equal(seen[0].body.query, "The Weeknd Blinding Lights");
  assert.equal(seen[0].body.params, SONGS, "songs filter");
  assert.equal(seen[0].body.context.client.clientName, "WEB_REMIX");
  assert.equal(seen[0].headers["x-youtube-client-name"], "67");

  assert.equal(r.tracks.length, 8);
  const t = r.tracks[0];
  assert.equal(t.id, "J7p4bzqLvCw");
  assert.equal(t.title, "Blinding Lights");
  assert.deepEqual(t.artists, [{ name: "The Weeknd" }]);
  assert.equal(t.album.id, "MPREb_4U7yfKKFZLv");
  assert.equal(t.durationMs, 202000);
  assert.equal(t.kind, "official_audio");
  assert.match(t.artwork[0].url, /=w544-h544-l90-rj$/);
  assert.equal(t.url, "https://music.youtube.com/watch?v=J7p4bzqLvCw");
  assert.ok(r.tracks.every((x) => /^[A-Za-z0-9_-]{11}$/.test(x.id)));

  // Cached: the same search makes no request; offset and limit still apply.
  const page = await p.call("search", { ...songQuery, offset: 2, limit: 3 });
  assert.equal(seen.length, 2);
  assert.deepEqual(page.tracks.map((x) => x.id), r.tracks.slice(2, 5).map((x) => x.id));
});

/** A reply whose songs and videos come from one list each, chosen by the search filter. */
const bySide = (songs, videos) => (req) =>
  req.url.startsWith(SEARCH) ? [200, musicReply(req.body.params === VIDEOS ? videos : songs)] : undefined;

test("a matcher query sends 2 requests: 5 songs, then at most 5 new videos, then the other songs", async () => {
  const songs = [1, 2, 3, 4, 5, 6, 7, 8].map((n) => [`SSSSSSSSSS${n}`, n === 2 ? "Redbone (Live)" : "Redbone", "Childish Gambino", 326, "ATV", "album"]);
  const videos = [
    songs[0], // already a song: dropped
    ...[1, 2, 3, 4, 5, 6, 7].map((n) => [`VVVVVVVVVV${n}`, `Redbone video ${n}`, "Childish Gambino", 330, "OMV", "artist"]),
  ];
  const seen = fakeNet(bySide(songs, videos));
  const p = await load();
  const q = { title: "Redbone", artist: "Childish Gambino", durationMs: 326000, types: ["track"] };
  const r = await p.call("search", { ...q, limit: 10 });
  assert.equal(seen.length, 2);
  assert.deepEqual(seen.map((x) => x.body.params).sort(), [SONGS, VIDEOS].sort());
  assert.ok(seen.every((x) => x.body.query === "Childish Gambino Redbone"));
  assert.deepEqual(r.tracks.map((t) => t.id), [
    "SSSSSSSSSS1", "SSSSSSSSSS2", "SSSSSSSSSS3", "SSSSSSSSSS4", "SSSSSSSSSS5",
    "VVVVVVVVVV1", "VVVVVVVVVV2", "VVVVVVVVVV3", "VVVVVVVVVV4", "VVVVVVVVVV5",
  ]);
  assert.deepEqual(r.tracks.map((t) => t.kind), ["official_audio", "live", "official_audio", "official_audio", "official_audio", ...Array(5).fill("music_video")]);

  // The rest of the songs come after the videos, and paging works on the cached list.
  const all = await p.call("search", { ...q, limit: 50 });
  assert.deepEqual(all.tracks.slice(10).map((t) => t.id), ["SSSSSSSSSS6", "SSSSSSSSSS7", "SSSSSSSSSS8"]);
  assert.equal(seen.length, 2, "cached: no new request");
});

test("a failing Videos request still returns the songs", async () => {
  fakeNet((req) => (req.body?.params === VIDEOS ? [500, "{}"] : bySearch(req, {})));
  const p = await load();
  const r = await p.call("search", songQuery);
  assert.equal(r.tracks.length, 8);
  assert.equal(r.tracks[0].id, "J7p4bzqLvCw");
});

const YT_SEARCH = "https://www.youtube.com/youtubei/v1/search";
const ytReply = (rows) =>
  JSON.stringify({
    contents: { twoColumnSearchResultsRenderer: { primaryContents: { sectionListRenderer: { contents: [
      { itemSectionRenderer: { contents: [{ adSlotRenderer: {} }, ...rows.map(([videoId, title, by, len]) => ({
        videoRenderer: { videoId, title: { runs: [{ text: title }] }, ownerText: { runs: [{ text: by }] }, lengthText: len && { simpleText: len }, thumbnail: { thumbnails: [{ url: "https://i.ytimg.com/a.jpg", width: 720, height: 404 }] } },
      }))] } },
      { continuationItemRenderer: {} },
    ] } } } },
  });

test("uploads: true also reads YouTube's own videos, by whoever uploaded them", async () => {
  const rows = [
    ["UUUUUUUUUU1", "uMgqashiyo Ndlovu - Ukufa", "Maskandi Channel", "4:51"],
    ["UUUUUUUUUU2", "Live now", "Someone", undefined],
    ["UUUUUUUUUU3", "Ukufa cover", "Fan", "1:02:03"],
  ];
  const music = bySide([["SSSSSSSSSS1", "Ukufa", "Another Act", 200, "ATV", "album"]], [["UUUUUUUUUU1", "again", "x", 291, "UGC", "x"]]);
  const seen = fakeNet((req) => (req.url.startsWith(YT_SEARCH) ? [200, ytReply(rows)] : music(req)));
  const p = await load();
  const q = { text: "Ukufa uMgqashiyo Ndlovu", title: "Ukufa", artist: "uMgqashiyo Ndlovu", types: ["track"], uploads: true, limit: 25 };
  const r = await p.call("search", q);
  assert.equal(seen.length, 3);
  assert.ok(seen.every((x) => x.body.query === "Ukufa uMgqashiyo Ndlovu"));
  assert.deepEqual(r.tracks.map((t) => [t.id, t.kind]), [
    ["UUUUUUUUUU1", "upload"], ["SSSSSSSSSS1", "cover"], ["UUUUUUUUUU3", "cover"],
  ]);
  assert.equal(r.tracks[0].artists[0].name, "Maskandi Channel");
  assert.equal(r.tracks[0].durationMs, 291000);
  await p.call("search", q);
  assert.equal(seen.length, 3, "cached");
});

test("uploads: true still answers when YouTube's own search fails", async () => {
  fakeNet(bySide([["SSSSSSSSSS1", "Ukufa", "uMgqashiyo Ndlovu", 200, "ATV", "album"]], []));
  const p = await load();
  const r = await p.call("search", { text: "Ukufa", types: ["track"], uploads: true });
  assert.deepEqual(r.tracks.map((t) => t.id), ["SSSSSSSSSS1"]);
});

test("search-box text sends only the Songs request", async () => {
  const seen = fakeNet((req) => bySearch(req, {}));
  const p = await load();
  const r = await p.call("search", { text: "Redbone", types: ["track"], limit: 20 });
  assert.equal(seen.length, 1);
  assert.equal(seen[0].body.params, SONGS);
  assert.equal(seen[0].body.query, "Redbone");
  assert.equal(r.tracks.length, 8);
});

test("every result gets a kind, and only official audio and live keep the album", async () => {
  // [id, title, artist, secs, type, sub-run: "album" | "artist" | "channel" | none]
  const rows = [
    ["KKKKKKKKK01", "Song", "Artist", 200, "ATV", "album"],
    ["KKKKKKKKK02", "Song (Official Video)", "Artist", 200, "OMV", "artist"],
    ["KKKKKKKKK03", "Song", "Artist", 200, "OFFICIAL_SOURCE_MUSIC", "artist"],
    ["KKKKKKKKK04", "Song fan upload", "Some Channel", 200, "UGC", "channel"],
    ["KKKKKKKKK05", "Song (Lyrics)", "Artist", 200, "ATV", "album"],
    ["KKKKKKKKK06", "Song [Lyrics]", "Artist", 200, "OMV", "artist"],
    ["KKKKKKKKK07", "Song Official Lyric Video", "Artist", 200, "OMV", "artist"],
    ["KKKKKKKKK08", "Song (Live)", "Artist", 200, "ATV", "album"],
    ["KKKKKKKKK09", "Song (Live at Wembley)", "Artist", 200, "OMV", "artist"],
    ["KKKKKKKKK10", "Song", "Artist", 200, undefined, "album"], // missing type, has album
    ["KKKKKKKKK11", "Song", "Some Channel", 200, undefined, "channel"], // missing type, no album
    ["KKKKKKKKK12", "Song", "Artist", 200, "SOMETHING_NEW", "album"], // unknown type, has album
    ["KKKKKKKKK13", "Delivery", "Artist", 200, "UGC", "album"], // "live" only as part of a word
    ["KKKKKKKKK14", "Song", "Artist", 200, "ATV", "live-album"], // album title says live
  ];
  fakeNet(bySide(rows, []));
  const p = await load();
  const r = await p.call("search", { title: "Song", artist: "Artist", types: ["track"], limit: 50 });
  const got = Object.fromEntries(r.tracks.map((t) => [t.id.slice(-2), t]));
  const kinds = r.tracks.map((t) => t.kind);
  assert.deepEqual(kinds, [
    "official_audio", "music_video", "music_video", "upload", "lyric_video", "lyric_video", "lyric_video",
    "live", "live", "official_audio", "upload", "official_audio", "upload", "live",
  ]);
  const withAlbum = r.tracks.filter((t) => t.album).map((t) => t.id.slice(-2));
  assert.deepEqual(withAlbum, ["01", "08", "10", "12", "14"], "album only on official_audio and live");
  assert.equal(got["04"].artists[0].name, "Some Channel", "an upload keeps its channel as the artist");
  assert.equal(got["02"].artists[0].name, "Artist");
  assert.equal(got["01"].durationMs, 200000, "the views run is not a duration");
});

/** Run one matcher (or search-box) query over rows and return {id: kind}. */
async function kindsOf(rows, query) {
  fakeNet(bySide(rows, []));
  const p = await load();
  const r = await p.call("search", { types: ["track"], limit: 50, ...query });
  return Object.fromEntries(r.tracks.map((t) => [t.id, t.kind]));
}

// Real titles and channels from YouTube Music (Dec 2026). [id, title, channel, secs, type, side]
const REDBONE = { title: "Come and Get Your Love", artist: "Redbone" };
const REDBONE_ROWS = [
  ["RB000000001", "Come and Get Your Love (Single Version)", "Redbone", 206, "ATV", "album"],
  ["RB000000002", "Come and Get Your Love", "Roney Marczak", 212, "ATV", "album"], // someone else's recording
  ["RB000000003", "Come and Get Your Love (By Redbone)", "ZZang KARAOKE", 213, "ATV", "album"],
  ["RB000000004", "Come And Get Your Love", "Redbone", 207, "ATV", "karaoke-album"],
  ["RB000000005", "Come and Get Your Love", "Hamilton, Joe Frank & Reynolds", 207, "OMV", "artist"],
  ["RB000000006", "Redbone - Come and Get Your Love (Pop Punk Cover)", "Punk Cover Moose", 253, "OMV", "artist"],
  ["RB000000007", "Redbone - Come and Get Your Love | Lyrics/Letra | Subtitulado al Español", "Michael Lyrics", 213, "UGC", "channel"],
  ["RB000000008", "Redbone - Come And Get Your Love Live (Enhanced Audio)", "Zach J", 210, "UGC", "channel"],
  ["RB000000009", "Redbone – Come and Get Your Love (Long Version) (Slowed Down)", "Slowed Down RNB", 393, "UGC", "channel"],
  ["RB000000010", "Redbone - Come and get your love instrumental [LOOPABLE]", "Derpy Hooves", 215, "UGC", "channel"],
  ["RB000000011", "Redbone - Come and Get Your Love - Pete Le Freq Remix", "Pete Le Freq", 397, "UGC", "channel"],
  ["RB000000012", "Redbone - Come and Get Your Love KARAOKE", "KEEP THE BEST ALIVE", 208, "UGC", "channel"],
  ["RB000000013", "Redbone - Come And Get Your Love (1974)", "adamtrng", 212, "UGC", "channel"],
  ["RB000000014", "Redbone - Come and Get Your Love (Official Video)", "Some Re-uploader", 212, "UGC", "channel"], // a re-upload
  ["RB000000015", "Come and Get Your Love (Official Video)", "Redbone", 212, "OMV", "artist"],
  ["RB000000016", "Come and Get Your Love", "Redbone - Topic", 207, "ATV"], // plain-text channel
  ["RB000000017", "Come and Get Your Love", "Roney Marczak - Topic", 212, "ATV"],
  ["RB000000018", "Delivery", "Redbone", 200, "ATV", "album"], // "live" only inside a word
  ["RB000000019", "Alive", "Redbone", 200, "ATV", "album"],
  ["RB000000020", "Got to Get Your Love", "Clyde Alexander & Sanction", 584, "ATV", "album"], // another song
  ["RB000000021", "Come and Get Your Love", "Some Label", 207, "OFFICIAL_SOURCE_MUSIC", "artist"], // another act, same song
];

test("a known artist: ATV alone is not official audio, and each row gets its own kind", async () => {
  const k = await kindsOf(REDBONE_ROWS, REDBONE);
  assert.deepEqual(k, {
    RB000000001: "official_audio",
    RB000000002: "cover",
    RB000000003: "cover",
    RB000000004: "cover", // Redbone's name, but a karaoke album
    RB000000005: "cover", // an OMV by another act
    RB000000006: "cover",
    RB000000007: "upload", // "Lyrics" in the title but not (Lyrics) or a lyric video
    RB000000008: "live",
    RB000000009: "sped_up",
    RB000000010: "extended",
    RB000000011: "remix",
    RB000000012: "cover", // karaoke, UGC, other channel
    RB000000013: "upload",
    RB000000014: "upload", // "Official Video" on a user channel is a re-upload
    RB000000015: "music_video",
    RB000000016: "official_audio", // "<artist> - Topic"
    RB000000017: "cover", // someone else's Topic channel
    RB000000018: "official_audio", // "Delivery" is not live
    RB000000019: "official_audio", // "Alive" is not live
    RB000000020: "upload", // another artist and another song is not a cover
    RB000000021: "cover", // OFFICIAL_SOURCE_MUSIC counts like ATV and OMV
  });
});

test("search-box text has no artist, so ATV alone is still official audio", async () => {
  const rows = [
    ["SB000000001", "Come and Get Your Love", "Roney Marczak", 212, "ATV", "album"],
    ["SB000000002", "Come and Get Your Love (Official Video)", "Redbone", 212, "OMV", "artist"],
    ["SB000000003", "Redbone - Come And Get Your Love (1974)", "adamtrng", 212, "UGC", "channel"],
    ["SB000000004", "Redbone - Come and Get Your Love (Official Video)", "Some Re-uploader", 212, "UGC", "channel"],
    ["SB000000005", "Come and Get Your Love (Made Famous by Redbone)", "Hits Selection", 212, "ATV", "artist"],
    ["SB000000006", "Come and Get Your Love (Live)", "Redbone", 212, "ATV", "album"],
  ];
  assert.deepEqual(await kindsOf(rows, { text: "come and get your love" }), {
    SB000000001: "official_audio",
    SB000000002: "music_video",
    SB000000003: "upload",
    SB000000004: "upload",
    SB000000005: "cover",
    SB000000006: "live",
  });
});

test("more real kinds: lyric video, extended, remix, live, covers and re-uploads", async () => {
  const rows = [
    ["BL000000001", "Blinding Lights", "The Weeknd", 202, "ATV", "album"],
    ["BL000000002", "Blinding Lights (Official Video)", "The Weeknd", 263, "OMV", "artist"],
    ["BL000000003", "Blinding Lights [Remix] (Official Lyric Video)", "The Weeknd ft. ROSALÍA", 215, "OMV", "artist"],
    ["BL000000004", "Blinding Lights (Extended Raversday Remix)", "The Weekend", 379, "ATV"],
    ["BL000000005", "The Weeknd - Blinding Lights (10 Minutes Version)", "Music Beat", 617, "UGC", "channel"],
    ["BL000000006", "Blinding Lights (lofi remix)", "The Remix Station", 133, "ATV", "artist"],
    ["BL000000007", "Blinding Lights (Originally Performed by The Weeknd) (Piano Karaoke Version)", "Sing2Piano", 178, "ATV", "album"],
    ["BL000000008", "The Weeknd - Blinding Lights (IMY2 Cover)", "IMY2", 201, "OMV", "artist"],
    ["BL000000009", "Blinding Lights", "Teddy Swims", 216, "OMV", "artist"],
    ["BL000000010", "The Weeknd: \"Blinding Lights\"", "The Late Show with Stephen Colbert", 219, "UGC", "channel"],
    ["BL000000011", "The Weekend - Blinding Lights - live 2021 Super Bowl LV halftime Show", "MANCHESTER LIVE CONCERTS", 245, "UGC", "channel"],
    ["BL000000012", "Blinding Lights (Official Instrumental)", "The Weeknd", 204, "OMV", "artist"],
    ["BL000000013", "The Weeknd - Blinding Lights (sped up+reverb)", "D R E X K E N", 183, "UGC", "channel"],
    ["BL000000014", "Blinding Lights", "ordinary mondays", 113, "ATV"],
    ["BL000000015", "Flashing Lights", "Kanye West", 238, "ATV", "album"],
    ["BL000000016", "Blinding Light (LMB)", "Luxury Mafia Beats", 168, "ATV", "artist"],
  ];
  assert.deepEqual(await kindsOf(rows, { title: "Blinding Lights", artist: "The Weeknd" }), {
    BL000000001: "official_audio",
    BL000000002: "music_video",
    BL000000003: "lyric_video",
    BL000000004: "extended",
    BL000000005: "extended",
    BL000000006: "remix",
    BL000000007: "cover",
    BL000000008: "cover",
    BL000000009: "cover",
    BL000000010: "upload",
    BL000000011: "live",
    BL000000012: "music_video",
    BL000000013: "sped_up",
    BL000000014: "cover", // same song, other artist
    BL000000015: "upload", // other song
    BL000000016: "upload", // "Blinding Light" is not "Blinding Lights"
  });
});

test("another artist's other song is an upload, and an official source row by another act is a cover", async () => {
  const rows = [
    ["CG000000001", "Redbone", "Childish Gambino", 327, "ATV", "album"],
    ["CG000000002", "Come and Get Your Love (Single Version)", "Redbone", 206, "ATV", "album"],
    ["CG000000003", "Redbone", "Alex Aiono & William Singe", 105, "OFFICIAL_SOURCE_MUSIC", "artist"],
    ["CG000000004", "Redbone", "Leuliñ, Childish Gambino", 220, "ATV", "artist"], // names the artist among others
    ["CG000000005", "Redbone (feat. The Notorious B.I.G. & 2Pac)", "damnJonah", 371, "UGC", "channel"],
  ];
  assert.deepEqual(await kindsOf(rows, { title: "Redbone", artist: "Childish Gambino" }), {
    CG000000001: "official_audio",
    CG000000002: "upload",
    CG000000003: "cover",
    CG000000004: "official_audio",
    CG000000005: "upload",
  });
});

test("the musicVideoType is also read from the title run when the overlay lacks it", async () => {
  const reply = JSON.parse(musicReply([["LLLLLLLLL01", "Song", "Artist", 200, "OMV", "artist"]]));
  const row = reply.contents.tabbedSearchResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer.contents[0].musicShelfRenderer.contents[0]
    .musicResponsiveListItemRenderer;
  const wep = row.overlay.musicItemThumbnailOverlayRenderer.content.musicPlayButtonRenderer.playNavigationEndpoint.watchEndpoint;
  delete row.overlay;
  row.flexColumns[0].musicResponsiveListItemFlexColumnRenderer.text.runs[0].navigationEndpoint = { watchEndpoint: wep };
  fakeNet((req) => (req.url.startsWith(SEARCH) ? [200, JSON.stringify(reply)] : undefined));
  const p = await load();
  const r = await p.call("search", { text: "Song", types: ["track"] });
  assert.equal(r.tracks[0].kind, "music_video");
});

test("non-track searches make no requests", async () => {
  const seen = fakeNet(() => undefined);
  const p = await load();
  const r = await p.call("search", { text: "weeknd", types: ["album", "artist"] });
  assert.deepEqual(r, { albums: [], artists: [] });
  assert.equal(seen.length, 0);
});

/**
 * A minimal YouTube Music search reply with the given rows:
 * [id, title, artist, seconds, musicVideoType ("ATV", "OMV", ... or undefined), sub-run].
 * The sub-run says what follows the first run: "album" (artist page + album page),
 * "live-album" (the same, album called "Live"), "artist" (artist page), "channel"
 * (an uploader's channel), or nothing (a plain text run, as in the old rows).
 */
function musicReply(rows) {
  const page = (type, id) => ({ navigationEndpoint: { browseEndpoint: { browseId: id, browseEndpointContextSupportedConfigs: { browseEndpointContextMusicConfig: { pageType: type } } } } });
  const row = ([id, title, artist, secs, type, side]) => {
    const first = { text: artist };
    if (side === "album" || side === "live-album" || side === "karaoke-album" || side === "artist") Object.assign(first, page("MUSIC_PAGE_TYPE_ARTIST", "UC" + id));
    if (side === "channel") Object.assign(first, page("MUSIC_PAGE_TYPE_USER_CHANNEL", "UC" + id));
    const sub = [first, { text: " • " }];
    if (side === "album" || side === "live-album" || side === "karaoke-album") sub.push({ text: { album: "The Album", "live-album": "The Album (Live)", "karaoke-album": "Karaoke: Sunny 70's" }[side], ...page("MUSIC_PAGE_TYPE_ALBUM", "MPREb_" + id) }, { text: " • " });
    else sub.push({ text: "1M views" }, { text: " • " });
    sub.push({ text: `${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, "0")}` });
    const watch = { videoId: id };
    if (type) watch.watchEndpointMusicSupportedConfigs = { watchEndpointMusicConfig: { musicVideoType: `MUSIC_VIDEO_TYPE_${type}` } };
    return {
      musicResponsiveListItemRenderer: {
        playlistItemData: { videoId: id },
        overlay: { musicItemThumbnailOverlayRenderer: { content: { musicPlayButtonRenderer: { playNavigationEndpoint: { watchEndpoint: watch } } } } },
        thumbnail: { musicThumbnailRenderer: { thumbnail: { thumbnails: [{ url: `https://i.ytimg.com/vi/${id}/sddefault.jpg`, width: 640, height: 480 }] } } },
        flexColumns: [
          { musicResponsiveListItemFlexColumnRenderer: { text: { runs: [{ text: title }] } } },
          { musicResponsiveListItemFlexColumnRenderer: { text: { runs: sub } } },
        ],
      },
    };
  };
  return JSON.stringify({
    contents: { tabbedSearchResultsRenderer: { tabs: [{ tabRenderer: { content: { sectionListRenderer: { contents: [{ musicShelfRenderer: { contents: rows.map(row) } }] } } } }] } },
  });
}

test("versions: true returns remixes, slowed, sped up, live and covers, not the original", async () => {
  const replies = {
    "Blinding Lights The Weeknd": [
      ["J7p4bzqLvCw", "Blinding Lights", "The Weeknd", 202], // the original: left out
      ["DFulMvsb6Y0", "Blinding Lights", "Loi", 147, "ATV", "album"], // a cover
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
  // The searched artist reaches the classifier here too.
  assert.deepEqual(r.tracks.map((t) => t.kind), ["remix", "live", "sped_up", "sped_up", "cover"]);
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
  assert.equal(s.headers["user-agent"], player.headers["user-agent"], "the link opens as the app that asked for it");

  // Visitor id and stream are both cached.
  assert.deepEqual(await p.call("resolveStream", { id: ID, quality: "normal" }), s);
  assert.equal(seen.length, 2);
  await p.call("resolveStream", { id: ID, quality: "low" });
  assert.equal(seen.length, 3, "new quality: one player call, visitor id reused");
});

test("the loudness YouTube gives comes with the stream", async () => {
  const reply = JSON.parse(fx("player-ok.json"));
  for (const [audioConfig, want] of [
    [{ loudnessDb: 5.5, perceptualLoudnessDb: -8.5 }, -8.5],
    [{ loudnessDb: 5.5 }, -8.5],
    [{ loudnessDb: "x" }, undefined],
    [undefined, undefined],
  ]) {
    const body = JSON.stringify({ ...reply, playerConfig: { audioConfig } });
    fakeNet((req) => (req.url === SW ? [200, fx("sw.js_data.txt")] : [200, body]));
    const p = await load();
    const s = await p.call("resolveStream", { id: ID, quality: "normal" });
    assert.equal(s.loudnessLufs, want);
  }
});

test("a refused link is replaced through another YouTube app", async () => {
  // Links about to expire are never cached, like one the core dropped because it failed.
  const soon = fx("player-ok.json").replaceAll(String(EXPIRE), String(Math.floor(Date.now() / 1000) + 600));
  const seen = fakeNet((req) => (req.url === SW ? [200, fx("sw.js_data.txt")] : req.url.startsWith(PLAYER) ? [200, soon] : [200, '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/a/234/index.m3u8",TYPE=AUDIO,GROUP-ID="234"']));
  const p = await load();
  const got = [];
  for (let i = 0; i < 4; i++) got.push(await p.call("resolveStream", { id: ID, quality: "normal" }));
  const apps = seen.filter((x) => x.url.startsWith(PLAYER)).map((x) => x.body.context.client.clientName);
  assert.deepEqual(apps, ["VISIONOS", "IOS_PRODUCER", "VISIONOS", "VISIONOS"]);
  assert.deepEqual(got.map((s) => s.format), ["m4a", "m4a", "hls", "m4a"]);
  assert.match(got[1].headers["user-agent"], /youtubeproducer/);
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
    headers: s.headers,
  });
  assert.match(s.headers["user-agent"], /Safari/);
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

test("searches are made for the country the app sends", async () => {
  const seen = fakeNet((req) => bySearch(req, {}));
  const p = await loadPlugin(PLUGIN, { log: () => {}, country: "ZA" });
  await p.call("search", songQuery);
  assert.equal(seen[0].body.context.client.gl, "ZA");
});

test("words of the song's own name don't make it another version", async () => {
  const rows = [
    ["LLLLLLLLLL1", "Long Live", "Nova", 300, "ATV", "album"],
    ["LLLLLLLLLL2", "Long Live (Live at Wembley)", "Nova", 320, "ATV", "album"],
    ["LLLLLLLLLL3", "Long Live (Some DJ Remix)", "Nova", 320, "ATV", "album"],
  ];
  fakeNet(bySide(rows, []));
  const p = await load();
  const r = await p.call("search", { title: "Long Live", artist: "Nova", types: ["track"], limit: 10 });
  assert.deepEqual(r.tracks.map((t) => t.kind), ["official_audio", "live", "remix"]);
});

test("failed searches for other versions are an error, not 'none'", async () => {
  fakeNet(() => [500, "{}"]);
  const p = await load();
  const q = { title: "Long Live", artist: "Nova", versions: true, types: ["track"] };
  await assert.rejects(p.call("search", q));
  const seen = fakeNet((req) => (req.url.startsWith(SEARCH) ? [200, musicReply([])] : undefined));
  await p.call("search", q);
  assert.equal(seen.length, 5, "the failure was not kept");
});
