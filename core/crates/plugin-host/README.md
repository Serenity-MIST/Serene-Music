# plugin-host

QuickJS sandbox for plugins (`serene-plugin-host`, build step A2). Implements
`serene_types::traits::PluginRuntime` as `QuickJsRuntime`. Contract:
`plugin-sdk/` (README, `types/serene-plugin.d.ts`); the JS reference host is
`plugin-sdk/runner/host.mjs`, which this mirrors.

## Constructors

```rust
QuickJsRuntime::new(store: Arc<dyn PluginStore>, env: HostEnv) -> Self
QuickJsRuntime::with_config(store, env, config: HostConfig) -> Self
```

- `store`: backs `host.cache` (`cache_get` / `cache_set` / `cache_delete`).
- `env`: becomes `host.env` (sdk, coreVersion, platform, country, locale).

`load` must be called from inside a tokio runtime (it captures
`Handle::current()` to run store futures, see "Cache bridge").

Extra public method for tests and tooling:
`call_raw(plugin_id, "getTrack", vec![json!(..)]) -> Result<serde_json::Value>`
returns the plugin's raw JSON result, with the same `NotFound` / `Unsupported` /
`Timeout` / error-code mapping as the typed calls.

## HostConfig (defaults are the production, secure values)

| field | default | meaning |
|---|---|---|
| `host_overrides` | empty | Test seam: allowed host -> base URL (`"lrclib.net" -> "http://127.0.0.1:4010"`). The https + domain checks run on the ORIGINAL url (and on every redirect hop, resolved against the original url), then the request is sent to the override (scheme/host/port replaced, path and query kept). Lets the real, unmodified plugins run against wiremock. |
| `max_retry_wait` | 5 s | Longest 429/503 `Retry-After` wait (never more than 5 s even if set higher). Tests lower it. |
| `memory_limit_bytes` | 64 MiB | QuickJS heap limit per plugin. |
| `max_stack_bytes` | 1 MiB | QuickJS stack limit per plugin. |
| `user_agent` | `SereneMusic/0.1` | Default `User-Agent` (a plugin's own header wins). |
| `log_capacity` | 500 | `host.log` lines kept per plugin. |

Nothing in the defaults weakens the sandbox; `host_overrides` is the only field
that changes where a request goes, and only for hosts that already passed the
allow-list.

## Sandbox

- Plugins are ES modules. `import` resolves only against `bundle.modules` (plus
  the entry file); relative paths are normalised inside the bundle. There is no
  file/builtin loader, so `fs`, `node:*`, `https://...`, absolute paths and
  `../` escapes all fail at load with `Script`.
- Globals are the QuickJS ECMAScript built-ins plus `host` (frozen, read-only
  global). No `fetch`, `URL`, timers, `console`, `require`, `process`, `std`,
  `os`. `host.auth` is absent (no OAuth yet).
- The host is built from a small prelude (`src/prelude.js`) over a handful of
  native functions that exchange JSON strings; errors cross as
  `{"error":{code,message}}` and are re-thrown as `HostError` in JS.

## Threading and timeouts

- Each loaded plugin has its own OS thread (8 MiB stack) running a
  current-thread tokio runtime and its own rquickjs `AsyncRuntime` +
  `AsyncContext`. Different plugins therefore run in parallel and a slow or
  CPU-bound plugin never blocks another.
- Calls to the SAME plugin are queued and run one at a time (inside one call,
  concurrent `host.fetch` promises still run concurrently).
- The per-call deadline (`now + manifest.effective_timeout_ms()`) is fixed
  when the call is made, so time spent queued counts. It is enforced two ways:
  a QuickJS interrupt handler that raises an uncatchable exception once the
  deadline passes (stops `while(true){}`), and `tokio::time::timeout_at` around
  awaited work (stops never-settling promises and slow fetches). Either yields
  `SereneError::Plugin { code: Timeout }`.
- After a timeout (or any engine-level failure such as out-of-memory) the
  plugin's JS runtime is dropped and transparently rebuilt from the bundle on
  its next call. The rate limiter, logs and current settings live outside the
  JS runtime and survive.
- `host.fetch` per-request timeout = `min(timeoutMs or 10000, time left in the call)`.
- `load` evaluates the module under the same deadline. A failed `load` leaves a
  previously loaded instance of that plugin untouched; a successful one replaces
  it (its worker thread ends when its queue is dropped).

## host.fetch

HTTPS only; host must match `manifest.domains` (exact, or `*.example.com` for
any subdomain but never the bare domain). Redirects are followed manually
(reqwest policy `none`, max 5 hops); every hop is re-checked, `Authorization` /
`Cookie` are dropped when the host changes, 301/302/303 turn POST into GET.
Blocked -> `blocked_domain`; DNS/TLS/connect failures -> `network`; timeouts ->
`timeout`. HTTP error statuses never reject. 429/503 are retried twice honouring
`Retry-After` (seconds; capped). Rate limit: sliding window from
`manifest.rateLimit`, one limiter per plugin id shared by all its calls (kept
across reloads); requests wait for a slot, they never fail.

## Cache bridge (sync JS over the async `PluginStore`)

`host.cache.get/set/delete` are synchronous in JS. The plugin's JS runs on its
own dedicated thread (never a tokio worker), so the native function can block
that thread: it spawns the store future on the tokio runtime that called
`load` (`Handle::spawn`), then waits on a `std::sync::mpsc` channel (bounded by
the call's remaining time, at most 30 s). The waiting thread is the plugin's
own, so no tokio worker is ever blocked, and it also works when the host
runtime is current-thread (`#[tokio::test]`). A failed or late store answer is
logged with `tracing` and treated as a miss / ignored write, never as a plugin
error. `get` returns `undefined` for a miss and the stored value (including a
cached JSON `null`) otherwise; `set` with `undefined` deletes; ttl defaults to
3600 s.

## Results and errors

JS results go through `JSON.stringify` and serde into the `Provider*` types;
anything that doesn't fit (or isn't JSON, e.g. cyclic) -> `BadResponse`.
`null`/`undefined` -> `Ok(None)` for Option calls; `search`/`related` -> empty
results, `newReleases` -> empty vec; `importPlaylist` null -> `BadResponse`.
A thrown value's `code` maps to `PluginErrorCode` (`blocked_domain`, `timeout`,
`network`, `rate_limited`, `not_found`, `auth`, `unsupported`, `bad_response`);
no/unknown code -> `Script`. A function not in `provides` -> `Unsupported`
without running JS; an unloaded plugin -> `SereneError::NotFound`; `load` with
the wrong `sdk` -> `InvalidInput`; a module that doesn't evaluate, or doesn't
export something `provides` lists -> `Plugin { code: Script }`.

## Tests

`cargo test -p serene-plugin-host` (from `core/`). Integration tests use the real
plugin files from `plugin-sdk/` (read from disk) against wiremock via
`host_overrides`, the `sandbox-probe` fixture, and small inline plugins.
