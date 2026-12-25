//! Local music files: [`LocalScanner`] implements [`LocalFiles`].

use crate::tags::read_tags_and_loudness;
use crate::util::{file_url, mtime_ms, normalise};
use async_trait::async_trait;
use serene_types::traits::{DeviceStore, LibraryStore, LocalFiles};
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::Arc;

const AUDIO_EXT: [&str; 6] = ["mp3", "m4a", "flac", "ogg", "opus", "wav"];
const LOCAL_PLUGIN: &str = "local";
/// Device setting: shortest local file (seconds) the scan keeps.
pub const MIN_SECONDS_KEY: &str = "min_local_file_seconds";
const DEFAULT_MIN_SECONDS: f64 = 30.0;
/// Device setting set once every scanned file has been checked for a loudness tag.
const LOUDNESS_SCANNED_KEY: &str = "local_loudness_scanned_v1";

/// What the blocking walk found in one folder.
struct Walked {
    /// (path, size, mtime)
    files: Vec<(PathBuf, u64, UnixMs)>,
    errors: Vec<(String, String)>,
    /// Folder itself or part of it couldn't be listed.
    incomplete: bool,
}

fn walk_folder(root: &Path) -> Walked {
    let mut out = Walked {
        files: Vec::new(),
        errors: Vec::new(),
        incomplete: false,
    };
    if !root.is_dir() {
        out.errors.push((
            root.to_string_lossy().into_owned(),
            "folder not found".into(),
        ));
        out.incomplete = true;
        return out;
    }
    for entry in walkdir::WalkDir::new(root).follow_links(false) {
        let entry = match entry {
            Ok(e) => e,
            Err(e) => {
                let p = e
                    .path()
                    .map(|p| p.to_string_lossy().into_owned())
                    .unwrap_or_else(|| root.to_string_lossy().into_owned());
                out.errors.push((p, e.to_string()));
                out.incomplete = true;
                continue;
            }
        };
        if !entry.file_type().is_file() {
            continue;
        }
        let is_audio = entry
            .path()
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|e| AUDIO_EXT.contains(&e.to_ascii_lowercase().as_str()));
        if !is_audio {
            continue;
        }
        match entry.metadata() {
            Ok(m) => out
                .files
                .push((entry.path().to_path_buf(), m.len(), mtime_ms(&m))),
            Err(e) => out
                .errors
                .push((entry.path().to_string_lossy().into_owned(), e.to_string())),
        }
    }
    out
}

/// Scans folders of music files into the library. See the crate README.
pub struct LocalScanner {
    library: Arc<dyn LibraryStore>,
    devices: Arc<dyn DeviceStore>,
    /// One scan at a time: two at once both find a new file missing and each
    /// add its song.
    scanning: tokio::sync::Mutex<()>,
}

impl LocalScanner {
    pub fn new(library: Arc<dyn LibraryStore>, device_store: Arc<dyn DeviceStore>) -> Arc<Self> {
        Arc::new(LocalScanner {
            library,
            devices: device_store,
            scanning: tokio::sync::Mutex::new(()),
        })
    }

    async fn artist_for(&self, name: &str) -> Result<Artist> {
        if let Some(a) = self
            .library
            .find_artist_by_name(name)
            .await?
            .into_iter()
            .next()
        {
            return Ok(a);
        }
        let now = now_ms();
        let a = Artist {
            id: SereneId::new(),
            name: name.into(),
            created_at: now,
            updated_at: now,
            ..Default::default()
        };
        self.library.upsert_artist(&a).await?;
        Ok(a)
    }

    async fn album_for(&self, title: &str, artist: &Artist, tags: &LocalTags) -> Result<Album> {
        let wanted = normalise(title);
        if let Some(a) = self
            .library
            .artist_albums(&artist.id)
            .await?
            .into_iter()
            .find(|a| normalise(&a.title) == wanted)
        {
            return Ok(a);
        }
        let now = now_ms();
        let a = Album {
            id: SereneId::new(),
            title: title.into(),
            artists: vec![ArtistCredit {
                artist_id: artist.id.clone(),
                name: artist.name.clone(),
                featured: false,
            }],
            artist_display: artist.name.clone(),
            album_type: Some(AlbumType::Album),
            release_date: tags.year.clone(),
            genres: tags.genre.iter().cloned().collect(),
            created_at: now,
            updated_at: now,
            ..Default::default()
        };
        self.library.upsert_album(&a).await?;
        Ok(a)
    }

