//! One plugin's QuickJS runtime + context, and the native functions behind
//! the `host` global. Lives entirely on the plugin's worker thread.

use crate::fetch;
use crate::shared::Shared;
use base64::Engine as _;
use base64::alphabet;
use base64::engine::{DecodePaddingMode, GeneralPurposeConfig, general_purpose::GeneralPurpose};
use rquickjs::loader::{Loader, Resolver};
use rquickjs::module::Declared;
use rquickjs::prelude::{Async, Func};
use rquickjs::{
    AsyncContext, AsyncRuntime, CatchResultExt, Ctx, Error as JsError, Function, Module, Object,
    Persistent, Promise, Value,
};
use serene_types::{PluginLogLine, now_ms};
use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

const PRELUDE: &str = include_str!("prelude.js");
/// The cache only saves work: a busy database must not hold up the plugin.
const BRIDGE_MAX_WAIT: Duration = Duration::from_millis(500);

/// The module sources of one bundle (entry + other files), by normalised path.
pub(crate) struct Sources {
    pub entry: String,
    pub files: Arc<BTreeMap<String, String>>,
}

impl Sources {
    pub fn new(entry: &str, code: String, modules: &BTreeMap<String, String>) -> Self {
        let mut files = BTreeMap::new();
        for (k, v) in modules {
            files.insert(normalise("", k), v.clone());
        }
        let entry = normalise("", entry);
        files.insert(entry.clone(), code);
        Sources {
            entry,
            files: Arc::new(files),
        }
    }
}

/// `a/b/../c.js` -> `a/c.js`; `./x` and `../x` are relative to the folder of `base`.
fn normalise(base: &str, name: &str) -> String {
    let name = name.replace('\\', "/");
    let mut parts: Vec<String> = Vec::new();
    if name.starts_with("./") || name.starts_with("../") {
        let base = base.replace('\\', "/");
        if let Some((dir, _)) = base.rsplit_once('/') {
            parts.extend(dir.split('/').filter(|p| !p.is_empty()).map(str::to_string));
        }
    }
    for seg in name.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s.to_string()),
        }
    }
    parts.join("/")
}

struct BundleResolver(Arc<BTreeMap<String, String>>);

impl Resolver for BundleResolver {
    fn resolve<'js>(
        &mut self,
        _ctx: &Ctx<'js>,
        base: &str,
        name: &str,
        _attributes: Option<rquickjs::loader::ImportAttributes<'js>>,
    ) -> rquickjs::Result<String> {
        let path = normalise(base, name);
        if self.0.contains_key(&path) {
            Ok(path)
        } else {
            Err(JsError::new_resolving_message(
                base,
                name,
                "only files inside the plugin bundle can be imported",
            ))
        }
    }
}

struct BundleLoader(Arc<BTreeMap<String, String>>);

impl Loader for BundleLoader {
    fn load<'js>(
        &mut self,
        ctx: &Ctx<'js>,
        name: &str,
        _attributes: Option<rquickjs::loader::ImportAttributes<'js>>,
    ) -> rquickjs::Result<Module<'js, Declared>> {
        match self.0.get(name) {
            Some(src) => Module::declare(ctx.clone(), name, src.clone()),
            None => Err(JsError::new_loading(name)),
        }
    }
}

/// `Persistent` isn't `Send`, but we only ever touch it from the one worker
/// thread, under the runtime lock.
struct SendPersist(Persistent<Object<'static>>);
unsafe impl Send for SendPersist {}
impl SendPersist {
    fn restore<'js>(self, ctx: &Ctx<'js>) -> rquickjs::Result<Object<'js>> {
        self.0.restore(ctx)
    }
    fn dup(&self) -> SendPersist {
        SendPersist(self.0.clone())
    }
}

pub(crate) enum EngineFail {
    Timeout,
    /// The engine itself broke (out of memory, ...). The caller rebuilds it.
    Other(String),
}

pub(crate) struct Engine {
    // Field order matters: values drop before their context, context before runtime.
    internals: SendPersist,
    ctx: AsyncContext,
    _rt: AsyncRuntime,
}

