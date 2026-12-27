/**
 * Serene plugin SDK, version 1.
 *
 * A plugin is an ES module (`plugin.js`) run inside the Serene core's QuickJS
 * sandbox. It exports the functions listed in its manifest's `provides`.
 * Every function may be async. The core calls them with plain JSON-like
 * values and expects plain JSON-like values back: no classes, Maps, Dates or
 * functions in results.
 *
 * The sandbox has the standard ECMAScript built-ins (JSON, Math, Promise,
 * RegExp, encodeURIComponent, ...) and the `host` global below. It does NOT
 * have fetch, URL, URLSearchParams, TextEncoder, atob/btoa, setTimeout,
 * require, process or any file access. Use `host.*` instead.
 *
 * Usage in an editor: add `/// <reference path="../../types/serene-plugin.d.ts" />`
 * at the top of plugin.js, or point jsconfig.json at this file.
 */

// ---------------------------------------------------------------------------
// Host API (provided by the core)
// ---------------------------------------------------------------------------

declare global {
  /** The only way out of the sandbox. */
  const host: Host;
}

export interface Host {
  /**
   * HTTPS request. Only hosts in the manifest's `domains` are allowed, and
   * every redirect hop is checked against the same list. Requests share the
   * plugin's `rateLimit`. The core sets the User-Agent unless you set one.
   * Throttled responses (429, 503) are retried by the host up to twice,
   * honouring Retry-After (capped at 5 s); you only see them if that fails.
   * Never rejects for HTTP error statuses; check `ok` / `status`.
   * Rejects with a HostError for blocked domains, timeouts and network failure.
   */
  fetch(url: string, init?: FetchInit): Promise<FetchResponse>;

  /** Values of the manifest's settings, as the user set them. Read-only. */
  readonly settings: Readonly<Record<string, string | number | boolean | undefined>>;

  /**
   * Per-plugin key/value cache, kept on disk by the core. Values must be JSON.
   * May be cleared at any time. Every provider should cache its API responses
   * here (keyed by URL) so repeat lookups don't hit the service again.
   */
  readonly cache: {
    get<T = unknown>(key: string): T | undefined;
    /** ttlSeconds: how long to keep it. Default 3600. */
    set(key: string, value: unknown, ttlSeconds?: number): void;
    delete(key: string): void;
  };

  /**
   * Present only when the manifest declares `oauth`. The core runs the
   * service's official sign-in (browser, PKCE) and refreshes tokens; the
   * plugin only ever sees a short-lived access token.
   */
  readonly auth?: {
    /** true if the user has signed in on this device. */
    isSignedIn(): boolean;
    /** A valid access token, refreshed if needed, or null when not signed in. */
    getAccessToken(): Promise<string | null>;
  };

  /** Goes to the plugin's log, viewable on its page in Sources. */
  log(level: "debug" | "info" | "warn" | "error", message: string, data?: unknown): void;

  readonly util: {
    /** UTF-8 string to base64. */
    base64Encode(text: string): string;
    /** base64 to UTF-8 string. */
    base64Decode(base64: string): string;
    /** Decode HTML entities (&amp; &#39; &quot; ...). */
    htmlDecode(text: string): string;
  };

  /** Information about the running core. */
  readonly env: {
    sdk: 1;
    coreVersion: string;
    platform: "windows" | "android" | "cli";
    /** User's region, ISO 3166-1 alpha-2, e.g. "ZA". Useful for store-front APIs. */
    country: string;
    /** BCP 47, e.g. "en-ZA". */
    locale: string;
  };
}

export interface FetchInit {
  method?: "GET" | "POST" | "PUT" | "DELETE" | "HEAD" | "PATCH";
  /** Header names are case-insensitive. */
  headers?: Record<string, string>;
  /** Request body, sent as-is. Use JSON.stringify for JSON bodies. */
  body?: string;
  /** Per-request timeout. Default 10000, never longer than the call's own time limit. */
  timeoutMs?: number;
}

