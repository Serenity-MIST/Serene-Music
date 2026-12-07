//! Shared helpers for the integration tests.
#![allow(dead_code)]

use serde_json::{Value, json};
use serene_plugin_host::{HostConfig, QuickJsRuntime};
use serene_types::fakes::FakeLibraryStore;
use serene_types::*;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;

pub fn sdk_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../plugin-sdk")
}

/// A real plugin folder from `plugin-sdk/` (manifest.json + entry file), read from disk.
pub fn real_bundle(dir: &str) -> PluginBundle {
    let d = sdk_dir().join(dir);
    let manifest: PluginManifest =
        serde_json::from_str(&std::fs::read_to_string(d.join("manifest.json")).unwrap()).unwrap();
    let code = std::fs::read_to_string(d.join(manifest.entry_file())).unwrap();
    PluginBundle {
        manifest,
        code,
        modules: BTreeMap::new(),
        settings: BTreeMap::new(),
    }
}

pub fn env() -> HostEnv {
    HostEnv {
        sdk: 1,
        core_version: "0.0.0-test".into(),
        platform: "cli".into(),
        country: "ZA".into(),
        locale: "en-ZA".into(),
    }
}

pub fn store() -> Arc<FakeLibraryStore> {
    Arc::new(FakeLibraryStore::new(DeviceId::new()))
}

pub fn rt_with(
    overrides: &[(&str, &str)],
    tweak: impl FnOnce(&mut HostConfig),
) -> Arc<QuickJsRuntime> {
    let mut cfg = HostConfig::default();
    for (k, v) in overrides {
        cfg.host_overrides.insert(k.to_string(), v.to_string());
    }
    tweak(&mut cfg);
    Arc::new(QuickJsRuntime::with_config(store(), env(), cfg))
}

pub fn rt(overrides: &[(&str, &str)]) -> Arc<QuickJsRuntime> {
    rt_with(overrides, |_| {})
}

pub fn inline(id: &str, domains: &[&str], provides: &[&str], code: &str) -> PluginBundle {
    inline_with(
        id,
        domains,
        provides,
        code,
        json!({"requests": 100, "perSeconds": 1}),
        3000,
    )
}

pub fn inline_with(
    id: &str,
    domains: &[&str],
    provides: &[&str],
    code: &str,
    rate: Value,
    timeout_ms: u32,
) -> PluginBundle {
    let manifest: PluginManifest = serde_json::from_value(json!({
        "sdk": 1, "id": id, "name": id, "version": "0.0.1",
        "kinds": ["metadata"], "provides": provides, "domains": domains,
        "rateLimit": rate, "timeoutMs": timeout_ms,
    }))
    .unwrap();
    PluginBundle {
        manifest,
        code: code.to_string(),
        modules: BTreeMap::new(),
        settings: BTreeMap::new(),
    }
}

pub fn plugin_err(e: SereneError) -> (String, PluginErrorCode, String) {
    match e {
        SereneError::Plugin {
            plugin_id,
            code,
            message,
        } => (plugin_id, code, message),
        other => panic!("expected a plugin error, got {other:?}"),
    }
}

pub fn text_query(t: &str) -> ProviderSearchQuery {
    ProviderSearchQuery {
        text: Some(t.into()),
        types: vec![ProviderSearchType::Track],
        ..Default::default()
    }
}

/// A plugin whose `getTrack(url, init)` fetches and reports what happened.
pub const FETCHER: &str = r#"
export async function getTrack(url, init) {
  try {
    const r = await host.fetch(url, init);
    return { id: "r", title: r.text, artists: [], status: r.status, ok: r.ok, url: r.url, headers: r.headers };
  } catch (e) {
    return { id: "e", title: String(e.message), artists: [], code: e.code, name: e.name };
  }
}
"#;