fn js_msg(ctx: &Ctx<'_>, e: JsError) -> String {
    match Err::<(), _>(e).catch(ctx) {
        Err(c) => c.to_string(),
        Ok(()) => String::new(),
    }
}

fn bridge<T: Send + 'static>(
    sh: &Shared,
    fut: impl std::future::Future<Output = T> + Send + 'static,
) -> Option<T> {
    let (tx, rx) = std::sync::mpsc::channel();
    sh.handle.spawn(async move {
        let _ = tx.send(fut.await);
    });
    let wait = sh
        .deadline
        .remaining()
        .unwrap_or(BRIDGE_MAX_WAIT)
        .clamp(Duration::from_millis(250), BRIDGE_MAX_WAIT);
    rx.recv_timeout(wait).ok()
}

/// Saves (or with `None` forgets) something a plugin caches, without making
/// the plugin wait for a busy database. In order, one at a time; until it is
/// saved, `cacheGet` answers from the list.
fn cache_write(sh: &Arc<Shared>, key: String, what: Option<(serde_json::Value, u32)>) {
    {
        let mut list = sh.cache_writes.lock();
        list.push_back((key, what));
        if list.len() > 1 {
            return; // the task below is already at work
        }
    }
    let sh = sh.clone();
    sh.handle.clone().spawn(async move {
        loop {
            let Some((key, what)) = sh.cache_writes.lock().front().cloned() else {
                return;
            };
            let id = &sh.manifest.id;
            let done = match &what {
                Some((v, ttl)) => sh.store.cache_set(id, &key, v, *ttl).await,
                None => sh.store.cache_delete(id, &key).await,
            };
            if let Err(e) = done {
                tracing::warn!(plugin = %id, "cache write failed: {e}");
            }
            let mut list = sh.cache_writes.lock();
            list.pop_front();
            if list.is_empty() {
                return;
            }
        }
    });
}

const LENIENT_B64: GeneralPurpose = GeneralPurpose::new(
    &alphabet::STANDARD,
    GeneralPurposeConfig::new()
        .with_decode_padding_mode(DecodePaddingMode::Indifferent)
        .with_decode_allow_trailing_bits(true),
);

fn b64_decode(s: &str) -> String {
    let cleaned: String = s
        .chars()
        .filter_map(|c| match c {
            '-' => Some('+'),
            '_' => Some('/'),
            '=' => None,
            c if c.is_ascii_alphanumeric() || c == '+' || c == '/' => Some(c),
            _ => None,
        })
        .collect();
    LENIENT_B64
        .decode(cleaned.as_bytes())
        .map(|b| String::from_utf8_lossy(&b).into_owned())
        .unwrap_or_default()
}

