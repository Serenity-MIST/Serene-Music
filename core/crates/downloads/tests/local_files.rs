mod common;

use common::mp3_bytes;
use lofty::config::WriteOptions;
use lofty::picture::{MimeType, Picture, PictureType};
use lofty::prelude::*;
use lofty::tag::{ItemKey, Tag, TagType};
use serene_downloads::LocalScanner;
use serene_types::fakes::FakeLibraryStore;
use serene_types::traits::{DeviceStore, LibraryStore, LocalFiles};
use serene_types::*;
use std::path::Path;
use std::sync::Arc;

struct Env {
    store: Arc<FakeLibraryStore>,
    scanner: Arc<LocalScanner>,
    dir: tempfile::TempDir,
}

fn env() -> Env {
    let store = Arc::new(FakeLibraryStore::new(DeviceId::new()));
    let scanner = LocalScanner::new(store.clone(), store.clone());
    // The fixtures are short clips; the real default (30 s) would skip them.
    futures::executor::block_on(
        store.set_device_setting("min_local_file_seconds", &serde_json::json!("0")),
    )
    .unwrap();
    Env {
        store,
        scanner,
        dir: tempfile::tempdir().unwrap(),
    }
}

impl Env {
    fn path(&self) -> String {
        self.dir.path().to_string_lossy().into_owned()
    }
}

fn write_mp3(
    path: &Path,
    title: Option<&str>,
    artist: Option<&str>,
    album: Option<&str>,
    n: u32,
    cover: bool,
) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, mp3_bytes(30)).unwrap();
    let mut tag = Tag::new(TagType::Id3v2);
    if let Some(t) = title {
        tag.set_title(t.into());
    }
    if let Some(a) = artist {
        tag.set_artist(a.into());
    }
    if let Some(a) = album {
        tag.set_album(a.into());
    }
    if title.is_some() {
        tag.set_track(n);
        tag.set_year(2023);
    }
    if cover {
        tag.push_picture(Picture::new_unchecked(
            PictureType::CoverFront,
            Some(MimeType::Png),
            None,
            vec![0x89, b'P', b'N', b'G', 1, 2, 3],
        ));
    }
    tag.save_to_path(path, WriteOptions::default()).unwrap();
}

