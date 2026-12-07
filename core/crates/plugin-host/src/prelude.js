(function (n) {
  "use strict";
  const parse = JSON.parse;
  const stringify = JSON.stringify;
  const str = String;

  class HostError extends Error {
    constructor(code, message) {
      super(message);
      this.name = "HostError";
      this.code = code;
    }
  }

  let settings = Object.freeze({});
  let lastSettings = null;
  let ns = null;

  function setSettings(json) {
    if (json !== lastSettings) {
      lastSettings = json;
      settings = Object.freeze(parse(json));
    }
  }

  async function hostFetch(url, init) {
    const raw = await n.fetch(str(url), stringify(init === undefined || init === null ? {} : init) || "{}");
    const r = parse(raw);
    if (r.error) throw new HostError(r.error.code, r.error.message);
    const text = r.text;
    return {
      status: r.status,
      ok: r.ok,
      url: r.url,
      headers: r.headers,
      text,
      json() {
        return parse(text);
      },
    };
  }

  const cache = Object.freeze({
    get(key) {
      const r = n.cacheGet(str(key));
      return r === undefined ? undefined : parse(r);
    },
    set(key, value, ttlSeconds) {
      const j = stringify(value);
      if (j === undefined) {
        n.cacheDelete(str(key));
        return;
      }
      const ttl = Number(ttlSeconds);
      n.cacheSet(str(key), j, Number.isFinite(ttl) && ttl > 0 ? Math.floor(ttl) : 3600);
    },
    delete(key) {
      n.cacheDelete(str(key));
    },
  });

  function log(level, message, data) {
    let d;
    if (data !== undefined) {
      try {
        d = stringify(data);
      } catch (e) {
        d = stringify(str(data));
      }
    }
    n.log(str(level), str(message), d);
  }

  const util = Object.freeze({
    base64Encode: (t) => n.b64e(str(t)),
    base64Decode: (b) => n.b64d(str(b)),
    htmlDecode: (t) => n.htmlDecode(str(t)),
  });

  const host = {};
  Object.defineProperty(host, "settings", { get: () => settings, enumerable: true });
  host.fetch = hostFetch;
  host.cache = cache;
  host.log = log;
  host.util = util;
  host.env = Object.freeze(parse(n.env));
  Object.freeze(host);
  Object.defineProperty(globalThis, "host", { value: host, writable: false, configurable: false, enumerable: true });

  function errorJson(e) {
    let code = "";
    let message = "";
    try {
      code = e && typeof e.code === "string" ? e.code : "";
      message = e && e.message !== undefined ? str(e.message) : str(e);
    } catch (_) {
      message = "unprintable error";
    }
    return stringify({ err: { code, message } });
  }

  async function call(fn, argsJson, settingsJson) {
    try {
      setSettings(settingsJson);
      const f = ns[fn];
      if (typeof f !== "function") throw new HostError("unsupported", "plugin does not export " + fn);
      const args = parse(argsJson);
      const r = await f(...args);
      let j;
      try {
        j = r === undefined ? "null" : stringify(r);
        if (j === undefined) j = "null";
      } catch (e) {
        return stringify({ err: { code: "bad_response", message: "result is not JSON: " + str(e && e.message) } });
      }
      return '{"ok":' + j + "}";
    } catch (e) {
      return errorJson(e);
    }
  }

  return Object.freeze({
    setSettings,
    setNamespace(x) {
      ns = x;
    },
    call,
  });
})
