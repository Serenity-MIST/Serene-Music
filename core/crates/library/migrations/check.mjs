// Applies every migration to a fresh in-memory SQLite (Node's built-in
// node:sqlite, no packages) and exercises the schema the way the core will.
// Plan step A4's "done when": like a song, make a playlist and folder, and
// search the library offline.
//
//   node core/crates/library/migrations/check.mjs

import { DatabaseSync } from "node:sqlite";
import { readdirSync, readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const dir = dirname(fileURLToPath(import.meta.url));
const db = new DatabaseSync(":memory:");
db.exec("PRAGMA foreign_keys = ON;");

let failures = 0;
const ok = (cond, msg) => {
  console.log(`${cond ? "ok  " : "FAIL"}  ${msg}`);
  if (!cond) failures++;
};
const rejects = (sql, msg, params = []) => {
  try {
    db.prepare(sql).run(...params);
    ok(false, `${msg} (was accepted)`);
  } catch (e) {
    ok(true, `${msg} → ${e.message.split("\n")[0]}`);
  }
};

// 1. Apply migrations in order, like the crate: one transaction each, user_version = number.
const files = readdirSync(dir).filter((f) => /^\d{4}_.+\.sql$/.test(f)).sort();
for (const f of files) {
  const n = Number(f.slice(0, 4));
  db.exec("BEGIN");
  db.exec(readFileSync(join(dir, f), "utf8"));
  db.exec(`PRAGMA user_version = ${n}`);
  db.exec("COMMIT");
}
const version = db.prepare("PRAGMA user_version").get().user_version;
ok(version === Number(files.at(-1).slice(0, 4)), `applied ${files.length} migration(s), user_version = ${version}`);
console.log(`      SQLite ${db.prepare("select sqlite_version() v").get().v} via node:sqlite (Node ${process.version})`);

const tables = db.prepare("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE '%fts%' AND name NOT LIKE 'sqlite_%' ORDER BY name").all().map((r) => r.name);
const required = ["tracks", "albums", "artists", "provider_links", "overrides", "stream_picks", "likes", "saved_albums", "followed_artists", "hidden", "playlists", "playlist_items", "folders", "play_events", "playback_state", "devices", "pins", "repos", "plugins", "plugin_settings", "settings", "device_settings", "downloads", "download_rules", "sync_outbox"];
const missing = required.filter((t) => !tables.includes(t));
ok(missing.length === 0, `every PLAN.md table exists${missing.length ? ` (missing: ${missing.join(", ")})` : ""}; ${tables.length} tables in all`);

// 2. Catalog data.
const now = Date.now();
const dev = "device-pc";
const ins = (sql, ...p) => db.prepare(sql).run(...p);
ins("INSERT INTO artists (id, name, created_at, updated_at, updated_by) VALUES (?,?,?,?,?)", "ar1", "Daft Punk", now, now, dev);
ins("INSERT INTO artists (id, name, created_at, updated_at, updated_by) VALUES (?,?,?,?,?)", "ar2", "Beyoncé", now, now, dev);
ins("INSERT INTO albums (id, title, artist_display, album_type, upc, created_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?,?)", "al1", "Random Access Memories", "Daft Punk", "album", "886443927087", now, now, dev);
ins("INSERT INTO album_artists (album_id, position, artist_id) VALUES (?,?,?)", "al1", 0, "ar1");
ins("INSERT INTO tracks (id, title, artist_display, album_id, album_display, duration_ms, isrc, created_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?,?,?,?)", "t1", "Get Lucky", "Daft Punk, Pharrell Williams", "al1", "Random Access Memories", 369000, "USQX91300108", now, now, dev);
ins("INSERT INTO tracks (id, title, artist_display, duration_ms, created_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?)", "t2", "Halo", "Beyoncé", 261000, now, now, dev);
ins("INSERT INTO tracks (id, title, artist_display, duration_ms, created_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?)", "t3", "Instant Crush", "Daft Punk, Julian Casablancas", 337000, now, now, dev);
ins("INSERT INTO track_artists (track_id, position, artist_id, role) VALUES (?,?,?,?)", "t1", 0, "ar1", "main");
ins("INSERT INTO provider_links (entity_type, plugin_id, provider_ref, entity_id, match_method, updated_at, updated_by) VALUES ('track','serene.deezer','67238735','t1','isrc',?,?)", now, dev);
ok(true, "inserted artists, album, tracks, track artists, provider link");

// 3. Plan A4: like a song, make a folder and a playlist.
ins("INSERT INTO likes (track_id, liked_at, updated_at, updated_by) VALUES (?,?,?,?)", "t1", now, now, dev);
ins("INSERT INTO folders (id, name, position, created_at, updated_at, updated_by) VALUES (?,?,?,?,?,?)", "f1", "Moods", "a0", now, now, dev);
ins("INSERT INTO playlists (id, folder_id, name, description, position, created_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?,?)", "p1", "f1", "Late night drive", "Slow funk for empty roads", "a0", now, now, dev);
ins("INSERT INTO playlist_items (id, playlist_id, track_id, position, added_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?)", "pi1", "p1", "t1", "a0", now, now, dev);
ins("INSERT INTO playlist_items (id, playlist_id, track_id, position, added_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?)", "pi2", "p1", "t3", "a1", now, now, dev);
ins("INSERT INTO playlist_items (id, playlist_id, track_id, position, added_at, updated_at, updated_by) VALUES (?,?,?,?,?,?,?)", "pi3", "p1", "t2", "a0V", now, now, dev); // between a0 and a1
const order = db.prepare("SELECT t.title FROM playlist_items i JOIN tracks t ON t.id = i.track_id WHERE i.playlist_id = 'p1' AND i.deleted = 0 ORDER BY i.position").all().map((r) => r.title);
ok(order.join("|") === "Get Lucky|Halo|Instant Crush", `fractional positions order the playlist: ${order.join(", ")}`);
ok(db.prepare("SELECT count(*) n FROM likes WHERE deleted = 0").get().n === 1, "liked one song");

// 4. Offline search.
const search = (table, q) => db.prepare(`SELECT rowid FROM ${table} WHERE ${table} MATCH ? ORDER BY rank`).all(q).length;
ok(search("tracks_fts", "lucky") === 1, "search 'lucky' finds the track");
ok(search("tracks_fts", "luc*") === 1, "prefix search 'luc*' (search as you type)");
ok(search("tracks_fts", "beyonce") === 1, "'beyonce' finds 'Beyoncé' (diacritics ignored)");
ok(search("tracks_fts", "daft") === 2, "artist name searches across tracks");
ok(search("tracks_fts", "album_display:random") === 1, "column search by album");
ok(search("albums_fts", "memories") === 1, "album search");
ok(search("artists_fts", "punk") === 1, "artist search");
ok(search("playlists_fts", "drive") === 1 && search("playlists_fts", "roads") === 1, "playlist search by name and description");

// FTS stays in step with edits and deletes.
ins("UPDATE tracks SET title = 'Get Lucky (Radio Edit)' WHERE id = 't1'");
ok(search("tracks_fts", "edit") === 1 && search("tracks_fts", "lucky") === 1, "title edit is searchable (update trigger)");
ins("UPDATE tracks SET duration_ms = 248000 WHERE id = 't1'");
ok(search("tracks_fts", "lucky") === 1, "non-text update leaves the index alone");
ins("INSERT INTO tracks (id, title, artist_display, created_at, updated_at, updated_by) VALUES ('tx','Temporary Song','Nobody',?,?,?)", now, now, dev);
ins("DELETE FROM tracks WHERE id = 'tx'");
ok(search("tracks_fts", "temporary") === 0, "hard delete removes from the index (delete trigger)");
db.exec("INSERT INTO tracks_fts(tracks_fts) VALUES('integrity-check')");
ok(true, "FTS integrity-check passes");

// 5. Sync columns: tombstones and last-write-wins.
const lww = db.prepare(
  "UPDATE likes SET deleted = ?, updated_at = ?, updated_by = ? WHERE track_id = ? AND (updated_at < ? OR (updated_at = ? AND updated_by < ?))",
);
let r = lww.run(1, now + 10, "device-phone", "t1", now + 10, now + 10, "device-phone");
ok(r.changes === 1, "newer unlike from the phone wins (tombstone set)");
r = lww.run(0, now + 5, "device-pc", "t1", now + 5, now + 5, "device-pc");
ok(r.changes === 0, "older re-like from the PC loses");
ok(db.prepare("SELECT deleted FROM likes WHERE track_id = 't1'").get().deleted === 1, "the tombstone survives, so the like doesn't come back");

ins("INSERT INTO sync_outbox (table_name, row_key_json, op, payload_json, created_at) VALUES ('likes', '{\"track_id\":\"t1\"}', 'upsert', '{}', ?)", now);
ok(db.prepare("SELECT seq FROM sync_outbox").get().seq === 1, "outbox entry queued");

// 6. Play events, stats-style queries, private session.
const pe = db.prepare("INSERT INTO play_events (id, track_id, device_id, started_at, seconds_played, private, tz_offset_min) VALUES (?,?,?,?,?,?,?)");
pe.run("e1", "t1", "device-pc", now - 3600_000, 240, 0, 120);
pe.run("e2", "t1", "device-phone", now - 1800_000, 200, 0, 120);
pe.run("e3", "t2", "device-phone", now - 600_000, 180, 1, 120);
const total = db.prepare("SELECT device_id, sum(seconds_played) s FROM play_events WHERE private = 0 GROUP BY device_id ORDER BY device_id").all();
ok(total.length === 2 && total[0].s === 240 && total[1].s === 200, `per-device totals exclude private plays: ${total.map((t) => `${t.device_id}=${t.s}s`).join(", ")}`);
const heat = db.prepare("SELECT strftime('%w', (started_at/1000) + tz_offset_min*60, 'unixepoch') dow, strftime('%H', (started_at/1000) + tz_offset_min*60, 'unixepoch') hr, count(*) n FROM play_events WHERE private = 0 GROUP BY dow, hr").all();
ok(heat.length >= 1, "heatmap query (day x hour, local time) runs");

// 7. Constraints reject bad data.
rejects("INSERT INTO tracks (id, title, artist_display, isrc, created_at, updated_at, updated_by) VALUES ('t9','x','y','usqx91300108',1,1,'d')", "lower-case ISRC rejected");
rejects("INSERT INTO likes (track_id, liked_at, updated_at, updated_by) VALUES ('nope',1,1,'d')", "like of an unknown track rejected (foreign key)");
rejects("UPDATE download_rules SET recent_days = 10", "recent_days must be 7, 14 or 30");
rejects("INSERT INTO download_rules (id) VALUES (2)", "only one download_rules row");
rejects("INSERT INTO downloads (track_id, origin, status, requested_at) VALUES ('t2','smart','queued',1)", "smart download needs a reason");
rejects("INSERT INTO playback_state (id, updated_at, updated_by) VALUES ('other',1,'d')", "only one playback_state row");
rejects("INSERT INTO folders (id, parent_id, name, position, created_at, updated_at, updated_by) VALUES ('f2','f2','loop','a',1,1,'d')", "folder can't be its own parent");
rejects("INSERT INTO tracks (id, title, artist_display, created_at, updated_at, updated_by) VALUES ('t8', x'00ff', 'y', 1, 1, 'd')", "STRICT table rejects binary data as a title");
rejects("INSERT INTO tracks (id, title, artist_display, created_at, updated_at, updated_by) VALUES ('t8', 'x', 'y', 'yesterday', 1, 'd')", "STRICT table rejects text as a timestamp");
rejects("INSERT INTO plugin_files (plugin_id, path, sha256, size) VALUES ('p','plugin.js','abc',1)", "plugin file hash must be 64 hex chars");

// 8. Defaults.
const prio = JSON.parse(db.prepare("SELECT value_json FROM settings WHERE key = 'catalog.provider_priority'").get().value_json);
ok(prio[0] === "serene.musicbrainz" && prio.at(-1) === "serene.ytmusic", `provider priority: ${prio.map((p) => p.replace("serene.", "")).join(" > ")}`);
ok(db.prepare("SELECT recent_days, network FROM download_rules").get().recent_days === 14, "download rules default row (14 days, Wi-Fi only)");

console.log(failures ? `\n${failures} check(s) failed` : "\nall checks passed");
process.exit(failures ? 1 : 0);
