// Offline tests for the playlist importers: the network is a small fake.
//
//   node --experimental-vm-modules --no-warnings --test test/importers.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin } from "../runner/loader.mjs";

const PLUGINS = join(dirname(fileURLToPath(import.meta.url)), "..", "plugins");
const net = (route) => {
  globalThis.fetch = async (url) => {
    const body = route(new URL(String(url)));
    return new Response(typeof body === "string" ? body : JSON.stringify(body), { status: 200 });
  };
};

/** Import one playlist of [title, channel] rows through the API. */
async function youtube(rows, { pages = 1, list = "PLx" } = {}) {
  net((u) => {
    const what = u.pathname.split("/").pop();
    if (what === "playlists") return { items: [{ snippet: { title: "P" } }] };
    if (what === "videos") return { items: [] };
    const n = Number(u.searchParams.get("pageToken") || 0);
    return {
      items: rows.map(([title, ch], i) => ({ snippet: { title, videoOwnerChannelTitle: ch }, contentDetails: { videoId: `v${n}_${i}` } })),
      nextPageToken: n + 1 < pages ? String(n + 1) : undefined,
    };
  });
  const p = await loadPlugin(join(PLUGINS, "youtube-import"), { settings: { apiKey: "k" }, log: () => {} });
  return p.call("importPlaylist", `https://music.youtube.com/playlist?list=${list}`);
}

test("titles and names stay whole", async () => {
  const want = [
    ["Lift Me Up", "Rihanna - Topic", "Lift Me Up", ["Rihanna"]],
    ["Left Behind", "A - Topic", "Left Behind", ["A"]],
    ["Lil Nas X - Montero (Official Video)", "LilNasXVEVO", "Montero", ["Lil Nas X"]],
    ["Lil Nas X - Montero", "Some Channel", "Montero", ["Lil Nas X"]],
    ["Tyler, The Creator - EARFQUAKE", "Fan", "EARFQUAKE", ["Tyler, The Creator"]],
    ["Earth, Wind & Fire - September (Official HD Video)", "Earth, Wind & Fire", "September", ["Earth, Wind & Fire"]],
    ["A x B - Song ft. C & D", "Label", "Song", ["A", "B", "C", "D"]],
    ["Song (feat. C)", "A - Topic", "Song", ["A", "C"]],
    ["Symphony (Clean Bandit Remix)", "Z - Topic", "Symphony (Clean Bandit Remix)", ["Z"]],
  ];
  const r = await youtube(want);
  assert.deepEqual(r.tracks.map((t) => [t.title, [...t.artists]]), want.map((w) => [w[2], w[3]]));
  assert.equal(r.complete, true);
});

test("YouTube Music's own playlists are read, mixes are not", async () => {
  assert.equal((await youtube([["T", "A - Topic"]], { list: "RDCLAK5uy_abc" })).tracks.length, 1);
  await assert.rejects(youtube([["T", "A"]], { list: "RDMMabc" }), { code: "unsupported" });
});

test("a list longer than is read says so", async () => {
  const r = await youtube([["T", "A - Topic"]], { pages: 500 });
  assert.equal(r.complete, false);
  assert.match(r.warnings.join(), /has more/);
});

test("Spotify's page of 100 with a podcast in it is not the whole playlist", async () => {
  const trackList = Array.from({ length: 100 }, (_, i) => ({ title: `T${i}`, subtitle: "A", uri: `spotify:track:${i}`, entityType: i === 3 ? "episode" : "track" }));
  const data = { props: { pageProps: { state: { data: { entity: { name: "P", trackList } } } } } };
  net(() => `<script id="__NEXT_DATA__" type="application/json">${JSON.stringify(data)}</script>`);
  const p = await loadPlugin(join(PLUGINS, "spotify-import"), { log: () => {} });
  const r = await p.call("importPlaylist", "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M");
  assert.equal(r.tracks.length, 99);
  assert.equal(r.complete, false);
});