fn make_natives<'js>(
    ctx: &Ctx<'js>,
    sh: &Arc<Shared>,
    client: &reqwest::Client,
) -> rquickjs::Result<Object<'js>> {
    let n = Object::new(ctx.clone())?;

    {
        let sh = sh.clone();
        let client = client.clone();
        n.set(
            "fetch",
            Function::new(
                ctx.clone(),
                Async(move |url: String, init: String| {
                    let sh = sh.clone();
                    let client = client.clone();
                    async move { Ok::<String, JsError>(fetch::run(&sh, &client, &url, &init).await) }
                }),
            )?,
        )?;
    }
    {
        let sh = sh.clone();
        n.set(
            "cacheGet",
            Func::from(move |key: String| -> Option<String> {
                if let Some(w) = sh.cache_writes.lock().iter().rev().find(|w| w.0 == key) {
                    return w.1.as_ref().map(|(v, _)| v.to_string());
                }
                let store = sh.store.clone();
                let id = sh.manifest.id.clone();
                let got = bridge(&sh, async move { store.cache_get(&id, &key).await });
                match got {
                    Some(Ok(Some(v))) => Some(v.to_string()),
                    Some(Ok(None)) => None,
                    Some(Err(e)) => {
                        tracing::warn!(plugin = %sh.manifest.id, "cache get failed: {e}");
                        None
                    }
                    None => {
                        tracing::warn!(plugin = %sh.manifest.id, "cache get gave no answer in time");
                        None
                    }
                }
            }),
        )?;
    }
    {
        let sh = sh.clone();
        n.set(
            "cacheSet",
            Func::from(move |key: String, json: String, ttl: f64| {
                let Ok(value) = serde_json::from_str::<serde_json::Value>(&json) else {
                    return;
                };
                let ttl = ttl.clamp(1.0, u32::MAX as f64) as u32;
                cache_write(&sh, key, Some((value, ttl)));
            }),
        )?;
    }
    {
        let sh = sh.clone();
        n.set(
            "cacheDelete",
            Func::from(move |key: String| {
                cache_write(&sh, key, None);
            }),
        )?;
    }
    {
        let sh = sh.clone();
        n.set(
            "log",
            Func::from(
                move |level: String, message: String, data: Option<String>| {
                    let level = match level.as_str() {
                        "debug" | "info" | "warn" | "error" => level,
                        _ => "info".to_string(),
                    };
                    let mut message = message;
                    if message.len() > 4096 {
                        let mut cut = 4096;
                        while !message.is_char_boundary(cut) {
                            cut -= 1;
                        }
                        message.truncate(cut);
                    }
                    let data = data.and_then(|d| serde_json::from_str(&d).ok());
                    let id = &sh.manifest.id;
                    match level.as_str() {
                        "debug" => tracing::debug!(plugin = %id, "{message}"),
                        "warn" => tracing::warn!(plugin = %id, "{message}"),
                        "error" => tracing::error!(plugin = %id, "{message}"),
                        _ => tracing::info!(plugin = %id, "{message}"),
                    }
                    sh.logs.push(PluginLogLine {
                        plugin_id: id.clone(),
                        at: now_ms(),
                        level,
                        message,
                        data,
                    });
                },
            ),
        )?;
    }
    n.set(
        "b64e",
        Func::from(|s: String| base64::engine::general_purpose::STANDARD.encode(s.as_bytes())),
    )?;
    n.set("b64d", Func::from(|s: String| b64_decode(&s)))?;
    n.set(
        "htmlDecode",
        Func::from(|s: String| html_escape::decode_html_entities(&s).into_owned()),
    )?;
    n.set(
        "env",
        serde_json::to_string(&sh.env).unwrap_or_else(|_| "{}".into()),
    )?;
    Ok(n)
}

impl Engine {
    /// Create the runtime, install `host`, evaluate the entry module and check
    /// it exports everything the manifest provides.
    pub async fn build(
        sh: &Arc<Shared>,
        src: &Sources,
        client: &reqwest::Client,
        deadline: Instant,
    ) -> Result<Engine, String> {
        let rt = AsyncRuntime::new().map_err(|e| format!("could not start QuickJS: {e}"))?;
        rt.set_memory_limit(sh.config.memory_limit_bytes).await;
        rt.set_max_stack_size(sh.config.max_stack_bytes).await;
        {
            let sh = sh.clone();
            rt.set_interrupt_handler(Some(Box::new(move || sh.deadline.expired())))
                .await;
        }
        rt.set_loader(
            BundleResolver(src.files.clone()),
            BundleLoader(src.files.clone()),
        )
        .await;
        let ctx = AsyncContext::full(&rt)
            .await
            .map_err(|e| format!("could not create a JS context: {e}"))?;

        sh.deadline.set(Some(deadline));
        let sh2 = sh.clone();
        let client2 = client.clone();
        let entry = src.entry.clone();
        let code = src.files.get(&src.entry).cloned().unwrap_or_default();
        let provides: Vec<&'static str> =
            sh.manifest.provides.iter().map(|f| f.js_name()).collect();
        let settings = sh.settings_json.lock().clone();

        let fut = ctx.async_with(async move |ctx| -> Result<SendPersist, String> {
            let n = make_natives(&ctx, &sh2, &client2).map_err(|e| js_msg(&ctx, e))?;
            let setup: Function = ctx.eval(PRELUDE).map_err(|e| js_msg(&ctx, e))?;
            let internals: Object = setup.call((n,)).map_err(|e| js_msg(&ctx, e))?;
            let set_settings: Function =
                internals.get("setSettings").map_err(|e| js_msg(&ctx, e))?;
            set_settings
                .call::<_, ()>((settings.as_str(),))
                .map_err(|e| js_msg(&ctx, e))?;

            let module =
                Module::declare(ctx.clone(), entry.as_str(), code).map_err(|e| js_msg(&ctx, e))?;
            let (module, promise) = module.eval().map_err(|e| js_msg(&ctx, e))?;
            promise
                .into_future::<Value>()
                .await
                .map_err(|e| js_msg(&ctx, e))?;
            let ns = module.namespace().map_err(|e| js_msg(&ctx, e))?;
            for name in provides {
                let v: Value = ns.get(name).map_err(|e| js_msg(&ctx, e))?;
                if !v.is_function() {
                    return Err(format!(
                        "the manifest provides {name} but the module doesn't export it"
                    ));
                }
            }
            let set_ns: Function = internals.get("setNamespace").map_err(|e| js_msg(&ctx, e))?;
            set_ns.call::<_, ()>((ns,)).map_err(|e| js_msg(&ctx, e))?;
            Ok(SendPersist(Persistent::save(&ctx, internals)))
        });
        let res = tokio::time::timeout_at(tokio::time::Instant::from_std(deadline), fut).await;
        sh.deadline.set(None);
        let internals = match res {
            Err(_) => return Err("the plugin took too long to load".to_string()),
            Ok(Err(job)) => return Err(format!("the plugin failed while loading: {job}")),
            Ok(Ok(Err(msg))) => {
                return Err(if sh.deadline.expired() || Instant::now() >= deadline {
                    format!("the plugin took too long to load ({msg})")
                } else {
                    msg
                });
            }
            Ok(Ok(Ok(p))) => p,
        };
        Ok(Engine {
            internals,
            ctx,
            _rt: rt,
        })
    }