    /// Create or update the song for one file; returns its id.
    async fn save_track(
        &self,
        path: &Path,
        tags: &LocalTags,
        loudness_lufs: Option<f32>,
        existing: Option<&SereneId>,
    ) -> Result<SereneId> {
        let title = tags.title.clone().unwrap_or_else(|| {
            path.file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_else(|| "Unknown title".into())
        });
        let names = if tags.artists.is_empty() {
            vec!["Unknown artist".to_string()]
        } else {
            tags.artists.clone()
        };
        let mut credits = Vec::new();
        let mut main: Option<Artist> = None;
        for (i, n) in names.iter().enumerate() {
            let a = self.artist_for(n).await?;
            credits.push(ArtistCredit {
                artist_id: a.id.clone(),
                name: a.name.clone(),
                featured: i > 0,
            });
            if i == 0 {
                main = Some(a);
            }
        }
        let album = match (&tags.album, main) {
            (Some(t), Some(main)) => {
                let owner = match &tags.album_artist {
                    Some(n) => self.artist_for(n).await?,
                    None => main,
                };
                Some(self.album_for(t, &owner, tags).await?)
            }
            _ => None,
        };
        let id = existing.cloned().unwrap_or_default();
        let created_at = match existing {
            Some(e) => self
                .library
                .track(e)
                .await?
                .map(|t| t.created_at)
                .unwrap_or_else(now_ms),
            None => now_ms(),
        };
        let track = Track {
            id: id.clone(),
            title,
            artist_display: names.join(", "),
            artists: credits,
            album_id: album.as_ref().map(|a| a.id.clone()),
            album_title: album.as_ref().map(|a| a.title.clone()),
            duration_ms: tags.duration_ms,
            isrc: tags.isrc.clone(),
            mbid: tags.mbid.clone(),
            track_number: tags.track_number,
            disc_number: tags.disc_number,
            release_date: tags.year.clone(),
            genres: tags.genre.iter().cloned().collect(),
            is_local: true,
            loudness_lufs,
            created_at,
            updated_at: now_ms(),
            ..Default::default()
        };
        self.library.upsert_track(&track).await?;
        self.library
            .link_provider(&ProviderLink {
                entity_type: EntityType::Track,
                plugin_id: LOCAL_PLUGIN.into(),
                provider_ref: path.to_string_lossy().into_owned(),
                entity_id: id.clone(),
                match_method: MatchMethod::Manual,
                confidence: 1.0,
            })
            .await?;
        Ok(id)
    }

    /// Shortest file the scan keeps, in ms: device setting
    /// `min_local_file_seconds` (a number or a numeric string), default 30.
    async fn min_file_ms(&self) -> u64 {
        let secs = match self.library.device_setting(MIN_SECONDS_KEY).await {
            Ok(Some(serde_json::Value::String(s))) => s.trim().parse::<f64>().ok(),
            Ok(Some(serde_json::Value::Number(n))) => n.as_f64(),
            _ => None,
        };
        (secs.unwrap_or(DEFAULT_MIN_SECONDS).max(0.0) * 1000.0) as u64
    }

