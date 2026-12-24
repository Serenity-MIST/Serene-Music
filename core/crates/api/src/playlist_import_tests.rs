use super::*;
use crate::tests::{LOCK, fresh};
use serene_types::fakes::data;
use serene_types::traits::LibraryStore;

const CSV: &str = "\u{feff}\"Track URI\",\"Track Name\",\"Artist Name(s)\",\"Album Name\",\"Track Duration (ms)\",\"ISRC\"\r\n\
\"spotify:track:1\",\"Say \"\"Hi\"\", again\",\"Ann,Bo\",\"Two\nlines\",\"201000\",\"gbaaa2600001\"\r\n\
\"spotify:track:2\",\"\",\"Cy\",\"\",\"\",\"\"\r\n";

#[test]
fn an_exportify_file_is_read() {
    let p = read_csv("/x/lo_fi_beats.csv", CSV).unwrap();
    assert_eq!((p.title.as_str(), p.tracks.len()), ("lo fi beats", 1));
    let t = &p.tracks[0];
    assert_eq!(t.title, "Say \"Hi\", again");
    assert_eq!(t.artists, ["Ann", "Bo"]);
    assert_eq!(t.album.as_deref(), Some("Two\nlines"));
    assert_eq!(t.duration_ms, Some(201_000));
    assert_eq!(t.isrc.as_deref(), Some("GBAAA2600001"));
    // The other Exportify, with other names and semicolons.
    let p = read_csv(
        "a.csv",
        "ISRC;Track Name;Artist Name(s);Duration (ms)\n;T;A;5\n",
    )
    .unwrap();
    assert_eq!(p.tracks[0].duration_ms, Some(5));
    assert!(read_csv("a.csv", "hello\nworld\n").is_err());
}

/// A core whose data folder is real, so imports are kept.
fn core_with_folder(name: &str) -> (Arc<Core>, PathBuf) {
    let dir = std::env::temp_dir().join(format!("serene-import-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let mut cfg = fresh().config.clone();
    cfg.data_dir = dir.to_string_lossy().into_owned();
    state::install_for_tests(serene_types::fakes::services(), cfg);
    (state::core().unwrap(), dir)
}

/// `n` songs: the fake library's, over and over.
async fn songs(core: &Core, n: usize) -> Vec<st::ImportedTrack> {
    let mut out = Vec::new();
    for i in 0..n {
        let id = st::SereneId(data::LATE_NIGHT_TRACKS[i % 5].into());
        let t = core.services.library.track(&id).await.unwrap().unwrap();
        out.push(st::ImportedTrack {
            position: i as u32,
            title: t.title,
            artists: t.artists.into_iter().map(|a| a.name).collect(),
            isrc: t.isrc,
            ..Default::default()
        });
    }
    out
}

async fn in_playlist(lib: &dyn LibraryStore, id: &str) -> usize {
    let id = st::SereneId(id.into());
    lib.playlist_items(&id).await.unwrap().len()
}

#[tokio::test]
async fn songs_are_saved_as_they_are_found_and_a_closed_app_carries_on() {
    let _l = LOCK.lock().await;
    let (core, dir) = core_with_folder("resume");
    let lib = core.services.library.clone();
    let all = songs(&core, 60).await;
    let mut csv = String::from("Track Name,Artist Name(s),ISRC\n");
    for s in &all {
        csv += &format!(
            "\"{}\",\"{}\",{}\n",
            s.title,
            s.artists.join(","),
            s.isrc.clone().unwrap_or_default()
        );
    }
    let file = dir.join("Lo-fi.csv");
    std::fs::write(&file, csv).unwrap();
    let (job, songs) = begin(&core, From::File(file.to_string_lossy().into_owned()))
        .await
        .unwrap();
    let id = job.playlist_id.clone();

    // The app is closed after the first songs.
    let seen = Arc::new(tokio::sync::Notify::new());
    let tell = seen.clone();
    let half = {
        let core = core.clone();
        async move {
            let emit = move |e: ImportEvent| {
                if e.done > BATCH as u32 {
                    tell.notify_one();
                }
            };
            carry_on(&core, job, songs, &emit).await
        }
    };
    tokio::select! {
        biased;
        _ = seen.notified() => {}
        r = half => { r.unwrap(); }
    }
    let then = in_playlist(lib.as_ref(), &id).await;
    assert!(then >= BATCH, "saved so far: {then}");
    assert!(then < 60, "the import was not cut short");
    assert!(running_imports().await.unwrap().is_empty());

    resume_all(&core).await;
    assert_eq!(in_playlist(lib.as_ref(), &id).await, 60);
    let p = lib
        .playlist(&st::SereneId(id.clone()))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(p.name, "Lo-fi");
    assert!(
        unfinished(&core).await.is_empty(),
        "nothing left to carry on"
    );
}

#[tokio::test]
async fn songs_being_added_when_the_app_closed_are_not_added_twice() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_folder("twice");
    let lib = core.services.library.clone();
    let p = lib.create_playlist("x", None).await.unwrap();
    let ids: Vec<st::SereneId> = data::LATE_NIGHT_TRACKS
        .iter()
        .map(|i| st::SereneId((*i).into()))
        .collect();
    let mut job = Job {
        playlist_id: p.id.0.clone(),
        adding: ids.clone(),
        ..Default::default()
    };
    finish_adding(&core, &mut job).await.unwrap();
    assert_eq!(in_playlist(lib.as_ref(), &p.id.0).await, 5);
    job.adding = ids;
    finish_adding(&core, &mut job).await.unwrap();
    assert_eq!(in_playlist(lib.as_ref(), &p.id.0).await, 5);
}

#[tokio::test]
async fn no_signal_waits_instead_of_losing_songs() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_folder("signal");
    *core.network.write() = st::NetworkKind::None;
    let batch = songs(&core, 5).await;
    let waited = std::sync::atomic::AtomicBool::new(false);
    let left = AtomicU32::new(0);
    let back = core.clone();
    let found = look_up(&core, &batch, &left, |_, _, waiting| {
        if waiting {
            waited.store(true, std::sync::atomic::Ordering::SeqCst);
            *back.network.write() = st::NetworkKind::Wifi;
        }
    })
    .await
    .unwrap();
    assert!(waited.into_inner());
    assert!(found.iter().all(|f| matches!(f, Ok(Some(_)))), "{found:?}");
}