    /// Call one exported function. Returns the raw `{"ok":..}`/`{"err":..}` JSON.
    pub async fn call(
        &mut self,
        sh: &Shared,
        function: &str,
        args_json: String,
        deadline: Instant,
    ) -> Result<String, EngineFail> {
        let settings = sh.settings_json.lock().clone();
        let persist = self.internals.dup();
        let function = function.to_string();
        sh.deadline.set(Some(deadline));
        let fut = self
            .ctx
            .async_with(async move |ctx| -> Result<String, String> {
                let internals = persist.restore(&ctx).map_err(|e| js_msg(&ctx, e))?;
                let call: Function = internals.get("call").map_err(|e| js_msg(&ctx, e))?;
                let promise: Promise = call
                    .call((function, args_json, settings.as_str()))
                    .map_err(|e| js_msg(&ctx, e))?;
                promise
                    .into_future::<String>()
                    .await
                    .map_err(|e| js_msg(&ctx, e))
            });
        let res = tokio::time::timeout_at(tokio::time::Instant::from_std(deadline), fut).await;
        let expired = sh.deadline.expired() || Instant::now() >= deadline;
        sh.deadline.set(None);
        match res {
            Err(_) => Err(EngineFail::Timeout),
            Ok(Err(job)) => Err(if expired {
                EngineFail::Timeout
            } else {
                EngineFail::Other(job.to_string())
            }),
            Ok(Ok(Err(msg))) => Err(if expired {
                EngineFail::Timeout
            } else {
                EngineFail::Other(msg)
            }),
            Ok(Ok(Ok(s))) => Ok(s),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paths() {
        assert_eq!(normalise("plugin.js", "./util.js"), "util.js");
        assert_eq!(normalise("lib/a.js", "./b.js"), "lib/b.js");
        assert_eq!(normalise("lib/a.js", "../c.js"), "c.js");
        assert_eq!(normalise("", "./x/y.js"), "x/y.js");
        assert_eq!(normalise("a.js", "lib\\b.js"), "lib/b.js");
    }

    #[test]
    fn b64() {
        assert_eq!(b64_decode("aGVsbG8="), "hello");
        assert_eq!(b64_decode("aGVsbG8"), "hello");
        assert_eq!(b64_decode("not base64 !!"), b64_decode("notbase64"));
    }
}