export interface FetchResponse {
  status: number;
  /** status in 200..299 */
  ok: boolean;
  /** Final URL after redirects. */
  url: string;
  /** Lower-cased header names. */
  headers: Record<string, string>;
  /** Response body decoded as text (UTF-8 unless the content-type says otherwise). */
  text: string;
  /** JSON.parse(text). Throws if the body isn't JSON. */
  json<T = any>(): T;
}

/**
 * Thrown by the host. Plugins can throw it too (or any Error); the core logs
 * it and counts it against the plugin's health.
 * code: "blocked_domain" | "timeout" | "network" | "rate_limited" | "not_found" | "auth" | "unsupported" | "bad_response"
 */
export interface HostError extends Error {
  code: string;
}

// ---------------------------------------------------------------------------
// Shared data types
// ---------------------------------------------------------------------------

/** IDs that are the same across services. The catalog matches on these first. */
export interface ExternalIds {
  /** International Standard Recording Code, upper-case, no dashes: "USUM71703861". */
  isrc?: string;
  /** MusicBrainz ID (recording, release-group, release or artist depending on the object). */
  mbid?: string;
  /** Album barcode (UPC/EAN). */
  upc?: string;
}

export interface Artwork {
  url: string;
  width?: number;
  height?: number;
}

/** A lightweight reference to an artist inside another object. */
export interface ArtistRef {
  /** This plugin's id for the artist, if it has one. */
  id?: string;
  name: string;
  mbid?: string;
}

export interface AlbumRef {
  id?: string;
  title: string;
  mbid?: string;
  upc?: string;
  artwork?: Artwork[];
}

export type CreditRole =
  | "composer"
  | "lyricist"
  | "writer"
  | "producer"
  | "performer"
  | "featured"
  | "engineer"
  | "mixer"
  | "arranger"
  | (string & {});

export interface Credit {
  name: string;
  role: CreditRole;
  /** e.g. "guitar" for performers. */
  detail?: string;
  mbid?: string;
}

export interface Track extends ExternalIds {
  /** This plugin's id for the track. Opaque to the core; passed back to getTrack/resolveStream/related. */
  id: string;
  title: string;
  /** In credited order. The first one is the main artist. */
  artists: ArtistRef[];
  album?: AlbumRef;
  durationMs?: number;
  trackNumber?: number;
  discNumber?: number;
  explicit?: boolean;
  /** "YYYY", "YYYY-MM" or "YYYY-MM-DD". */
  releaseDate?: string;
  genres?: string[];
  credits?: Credit[];
  bpm?: number;
  /** How much the world plays it, 0 to 100, when the service says. */
  popularity?: number;
  artwork?: Artwork[];
  /** Public web page for the track on the service, if any. */
  url?: string;
}

export type AlbumType = "album" | "single" | "ep" | "compilation" | "live" | "soundtrack" | "other";

export interface Album extends ExternalIds {
  id: string;
  title: string;
  artists: ArtistRef[];
  type?: AlbumType;
  releaseDate?: string;
  trackCount?: number;
  label?: string;
  genres?: string[];
  artwork?: Artwork[];
  /** Filled by getAlbum; usually absent in search results. */
  tracks?: Track[];
  url?: string;
}

export interface Artist {
  id: string;
  name: string;
  mbid?: string;
  artwork?: Artwork[];
  genres?: string[];
  /** Short biography, plain text. */
  bio?: string;
  /** Filled by getArtist when available. */
  topTracks?: Track[];
  albums?: Album[];
  similar?: ArtistRef[];
  url?: string;
}

export interface Playlist {
  id: string;
  title: string;
  description?: string;
  owner?: string;
  artwork?: Artwork[];
  trackCount?: number;
  /** Filled by getPlaylist. */
  tracks?: Track[];
  url?: string;
}

// ---------------------------------------------------------------------------
// Function signatures
// ---------------------------------------------------------------------------

export type SearchType = "track" | "album" | "artist" | "playlist";

/**
 * What to search for. The core sends either free text (the user's search box)
 * or structured fields (catalog matching). Use whatever your service supports
 * best; ignore fields you can't use.
 */