    async fn scan_folder(
        &self,
        folder: &LocalFolder,
        report: &mut ScanReport,
        recheck_all: bool,
    ) -> Result<()> {
        report.folders += 1;
        let min_ms = self.min_file_ms().await;
        let root = PathBuf::from(&folder.path);
        let walked = {
            let r = root.clone();
            tokio::task::spawn_blocking(move || walk_folder(&r))
                .await
                .map_err(|e| SereneError::Storage(e.to_string()))?
        };
        report.errors.extend(walked.errors);
        let existing: HashMap<String, LocalFile> = self
            .devices
            .local_files(Some(&folder.path))
            .await?
            .into_iter()
            .map(|f| (f.path.clone(), f))
            .collect();
        let mut seen: HashSet<String> = HashSet::new();
        // Songs whose file is no longer where it was: a new file with the same
        // size and tags is one of them, renamed or moved.
        let here: HashSet<String> = walked
            .files
            .iter()
            .map(|(p, _, _)| p.to_string_lossy().into_owned())
            .collect();
        let mut gone: Vec<&LocalFile> = if walked.incomplete {
            Vec::new()
        } else {
            existing
                .values()
                .filter(|f| !here.contains(&f.path))
                .collect()
        };
        let mut moved: HashSet<String> = HashSet::new();
        for (path, size, mtime) in walked.files {
            let path_str = path.to_string_lossy().into_owned();
            report.files_seen += 1;
            seen.insert(path_str.clone());
            let old = existing.get(&path_str);
            let unchanged = old.is_some_and(|o| o.size == size && o.mtime == mtime);
            if unchanged && !recheck_all {
                continue;
            }
            let p = path.clone();
            let read = tokio::task::spawn_blocking(move || read_tags_and_loudness(&p))
                .await
                .map_err(|e| SereneError::Storage(e.to_string()))?;
            let (tags, loudness) = match read {
                Ok(t) => t,
                Err(e) => {
                    report
                        .errors
                        .push((path_str, format!("could not read tags: {e}")));
                    continue;
                }
            };
            // Too short to be a song (voice notes, ringtones): leave it out.
            if min_ms > 0 && tags.duration_ms.is_some_and(|d| d < min_ms) {
                if old.is_some() {
                    self.devices.remove_local_file(&path_str).await?;
                    report.removed += 1;
                }
                continue;
            }
            let old = old.or_else(|| {
                let i = gone.iter().position(|g| g.size == size && g.tags == tags)?;
                let was = gone.swap_remove(i);
                moved.insert(was.path.clone());
                Some(was)
            });
            let track_id = self
                .save_track(
                    &path,
                    &tags,
                    loudness,
                    old.and_then(|o| o.track_id.as_ref()),
                )
                .await?;
            self.devices
                .upsert_local_file(&LocalFile {
                    path: path_str,
                    folder_path: folder.path.clone(),
                    track_id: Some(track_id),
                    size,
                    mtime,
                    tags,
                })
                .await?;
            if unchanged {
                // Only looked at again for its loudness tag.
            } else if old.is_some() {
                report.updated += 1;
            } else {
                report.added += 1;
            }
        }
        // Files that vanished. If the folder couldn't be listed fully, don't
        // guess: keep their rows.
        if !walked.incomplete {
            for path in existing.keys().filter(|p| !seen.contains(*p)) {
                self.devices.remove_local_file(path).await?;
                if !moved.contains(path) {
                    report.removed += 1;
                }
            }
        }
        self.devices
            .set_folder_scanned(&folder.path, now_ms())
            .await?;
        Ok(())
    }
}

#[async_trait]
impl LocalFiles for LocalScanner {
    async fn add_folder(&self, path: &str) -> Result<LocalFolder> {
        if !Path::new(path).is_dir() {
            return Err(SereneError::InvalidInput(format!(
                "{path} is not a folder that exists"
            )));
        }
        self.devices.add_local_folder(path).await
    }

    async fn remove_folder(&self, path: &str) -> Result<()> {
        self.devices.remove_local_folder(path).await
    }

    async fn folders(&self) -> Result<Vec<LocalFolder>> {
        self.devices.local_folders().await
    }

    async fn scan(&self, path: Option<&str>) -> Result<ScanReport> {
        let _one = self.scanning.lock().await;
        let all = self.devices.local_folders().await?;
        let folders: Vec<LocalFolder> = match path {
            Some(p) => vec![
                all.into_iter()
                    .find(|f| f.path == p)
                    .ok_or_else(|| SereneError::NotFound(format!("folder {p}")))?,
            ],
            None => all,
        };
        let mut report = ScanReport::default();
        // Files scanned before loudness tags were read are looked at once more.
        let recheck_all = !matches!(
            self.library.device_setting(LOUDNESS_SCANNED_KEY).await,
            Ok(Some(_))
        );
        for folder in &folders {
            self.scan_folder(folder, &mut report, recheck_all).await?;
        }
        if recheck_all && path.is_none() {
            let _ = self
                .library
                .set_device_setting(LOUDNESS_SCANNED_KEY, &serde_json::json!(true))
                .await;
        }
        Ok(report)
    }

    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>> {
        Ok(self
            .devices
            .local_file_for_track(track_id)
            .await?
            .map(|f| file_url(Path::new(&f.path))))
    }
}
