// Runs every built-in plugin against the real services with light requests,
// plus offline checks of the sandbox rules.
//
//   node --experimental-vm-modules runner/test-plugins.mjs [--only name,name] [--with-youtube] [--with-examples]
//
// The YouTube page is ~2 MB and the example source pulls archive.org item
// metadata, so those two are opt-in on slow connections.

import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadPlugin } from "./loader.mjs";

const SDK = join(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const only = args.includes("--only") ? args[args.indexOf("--only") + 1].split(",") : null;
const withYoutube = args.includes("--with-youtube");
const withExamples = args.includes("--with-examples");

// "Get Lucky" (Daft Punk feat. Pharrell Williams), a well-catalogued test song.
const ISRC = "USQX91300108";

class Check {
  constructor() {
    this.failures = [];
  }
  ok(cond, msg) {
    if (!cond) this.failures.push(msg);
    return cond;
  }
}

function isTrack(t) {
  return t && typeof t.id === "string" && typeof t.title === "string" && Array.isArray(t.artists) && t.artists.every((a) => typeof a.name === "string");
}

const tests = {
  async "sandbox"(c) {
    const p = await loadPlugin(join(SDK, "runner/fixtures/sandbox-probe"), { settings: { x: "1" } });
    const g = await p.call("getTrack", "probe");
    for (const n of ["fetch", "require", "process", "setTimeout", "URL", "Buffer", "XMLHttpRequest"]) c.ok(g.globals[n] === "undefined", `sandbox exposes ${n}`);
    c.ok(g.globals.host === "object" && g.globals.JSON === "object", "sandbox misses host or JSON");
    const s = await p.call("search", { text: "x", types: ["track"] });
    c.ok(s.probe["https://example.com/"] === "blocked_domain", "fetch to an unlisted domain was not blocked");
    c.ok(s.probe["http://api.deezer.com/track/3135556"] === "blocked_domain", "plain http was not blocked");
    c.ok(s.probe["https://api.deezer.com.evil.example/"] === "blocked_domain", "look-alike domain was not blocked");
    const t0 = Date.now();
    try {
      await p.call("getLyrics", { title: "x", artist: "y" });
      c.ok(false, "hanging call was not stopped");
    } catch (e) {
      c.ok(e.code === "timeout", `hanging call failed with ${e.code} instead of timeout`);
      c.ok(Date.now() - t0 < 5000, "time limit took too long");
    }
    try {
      await p.call("resolveStream", { id: "x", quality: "normal" });
      c.ok(false, "calling a function outside provides was allowed");
    } catch (e) {
      c.ok(e.code === "unsupported", "calling a function outside provides gave the wrong error");
    }
    return "blocked: unlisted domain, http, look-alike domain; no Node globals; 3 s time limit; provides enforced";
  },

  async "caching"(c) {
    // Every provider must answer a repeated call from its cache: zero new requests.
    const calls = {
      "plugins/musicbrainz": ["search", { isrc: ISRC, types: ["track"], limit: 1 }],
      "plugins/deezer": ["search", { isrc: ISRC, types: ["track"] }],
      "plugins/itunes": ["search", { text: "daft punk get lucky", types: ["track"], limit: 1 }],
      "plugins/lrclib": ["getLyrics", { title: "Get Lucky", artist: "Daft Punk", durationMs: 369000 }],
      "plugins/spotify-import": ["importPlaylist", "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"],
    };
    const lines = [];
    for (const [dir, [fn, arg]] of Object.entries(calls)) {
      const p = await loadPlugin(join(SDK, dir));
      await p.call(fn, arg);
      const before = p.stats.requests;
      await p.call(fn, arg);
      c.ok(p.stats.requests === before, `${p.manifest.id} repeated ${fn} hit the network again`);
      c.ok(p.manifest.rateLimit, `${p.manifest.id} has no rate limit`);
      lines.push(`${p.manifest.id.replace("serene.", "")} ${before}→${p.stats.requests}`);
    }
    return `requests first→after repeat: ${lines.join(", ")}`;
  },

  async "musicbrainz"(c) {
    const p = await loadPlugin(join(SDK, "plugins/musicbrainz"));
    const byIsrc = await p.call("search", { isrc: ISRC, types: ["track"], limit: 5 });
    c.ok(byIsrc.tracks?.length > 0 && byIsrc.tracks.every(isTrack), "ISRC search returned no valid tracks");
    c.ok(byIsrc.tracks?.some((t) => /get lucky/i.test(t.title)), "ISRC search didn't find Get Lucky");
    const byText = await p.call("search", { title: "Get Lucky", artist: "Daft Punk", types: ["track", "album", "artist"], limit: 5 });
    c.ok(byText.tracks?.length > 0, "structured search found nothing");
    const artist = byText.artists?.find((a) => a.name === "Daft Punk");
    c.ok(artist?.mbid, "artist search didn't find Daft Punk");
    const rec = byIsrc.tracks?.[0];
    const full = rec ? await p.call("getTrack", rec.id) : null;
    c.ok(full?.isrc, "getTrack has no ISRC");
    const ram = await p.call("search", { album: "Random Access Memories", artist: "Daft Punk", types: ["album"], limit: 3 });
    const albumId = ram.albums?.[0]?.id;
    const album = albumId ? await p.call("getAlbum", albumId) : null;
    c.ok(album?.tracks?.length >= 10 && album.tracks.every(isTrack), "getAlbum returned too few tracks");
    const releases = artist ? await p.call("newReleases", { artists: [artist], since: "2013-01-01", limit: 5 }) : [];
    c.ok(Array.isArray(releases), "newReleases didn't return a list");
    return `ISRC → "${rec?.title}" by ${rec?.artists.map((a) => a.name).join(", ")}; credits: ${full?.credits?.length ?? 0}; album "${album?.title}" ${album?.tracks?.length} tracks, ${album?.tracks?.filter((t) => t.isrc).length} with ISRC; ${releases.length} release(s) since 2013`;
  },

  async "deezer"(c) {
    const p = await loadPlugin(join(SDK, "plugins/deezer"));
    const byIsrc = await p.call("search", { isrc: ISRC, types: ["track"] });
    const t = byIsrc.tracks?.[0];
    c.ok(isTrack(t) && t.isrc === ISRC, "ISRC lookup failed");
    const text = await p.call("search", { text: "daft punk get lucky", types: ["track", "album", "playlist"], limit: 3 });
    c.ok(text.tracks?.length && text.albums?.length, "text search is missing tracks or albums");
    const who = await p.call("search", { artist: "Daft Punk", types: ["artist"], limit: 3 });
    c.ok(who.artists?.some((a) => a.name === "Daft Punk"), "artist search didn't find Daft Punk");
    const album = t?.album?.id ? await p.call("getAlbum", t.album.id) : null;
    c.ok(album?.tracks?.length >= 10 && album.upc, "getAlbum missing tracks or UPC");
    const artist = t?.artists?.[0]?.id ? await p.call("getArtist", t.artists[0].id) : null;
    c.ok(artist?.topTracks?.length && artist?.similar?.length, "getArtist missing top tracks or similar artists");
    const rel = t ? await p.call("related", { type: "track", id: t.id, limit: 5 }) : null;
    c.ok(rel?.tracks?.length > 0, "related returned nothing");
    return `ISRC → "${t?.title}" (${t?.bpm ?? "?"} BPM, ${t?.artwork?.length} cover sizes); album UPC ${album?.upc}, ${album?.tracks?.length} tracks; ${artist?.similar?.length} similar artists; ${rel?.tracks?.length} related tracks`;
  },

  async "itunes"(c) {
    const p = await loadPlugin(join(SDK, "plugins/itunes"));
    const r = await p.call("search", { title: "Get Lucky", artist: "Daft Punk", durationMs: 369000, types: ["track", "album"], limit: 5 });
    c.ok(r.tracks?.length > 0 && r.tracks.every(isTrack), "track search returned nothing valid");
    c.ok(r.albums?.length > 0, "album search returned nothing");
    const albumId = r.tracks?.[0]?.album?.id;
    const album = albumId ? await p.call("getAlbum", albumId) : null;
    c.ok(album?.tracks?.length > 0, "getAlbum returned no tracks");
    const big = r.tracks?.[0]?.artwork?.find((a) => a.width === 1200)?.url;
    c.ok(/1200x1200bb\.jpg$/.test(big ?? ""), "artwork resize URL looks wrong");
    return `"${r.tracks?.[0]?.title}" on "${album?.title}" (${album?.tracks?.length} tracks), ${r.tracks?.[0]?.genres?.[0]}, 1200px cover`;
  },

  async "lrclib"(c) {
    const p = await loadPlugin(join(SDK, "plugins/lrclib"));
    const l = await p.call("getLyrics", { title: "Get Lucky", artist: "Daft Punk", album: "Random Access Memories", durationMs: 369000 });
    c.ok(l?.synced && /^\[\d{2}:\d{2}\.\d{2,3}\]/m.test(l.synced), "no synced LRC lyrics");
    const none = await p.call("getLyrics", { title: "zzqx nonexistent song 9481", artist: "nobody qqq" });
    c.ok(none === null, "nonexistent song should return null");
    return `${l?.synced?.split("\n").length} synced lines; unknown song → null`;
  },

  async "spotify-import"(c) {
    const p = await loadPlugin(join(SDK, "plugins/spotify-import"));
    // Today's Top Hits: public, Spotify-owned (the hardest case for the API).
    const r = await p.call("importPlaylist", "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc");
    c.ok(r.tracks?.length >= 20, "too few songs from the public page");
    c.ok(r.tracks.every((t) => t.title && t.artists.length && t.durationMs > 0), "some songs miss title, artists or length");
    try {
      await p.call("importPlaylist", "https://example.com/not-spotify");
      c.ok(false, "accepted a non-Spotify URL");
    } catch (e) {
      c.ok(e.code === "unsupported", "wrong error for a non-Spotify URL");
    }
    return `public page (no key): "${r.title}" ${r.tracks.length} songs, first "${r.tracks[0]?.title}" by ${r.tracks[0]?.artists.join(", ")}; API path untested (needs your key)`;
  },

  async "youtube-import"(c) {
    // Offline rules first: these need no network.
    const offline = await loadPlugin(join(SDK, "plugins/youtube-import"));
    for (const [url, code] of [
      ["https://www.youtube.com/playlist?list=WL", "unsupported"],
      ["https://music.youtube.com/playlist?list=LM", "unsupported"],
      ["https://www.youtube.com/watch?v=abc&list=RDabc", "unsupported"],
      ["https://www.youtube.com/playlist?list=LL", "auth"],
      ["https://www.youtube.com/watch?v=abc", "unsupported"],
    ]) {
      try {
        await offline.call("importPlaylist", url);
        c.ok(false, `${url} should fail`);
      } catch (e) {
        c.ok(e.code === code, `${url} failed with ${e.code}, expected ${code}`);
      }
    }
    if (!withYoutube) return "link rules pass; live import SKIPPED (pass --with-youtube; ~2 MB page, or set SERENE_SETTING_SERENE_YOUTUBE_IMPORT_apiKey)";
    const key = process.env.SERENE_SETTING_SERENE_YOUTUBE_IMPORT_apiKey;
    const p = await loadPlugin(join(SDK, "plugins/youtube-import"), { settings: key ? { apiKey: key } : {} });
    const r = await p.call("importPlaylist", process.env.SERENE_TEST_YT_PLAYLIST ?? "https://www.youtube.com/playlist?list=UUBR8-60-B28hp2BmDPdntcQ");
    c.ok(r.tracks?.length > 0 && r.tracks.every((t) => t.title && t.sourceId), "no songs read");
    return `${key ? "official API" : "public page"}: "${r.title}" ${r.tracks.length} items, complete=${r.complete}`;
  },

  async "example-archive-org"(c) {
    if (!withExamples) return "SKIPPED (pass --with-examples)";
    const p = await loadPlugin(join(SDK, "examples/archive-org-source"));
    const r = await p.call("search", { text: "grateful dead cornell", types: ["album"], limit: 3 });
    c.ok(r.albums?.length > 0, "no items found");
    const album = r.albums?.[0] ? await p.call("getAlbum", r.albums[0].id) : null;
    c.ok(album?.tracks?.length > 0, "item has no audio files");
    const s = album?.tracks?.[0] ? await p.call("resolveStream", { id: album.tracks[0].id, quality: "normal" }) : null;
    c.ok(/^https:\/\/archive\.org\/download\//.test(s?.url ?? ""), "no stream URL");
    return `"${album?.title}" ${album?.tracks?.length} tracks → ${s?.format} ${s?.url}`;
  },
};

let failed = 0;
for (const [name, fn] of Object.entries(tests)) {
  if (only && !only.includes(name)) continue;
  const c = new Check();
  const t0 = Date.now();
  let summary;
  try {
    summary = await fn(c);
  } catch (e) {
    c.failures.push(`threw ${e.code ? `[${e.code}] ` : ""}${e.message}`);
  }
  const ms = Date.now() - t0;
  if (c.failures.length) {
    failed++;
    console.log(`FAIL  ${name} (${ms} ms)`);
    for (const f of c.failures) console.log(`      - ${f}`);
  } else {
    console.log(`${String(summary).startsWith("SKIPPED") ? "SKIP" : "PASS"}  ${name} (${ms} ms): ${summary}`);
  }
}
process.exit(failed ? 1 : 0);