export interface SearchQuery {
  text?: string;
  title?: string;
  artist?: string;
  album?: string;
  durationMs?: number;
  /** When set, return the exact recording(s) with this ISRC if the service can look them up. */
  isrc?: string;
  /** Types the core wants. Return only these. */
  types: SearchType[];
  /** Per type. Default 20. */
  limit?: number;
  offset?: number;
  /** Look through ordinary uploads by anyone too: the normal search found nothing good. */
  uploads?: boolean;
}

export interface SearchResults {
  tracks?: Track[];
  albums?: Album[];
  artists?: Artist[];
  playlists?: Playlist[];
}

export interface RelatedQuery {
  type: "track" | "artist" | "album";
  /** This plugin's id for the seed. */
  id: string;
  /** Hints, so plugins can relate items from other providers too. */
  title?: string;
  artist?: string;
  limit?: number;
}

export interface RelatedResults {
  tracks?: Track[];
  artists?: ArtistRef[];
}

export type StreamQuality = "low" | "normal" | "high" | "lossless";

export interface StreamRequest {
  /** This plugin's track id, from its own search results. */
  id: string;
  quality: StreamQuality;
}

export interface Stream {
  url: string;
  /** Container/codec as served. "hls" and "dash" for manifests. */
  format: "mp3" | "aac" | "m4a" | "opus" | "ogg" | "flac" | "wav" | "webm" | "hls" | "dash";
  bitrateKbps?: number;
  sampleRateHz?: number;
  /** Unix time in ms when the URL stops working. The core calls resolveStream again shortly before. */
  expiresAt?: number;
  /** Headers the player must send with the request (e.g. Referer). */
  headers?: Record<string, string>;
  /** Loudness for normalisation, if the source knows it. */
  loudnessLufs?: number;
}

export interface LyricsQuery {
  title: string;
  artist: string;
  album?: string;
  durationMs?: number;
  isrc?: string;
}

export interface Lyrics {
  /** LRC text with [mm:ss.xx] timestamps, if available. */
  synced?: string;
  /** Plain text, if available. */
  plain?: string;
  instrumental?: boolean;
  /** BCP 47, if known. */
  language?: string;
}

export interface NewReleasesQuery {
  /** Artists the user follows. Use the ids/mbids you understand. */
  artists?: ArtistRef[];
  /** ISO date; return releases on or after it. */
  since: string;
  limit?: number;
}

/** One song from a playlist on another service, before matching. */
export interface ImportedTrack extends ExternalIds {
  /** 0-based position in the source playlist. */
  position: number;
  /** Best-effort clean title (e.g. "Song" not "Artist - Song (Official Video)"). */
  title: string;
  artists: string[];
  album?: string;
  durationMs?: number;
  /** Title exactly as the service shows it, when cleaned. Helps the not-found report. */
  rawTitle?: string;
  /** The item's id/URL on the source service. */
  sourceId?: string;
  sourceUrl?: string;
}

export interface ImportedPlaylist {
  title: string;
  description?: string;
  owner?: string;
  artwork?: Artwork[];
  sourceUrl: string;
  tracks: ImportedTrack[];
  /** false when the plugin could only read part of the playlist. */
  complete: boolean;
  /** Shown in the import report, e.g. "Read the first 100 of 340 songs; add an API key for the rest". */
  warnings?: string[];
}

/** The shape of a plugin module. Export only what the manifest lists in `provides`. */
export interface SerenePlugin {
  search?(query: SearchQuery): Promise<SearchResults> | SearchResults;
  getTrack?(id: string): Promise<Track | null> | Track | null;
  getAlbum?(id: string): Promise<Album | null> | Album | null;
  getArtist?(id: string): Promise<Artist | null> | Artist | null;
  getPlaylist?(id: string): Promise<Playlist | null> | Playlist | null;
  related?(query: RelatedQuery): Promise<RelatedResults> | RelatedResults;
  resolveStream?(request: StreamRequest): Promise<Stream | null> | Stream | null;
  getLyrics?(query: LyricsQuery): Promise<Lyrics | null> | Lyrics | null;
  newReleases?(query: NewReleasesQuery): Promise<Album[]> | Album[];
  importPlaylist?(url: string): Promise<ImportedPlaylist> | ImportedPlaylist;
}

export {};
