// Node stand-in for the host API the Rust core will give plugins.
// It enforces the same rules: HTTPS only, manifest domain allow-list (checked
// on every redirect hop), per-plugin rate limit, per-request timeout.

export const USER_AGENT = "SereneMusic/0.1";

export class HostError extends Error {
  constructor(code, message) {
    super(message);
    this.name = "HostError";
    this.code = code;
  }
}

/** true if `hostname` is allowed by the manifest `domains` list. */
export function domainAllowed(hostname, domains) {
  const h = hostname.toLowerCase();
  return domains.some((d) => {
    if (d.startsWith("*.")) {
      const suffix = d.slice(1); // ".example.com"
      return h.endsWith(suffix) && h.length > suffix.length;
    }
    return h === d;
  });
}

// One limiter per plugin id for the whole process, like the core: loading a
// plugin twice must not double its allowance.
const limiters = new Map();
function limiterFor(manifest) {
  if (!limiters.has(manifest.id)) limiters.set(manifest.id, makeRateLimiter(manifest.rateLimit));
  return limiters.get(manifest.id);
}

function makeRateLimiter(rateLimit) {
  if (!rateLimit) return async () => {};
  const windowMs = rateLimit.perSeconds * 1000;
  const stamps = [];
  let chain = Promise.resolve();
  return () => {
    // Serialise waiters so the window is respected under concurrency.
    chain = chain.then(async () => {
      for (;;) {
        const now = Date.now();
        while (stamps.length && now - stamps[0] >= windowMs) stamps.shift();
        if (stamps.length < rateLimit.requests) {
          stamps.push(now);
          return;
        }
        await new Promise((r) => setTimeout(r, windowMs - (now - stamps[0]) + 5));
      }
    });
    return chain;
  };
}

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };
function htmlDecode(s) {
  return String(s).replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e) => {
    if (e[0] === "#") {
      const cp = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      return Number.isFinite(cp) ? String.fromCodePoint(cp) : m;
    }
    return ENTITIES[e.toLowerCase()] ?? m;
  });
}

/**
 * @param {object} manifest  parsed manifest.json
 * @param {object} opts      { settings, log, stats, country, locale }
 */
export function createHost(manifest, opts = {}) {
  const domains = manifest.domains ?? [];
  const limiter = limiterFor(manifest);
  const cache = new Map();
  const stats = opts.stats ?? { requests: 0, blocked: 0 };
  const log = opts.log ?? ((level, msg, data) => {
    if (level !== "debug") console.error(`  [${manifest.id}] ${level}: ${msg}`, data ?? "");
  });

  async function hostFetch(url, init = {}) {
    let current = String(url);
    const method = (init.method ?? "GET").toUpperCase();
    const headers = { "user-agent": USER_AGENT, accept: "*/*" };
    for (const [k, v] of Object.entries(init.headers ?? {})) headers[k.toLowerCase()] = String(v);
    const timeoutMs = Math.min(init.timeoutMs ?? 10000, 30000);
    let retries;

    for (let hop = 0; hop < 6; hop++) {
      let u;
      try {
        u = new URL(current);
      } catch {
        throw new HostError("bad_request", `Not a valid URL: ${current}`);
      }
      if (u.protocol !== "https:") {
        stats.blocked++;
        throw new HostError("blocked_domain", `Only https is allowed: ${current}`);
      }
      if (!domainAllowed(u.hostname, domains)) {
        stats.blocked++;
        throw new HostError("blocked_domain", `${u.hostname} is not in this plugin's domains`);
      }
      await limiter();
      stats.requests++;
      let res;
      try {
        res = await fetch(current, {
          method: hop === 0 ? method : method === "POST" ? "GET" : method,
          headers,
          body: hop === 0 ? init.body : undefined,
          redirect: "manual",
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch (e) {
        if (e.name === "TimeoutError") throw new HostError("timeout", `Request timed out after ${timeoutMs} ms: ${u.hostname}`);
        throw new HostError("network", `${e.message}: ${u.hostname}`);
      }
      if ([301, 302, 303, 307, 308].includes(res.status) && res.headers.get("location")) {
        current = new URL(res.headers.get("location"), current).toString();
        continue;
      }
      // Throttled: wait (Retry-After, capped) and retry the same hop, at most twice.
      if ((res.status === 429 || res.status === 503) && (retries = (retries ?? 0) + 1) <= 2) {
        const ra = Number(res.headers.get("retry-after"));
        const wait = Math.min(Number.isFinite(ra) && ra > 0 ? ra * 1000 : 1500 * retries, 5000);
        await res.body?.cancel();
        await new Promise((r) => setTimeout(r, wait));
        hop--;
        continue;
      }
      const text = await res.text();
      const hdrs = {};
      res.headers.forEach((v, k) => (hdrs[k] = v));
      return {
        status: res.status,
        ok: res.ok,
        url: current,
        headers: hdrs,
        text,
        json() {
          return JSON.parse(text);
        },
      };
    }
    throw new HostError("network", "Too many redirects");
  }

  const settings = {};
  for (const s of manifest.settings ?? []) if (s.default !== undefined) settings[s.key] = s.default;
  Object.assign(settings, opts.settings ?? {});

  // The core runs the real OAuth flow. Here a token can be passed in for testing
  // (opts.accessToken), e.g. one from Google's OAuth Playground.
  const auth = manifest.oauth
    ? {
        isSignedIn: () => Boolean(opts.accessToken),
        getAccessToken: async () => opts.accessToken ?? null,
      }
    : undefined;

  return {
    fetch: hostFetch,
    auth,
    settings: Object.freeze(settings),
    cache: {
      get(key) {
        const e = cache.get(key);
        if (!e) return undefined;
        if (Date.now() > e.exp) {
          cache.delete(key);
          return undefined;
        }
        return structuredClone(e.value);
      },
      set(key, value, ttlSeconds = 3600) {
        cache.set(key, { value: structuredClone(value), exp: Date.now() + ttlSeconds * 1000 });
      },
      delete(key) {
        cache.delete(key);
      },
    },
    log,
    util: {
      base64Encode: (t) => Buffer.from(String(t), "utf8").toString("base64"),
      base64Decode: (b) => Buffer.from(String(b), "base64").toString("utf8"),
      htmlDecode,
    },
    env: Object.freeze({
      sdk: 1,
      coreVersion: "0.0.0-node-runner",
      platform: "cli",
      country: opts.country ?? "US",
      locale: opts.locale ?? "en-US",
    }),
  };
}
