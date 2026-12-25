/// <reference path="../../types/serene-plugin.d.ts" />
// LRCLIB lyrics provider. https://lrclib.net/docs

const API = "https://lrclib.net/api";

function qs(params) {
  return Object.entries(params)
    .filter(([, v]) => v !== undefined && v !== null && v !== "")
    .map(([k, v]) => `${k}=${encodeURIComponent(v)}`)
    .join("&");
}

async function get(path, params) {
  const url = `${API}/${path}?${qs(params)}`;
  const hit = host.cache.get(url);
  if (hit !== undefined) return hit;
  const res = await host.fetch(url, { headers: { accept: "application/json" } });
  if (res.status === 404) {
    // Lyrics get added over time, so retry misses after a day.
    host.cache.set(url, null, 24 * 3600);
    return null;
  }
  if (!res.ok) throw Object.assign(new Error(`LRCLIB HTTP ${res.status}`), { code: "bad_response" });
  const body = res.json();
  host.cache.set(url, body, 30 * 24 * 3600);
  return body;
}

function toLyrics(r) {
  if (!r) return null;
  // Some entries are marked instrumental and have words all the same.
  if (!r.syncedLyrics && !r.plainLyrics) return r.instrumental ? { instrumental: true } : null;
  return { synced: r.syncedLyrics || undefined, plain: r.plainLyrics || undefined, instrumental: false };
}

function norm(s) {
  return String(s || "")
    .toLowerCase()
    .normalize("NFKD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/\(.*?\)|\[.*?\]/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

// A synced result is only trusted when its length is within this many
// seconds of the track's; otherwise it is another version (live, edit...).
const TOLERANCE = 5;

// Synced lyrics only when the version length matches; plain text of a
// different version is still better than nothing.
function pick(r, seconds) {
  const l = toLyrics(r);
  if (!l || !seconds) return l;
  if (l.instrumental) {
    // An instrumental of another length is another version (a backing track, say).
    return r.duration && Math.abs(r.duration - seconds) <= TOLERANCE ? l : null;
  }
  if (!l.synced) return l;
  if (r.duration && Math.abs(r.duration - seconds) <= TOLERANCE) return l;
  return l.plain ? { plain: l.plain, instrumental: false } : null;
}

export async function getLyrics(query) {
  const seconds = query.durationMs ? Math.round(query.durationMs / 1000) : undefined;

  // 1. Exact signature lookup (needs duration; LRCLIB matches within +-2 s).
  if (seconds) {
    const exact = await get("get", {
      track_name: query.title,
      artist_name: query.artist,
      album_name: query.album,
      duration: seconds,
    });
    const l = pick(exact, seconds);
    if (l && (l.synced || l.instrumental)) return l;
    // Plain-only: keep as a fallback, but look for a synced version first.
    var fallback = l;
  }

  // 2. Search; prefer synced lyrics from a version of the right length.
  const rows = (await get("search", { track_name: query.title, artist_name: query.artist })) ?? [];
  const t = norm(query.title);
  const a = norm(query.artist);
  const scored = rows
    .filter((r) => norm(r.trackName) === t || norm(r.trackName).includes(t) || t.includes(norm(r.trackName)))
    .filter((r) => !a || norm(r.artistName).includes(a) || a.includes(norm(r.artistName)))
    .map((r) => {
      const close = !seconds || (r.duration && Math.abs(r.duration - seconds) <= TOLERANCE);
      let s = 0;
      if (r.syncedLyrics && close) s += 100;
      if (r.plainLyrics || r.syncedLyrics) s += 10;
      if (norm(r.trackName) === t) s += 5;
      if (seconds && r.duration) s -= Math.min(Math.abs(r.duration - seconds), 30);
      if (query.album && norm(r.albumName) === norm(query.album)) s += 2;
      return { r, s };
    })
    .sort((x, y) => y.s - x.s);
  // Words before "instrumental": one wrong entry must not hide them.
  const found = scored.map(({ r }) => pick(r, seconds)).filter(Boolean);
  return found.find((l) => l.synced) ?? fallback ?? found.find((l) => l.plain) ?? found[0] ?? null;
}
