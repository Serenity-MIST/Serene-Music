#![allow(dead_code)]
//! Shared test setup: fakes, a wiremock repo serving the REAL
//! `plugin-sdk/plugins` files, and a temp data folder.

use serene_sources::{Sources, SourcesConfig};
use serene_types::fakes::{FakeLibraryStore, FakePluginRuntime, FakeSecrets};
use serene_types::traits::{LibraryStore, PluginRuntime, PluginStore, Secrets};
use serene_types::*;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use wiremock::matchers::{method, path};
use wiremock::{Mock, MockServer, ResponseTemplate};

pub fn plugins_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../plugin-sdk/plugins")
}

/// A repo as served: the index plus every file keyed `"<plugin path>/<file>"`.
#[derive(Clone)]
pub struct Served {
    pub index: RepoIndex,
    pub files: BTreeMap<String, Vec<u8>>,
}

fn normalise(rel: &str, raw: Vec<u8>) -> Vec<u8> {
    // build-repo.mjs hashes text files with LF endings; serve them the same way
    // so Windows checkouts (CRLF) still match.
    if [".js", ".json", ".md", ".txt"]
        .iter()
        .any(|e| rel.ends_with(e))
    {
        String::from_utf8(raw)
            .expect("utf8")
            .replace("\r\n", "\n")
            .into_bytes()
    } else {
        raw
    }
}

impl Served {
    /// The real repo.json and plugin files from `plugin-sdk/plugins`.
    pub fn real() -> Served {
        let dir = plugins_dir();
        let text = std::fs::read_to_string(dir.join("repo.json")).expect("repo.json");
        let index: RepoIndex = serde_json::from_str(text.trim_start_matches('\u{feff}')).unwrap();
        let mut files = BTreeMap::new();
        for e in &index.plugins {
            for f in &e.files {
                let rel = format!("{}/{}", e.path, f.path);
                let raw = std::fs::read(dir.join(&e.path).join(&f.path)).expect("plugin file");
                files.insert(rel.clone(), normalise(&rel, raw));
            }
        }
        Served { index, files }
    }

    /// Replace a file's bytes and fix its size and hash in the index.
    pub fn set_file(&mut self, plugin: &str, file: &str, bytes: Vec<u8>) {
        let e = self
            .index
            .plugins
            .iter_mut()
            .find(|e| e.id == plugin)
            .unwrap();
        let f = e.files.iter_mut().find(|f| f.path == file).unwrap();
        f.sha256 = hex::encode(Sha256::digest(&bytes));
        f.size = bytes.len() as u64;
        self.files.insert(format!("{}/{}", e.path, file), bytes);
    }

    /// Replace a file's bytes but leave the index claiming the old size and hash.
    pub fn tamper_file(&mut self, plugin: &str, file: &str, bytes: Vec<u8>) {
        let e = self.index.plugins.iter().find(|e| e.id == plugin).unwrap();
        self.files.insert(format!("{}/{}", e.path, file), bytes);
    }

    pub fn file(&self, plugin: &str, file: &str) -> Vec<u8> {
        let e = self.index.plugins.iter().find(|e| e.id == plugin).unwrap();
        self.files[&format!("{}/{}", e.path, file)].clone()
    }

    /// A version bump: manifest version text, a changed plugin.js, new hashes.
    pub fn bump(&mut self, plugin: &str, new_version: &str) {
        let old = self
            .index
            .plugins
            .iter()
            .find(|e| e.id == plugin)
            .unwrap()
            .version
            .clone();
        let manifest = String::from_utf8(self.file(plugin, "manifest.json")).unwrap();
        let manifest = manifest.replace(
            &format!("\"version\": \"{old}\""),
            &format!("\"version\": \"{new_version}\""),
        );
        assert!(manifest.contains(new_version));
        self.set_file(plugin, "manifest.json", manifest.into_bytes());
        let mut js = self.file(plugin, "plugin.js");
        js.extend_from_slice(format!("\n// version {new_version}\n").as_bytes());
        self.set_file(plugin, "plugin.js", js);
        let e = self
            .index
            .plugins
            .iter_mut()
            .find(|e| e.id == plugin)
            .unwrap();
        e.version = new_version.to_string();
    }