#[tokio::test]
async fn add_folder_checks_the_folder_exists() {
    let e = env();
    assert!(matches!(
        e.scanner.add_folder("/definitely/not/here").await,
        Err(SereneError::InvalidInput(_))
    ));
    let f = e.scanner.add_folder(&e.path()).await.unwrap();
    assert_eq!(f.path, e.path());
    assert_eq!(e.scanner.folders().await.unwrap().len(), 1);
    e.scanner.remove_folder(&e.path()).await.unwrap();
    assert!(e.scanner.folders().await.unwrap().is_empty());
    assert!(matches!(
        e.scanner.scan(Some(&e.path())).await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn scan_adds_tracks_then_skips_updates_and_removes() {
    let e = env();
    let root = e.dir.path();
    write_mp3(
        &root.join("Basement Tapes/01 - Home Demo.mp3"),
        Some("Home Demo"),
        Some("The Garage Choir"),
        Some("Basement Tapes"),
        1,
        true,
    );
    write_mp3(
        &root.join("Basement Tapes/02 - Kitchen Radio.MP3"),
        Some("Kitchen Radio"),
        Some("The Garage Choir"),
        Some("Basement Tapes"),
        2,
        false,
    );
    write_mp3(&root.join("plain.mp3"), None, None, None, 0, false);
    std::fs::write(root.join("notes.txt"), "not music").unwrap();
    std::fs::write(root.join("broken.mp3"), b"this is not audio at all").unwrap();
    e.scanner.add_folder(&e.path()).await.unwrap();

    let report = e.scanner.scan(None).await.unwrap();
    assert_eq!(report.folders, 1);
    assert_eq!(report.files_seen, 4);
    assert_eq!((report.added, report.updated, report.removed), (3, 0, 0));
    assert_eq!(report.errors.len(), 1);
    assert!(report.errors[0].0.ends_with("broken.mp3"));

    // Files in the device store, tracks in the library.
    let files = e.store.local_files(Some(&e.path())).await.unwrap();
    assert_eq!(files.len(), 3);
    let home = files
        .iter()
        .find(|f| f.path.ends_with("01 - Home Demo.mp3"))
        .unwrap();
    assert!(home.tags.has_cover);
    assert_eq!(home.tags.title.as_deref(), Some("Home Demo"));
    assert!(home.tags.duration_ms.unwrap_or(0) > 0);
    let id = home.track_id.clone().unwrap();
    let track = e.store.track(&id).await.unwrap().unwrap();
    assert!(track.is_local);
    assert_eq!(track.title, "Home Demo");
    assert_eq!(track.artist_display, "The Garage Choir");
    assert_eq!(track.album_title.as_deref(), Some("Basement Tapes"));
    assert_eq!(track.track_number, Some(1));
    assert_eq!(track.release_date.as_deref(), Some("2023"));
    let link = e
        .store
        .find_by_provider(EntityType::Track, "local", &home.path)
        .await
        .unwrap();
    assert_eq!(link, Some(id.clone()));
    let links = e
        .store
        .provider_links(EntityType::Track, &id)
        .await
        .unwrap();
    assert_eq!(links[0].match_method, MatchMethod::Manual);

    // One artist and one album shared by both tagged songs.
    assert_eq!(
        e.store
            .find_artist_by_name("The Garage Choir")
            .await
            .unwrap()
            .len(),
        1
    );
    let album_id = track.album_id.clone().unwrap();
    assert_eq!(e.store.album_tracks(&album_id).await.unwrap().len(), 2);

    // Untagged file: title from the file name, unknown artist.
    let plain = files
        .iter()
        .find(|f| f.path.ends_with("plain.mp3"))
        .unwrap();
    let t = e
        .store
        .track(plain.track_id.as_ref().unwrap())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(t.title, "plain");
    assert_eq!(t.artist_display, "Unknown artist");

    let url = e.scanner.local_path(&id).await.unwrap().unwrap();
    assert!(
        url.starts_with("file://") && url.contains("Home%20Demo"),
        "{url}"
    );
    assert!(
        e.scanner
            .local_path(&SereneId::from("x"))
            .await
            .unwrap()
            .is_none()
    );
    assert!(e.scanner.folders().await.unwrap()[0].last_scan_at.is_some());

    // Rescan with nothing changed: skipped.
    let report = e.scanner.scan(Some(&e.path())).await.unwrap();
    assert_eq!((report.added, report.updated, report.removed), (0, 0, 0));
    assert_eq!(report.files_seen, 4);
    assert_eq!(e.store.local_files(None).await.unwrap().len(), 3);

    // Change a file: updated, same song id.
    write_mp3(
        &root.join("Basement Tapes/01 - Home Demo.mp3"),
        Some("Home Demo (remastered edition)"),
        Some("The Garage Choir"),
        Some("Basement Tapes"),
        1,
        false,
    );
    let report = e.scanner.scan(None).await.unwrap();
    assert_eq!((report.added, report.updated, report.removed), (0, 1, 0));
    let t = e.store.track(&id).await.unwrap().unwrap();
    assert_eq!(t.title, "Home Demo (remastered edition)");
    let row = e.store.local_file_for_track(&id).await.unwrap().unwrap();
    assert!(!row.tags.has_cover);

    // Delete a file: its row goes, the song stays.
    std::fs::remove_file(root.join("plain.mp3")).unwrap();
    let report = e.scanner.scan(None).await.unwrap();
    assert_eq!((report.added, report.updated, report.removed), (0, 0, 1));
    assert_eq!(e.store.local_files(None).await.unwrap().len(), 2);
    assert!(
        e.store
            .track(plain.track_id.as_ref().unwrap())
            .await
            .unwrap()
            .is_some()
    );
}

#[tokio::test]
async fn missing_folder_keeps_rows_and_reports_error() {
    let e = env();
    let sub = e.dir.path().join("music");
    write_mp3(&sub.join("a.mp3"), Some("A"), Some("X"), None, 1, false);
    let folder = sub.to_string_lossy().into_owned();
    e.scanner.add_folder(&folder).await.unwrap();
    assert_eq!(e.scanner.scan(None).await.unwrap().added, 1);
    std::fs::remove_dir_all(&sub).unwrap();
    let report = e.scanner.scan(None).await.unwrap();
    assert_eq!(report.removed, 0);
    assert_eq!(report.errors.len(), 1);
    assert_eq!(e.store.local_files(None).await.unwrap().len(), 1);
}

#[tokio::test]
async fn scan_skips_files_shorter_than_the_minimum() {
    let e = env();
    let root = e.dir.path();
    write_mp3(
        &root.join("clip.mp3"),
        Some("Clip"),
        Some("Someone"),
        None,
        1,
        false,
    );
    e.scanner.add_folder(&e.path()).await.unwrap();

    // Default is a string like "30": a clip of under a second is left out.
    e.store
        .set_device_setting("min_local_file_seconds", &serde_json::json!("30"))
        .await
        .unwrap();
    let r = e.scanner.scan(None).await.unwrap();
    assert_eq!(r.added, 0);
    assert!(
        e.store
            .local_files(Some(&e.path()))
            .await
            .unwrap()
            .is_empty()
    );

    // Setting it to 0 (a number works too) keeps everything.
    e.store
        .set_device_setting("min_local_file_seconds", &serde_json::json!(0))
        .await
        .unwrap();
    assert_eq!(e.scanner.scan(None).await.unwrap().added, 1);

    // Raising it again removes the short file on the next scan.
    e.store
        .set_device_setting("min_local_file_seconds", &serde_json::json!("30"))
        .await
        .unwrap();
    std::fs::write(root.join("clip.mp3"), common::mp3_bytes(31)).unwrap(); // changes size
    write_mp3(
        &root.join("clip.mp3"),
        Some("Clip"),
        Some("Someone"),
        None,
        1,
        true,
    );
    let r = e.scanner.scan(None).await.unwrap();
    assert_eq!(r.removed, 1);
}

#[tokio::test]
async fn scan_reads_replaygain_and_r128_tags_into_the_song_loudness() {
    let e = env();
    let root = e.dir.path();
    write_mp3(
        &root.join("plain.mp3"),
        Some("Plain"),
        Some("A"),
        None,
        1,
        false,
    );
    write_mp3(
        &root.join("tagged.mp3"),
        Some("Tagged"),
        Some("A"),
        None,
        2,
        false,
    );
    // -4.00 dB on the -18 LUFS reference is -14 LUFS.
    let mut tag = Tag::new(TagType::Id3v2);
    tag.set_title("Tagged".into());
    tag.set_artist("A".into());
    tag.insert_text(ItemKey::ReplayGainTrackGain, "-4.00 dB".into());
    tag.save_to_path(root.join("tagged.mp3"), WriteOptions::default())
        .unwrap();
    e.scanner.add_folder(&e.path()).await.unwrap();
    e.scanner.scan(None).await.unwrap();
    let files = e.store.local_files(None).await.unwrap();
    let mut by = std::collections::HashMap::new();
    for f in files {
        let t = e.store.track(&f.track_id.unwrap()).await.unwrap().unwrap();
        by.insert(t.title.clone(), t.loudness_lufs);
    }
    assert_eq!(by["Tagged"], Some(-14.0));
    assert_eq!(by["Plain"], None);
}

#[tokio::test]
async fn a_renamed_file_stays_the_same_song() {
    let e = env();
    let old = e.dir.path().join("a.mp3");
    write_mp3(&old, Some("Home Demo"), Some("The Choir"), None, 1, false);
    e.scanner.add_folder(&e.path()).await.unwrap();
    e.scanner.scan(None).await.unwrap();
    let was = e.store.local_files(None).await.unwrap().remove(0);
    std::fs::rename(&old, e.dir.path().join("b.mp3")).unwrap();
    let r = e.scanner.scan(None).await.unwrap();
    assert_eq!((r.added, r.updated, r.removed), (0, 1, 0));
    let now = e.store.local_files(None).await.unwrap();
    assert_eq!(now.len(), 1);
    assert!(now[0].path.ends_with("b.mp3"));
    assert_eq!(now[0].track_id, was.track_id);
}

/// Adding a folder starts a scan by itself, and the app asks for one as well:
/// a song must not be added by both.
#[tokio::test]
async fn two_scans_at_once_add_each_song_once() {
    let e = env();
    for n in 0..6 {
        let name = format!("Song {n}");
        write_mp3(
            &e.dir.path().join(format!("{n}.mp3")),
            Some(&name),
            Some("X"),
            Some("Y"),
            n,
            false,
        );
    }
    let path = e.path();
    e.scanner.add_folder(&path).await.unwrap();
    let (a, b) = tokio::join!(e.scanner.scan(Some(&path)), e.scanner.scan(None));
    assert_eq!(a.unwrap().added + b.unwrap().added, 6);
}