    pub async fn mount(&self, server: &MockServer) {
        server.reset().await;
        Mock::given(method("GET"))
            .and(path("/repo.json"))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_bytes(serde_json::to_vec_pretty(&self.index).unwrap()),
            )
            .mount(server)
            .await;
        for (rel, bytes) in &self.files {
            Mock::given(method("GET"))
                .and(path(format!("/{rel}")))
                .respond_with(ResponseTemplate::new(200).set_body_bytes(bytes.clone()))
                .mount(server)
                .await;
        }
    }
}

pub struct Harness {
    pub sources: Sources,
    pub store: Arc<FakeLibraryStore>,
    pub runtime: Arc<FakePluginRuntime>,
    pub secrets: Arc<FakeSecrets>,
    pub server: MockServer,
    pub tmp: tempfile::TempDir,
    pub repo_url: String,
    pub served: Served,
}

impl Harness {
    /// Fakes + a mock server serving the real repo, `allow_http` on.
    pub async fn new() -> Harness {
        let server = MockServer::start().await;
        let served = Served::real();
        served.mount(&server).await;
        let store = Arc::new(FakeLibraryStore::new(DeviceId::new()));
        let runtime = Arc::new(FakePluginRuntime::new());
        let lib: Arc<dyn LibraryStore> = store.clone();
        let secrets = Arc::new(FakeSecrets::new(lib));
        let tmp = tempfile::tempdir().unwrap();
        let sources = Sources::with_config(
            store.clone() as Arc<dyn PluginStore>,
            runtime.clone() as Arc<dyn PluginRuntime>,
            secrets.clone() as Arc<dyn Secrets>,
            tmp.path().to_path_buf(),
            SourcesConfig {
                allow_http: true,
                ..SourcesConfig::default()
            },
        );
        let repo_url = format!("{}/repo.json", server.uri());
        Harness {
            sources,
            store,
            runtime,
            secrets,
            server,
            tmp,
            repo_url,
            served,
        }
    }

    pub fn plugin_dir(&self, id: &str) -> PathBuf {
        self.tmp.path().join("plugins").join(id)
    }

    /// True if nothing at all (no folder, no temp folder) was written for plugins.
    pub fn plugins_root_empty(&self) -> bool {
        match std::fs::read_dir(self.tmp.path().join("plugins")) {
            Ok(mut rd) => rd.next().is_none(),
            Err(_) => true,
        }
    }

    pub async fn set_up_secrets(&self) {
        self.secrets.set_up("correct horse battery").await.unwrap();
    }

    /// Write a small plugin folder (manifest + plugin.js) and install it from there.
    pub async fn install_dev_plugin(
        &self,
        id: &str,
        kinds: &[&str],
        provides: &[&str],
    ) -> InstalledPlugin {
        use serene_types::traits::SourceManager;
        let dir = self.tmp.path().join(format!("dev-{id}"));
        std::fs::create_dir_all(&dir).unwrap();
        let manifest = serde_json::json!({
            "sdk": 1, "id": id, "name": id, "version": "1.0.0",
            "kinds": kinds, "provides": provides,
            "domains": ["stream.example.com"],
            "rateLimit": { "requests": 10, "perSeconds": 1 }
        });
        std::fs::write(dir.join("manifest.json"), manifest.to_string()).unwrap();
        std::fs::write(dir.join("plugin.js"), "export function search() {}\n").unwrap();
        self.sources
            .install_from_dir(dir.to_str().unwrap())
            .await
            .unwrap()
    }

    pub fn outcome(&self, id: &str, ok: bool, ms: u32) -> CallOutcome {
        CallOutcome {
            plugin_id: id.into(),
            function: PluginFunction::Search,
            ok,
            timed_out: false,
            duration_ms: ms,
            error: if ok { None } else { Some("boom".into()) },
            at: now_ms(),
        }
    }
}
