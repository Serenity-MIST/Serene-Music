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
            carry_on(&core, job, songs, false, &emit).await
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
    crate::player::PROBE_OVERRIDE.store(2, std::sync::atomic::Ordering::SeqCst);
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
    crate::player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    assert!(waited.into_inner());
    assert!(found.iter().all(|f| matches!(f, Ok(Some(_)))), "{found:?}");

    // The app still says "none" while the internet works: no waiting.
    *core.network.write() = st::NetworkKind::None;
    let found = look_up(&core, &batch, &left, |_, _, waiting| {
        assert!(!waiting, "waited for an internet that works");
    })
    .await
    .unwrap();
    assert!(found.iter().all(|f| matches!(f, Ok(Some(_)))), "{found:?}");
}

const HEAD: &str = "Track URI,ISRC,Track Name,Album Name,Artist Name(s),Release Date,Duration (ms),Popularity,Explicit,Added By,Added At,Genres,Record Label\n";

/// The rows exportify.net writes.
fn exportify(songs: &[st::ImportedTrack]) -> String {
    let mut csv = String::from(HEAD);
    for s in songs {
        csv += &format!(
            "spotify:track:{},{},\"{}\",\"A\",\"{}\",2020,1000,5,false,me,2024-01-01,\"\",\"L\"\n",
            s.position,
            s.isrc.clone().unwrap_or_default(),
            s.title,
            s.artists.join(";")
        );
    }
    csv
}

fn zip_of(path: &std::path::Path, files: &[(&str, String)]) -> String {
    use std::io::Write;
    let mut z = zip::ZipWriter::new(std::fs::File::create(path).unwrap());
    for (name, text) in files {
        z.start_file(*name, zip::write::SimpleFileOptions::default())
            .unwrap();
        z.write_all(text.as_bytes()).unwrap();
    }
    z.finish().unwrap();
    path.to_string_lossy().into_owned()
}

#[test]
fn a_comma_in_an_artist_name_is_kept() {
    let text = format!(
        "{HEAD}spotify:track:1,US1,\"See You Again\",\"FB\",\"Tyler, The Creator;Kali Uchis\",2017,180000,1,true,me,x,\"\",\"\"\n\
         spotify:track:2,US2,\"EARFQUAKE\",\"IGOR\",\"Tyler, The Creator\",2019,190000,1,true,me,x,\"\",\"\"\n\
         ,,\"undefined\",\"undefined\",\"undefined\",,,,,me,x,\"\",\"undefined\"\n"
    );
    let p = read_csv("a.csv", &text).unwrap();
    assert_eq!(
        p.tracks.len(),
        2,
        "a song Spotify no longer has is left out"
    );
    assert_eq!(p.tracks[0].artists, ["Tyler, The Creator", "Kali Uchis"]);
    assert_eq!(p.tracks[1].artists, ["Tyler, The Creator"]);
}

#[tokio::test]
async fn the_chosen_playlists_of_a_zip_are_imported_one_after_the_other() {
    let _l = LOCK.lock().await;
    let (core, dir) = core_with_folder("zip");
    let lib = core.services.library.clone();
    let all = songs(&core, 40).await;
    let path = zip_of(
        &dir.join("spotify_playlists.zip"),
        &[
            ("Liked_Songs.csv", exportify(&all[..3])),
            ("Ngoma_yethu.csv", exportify(&all)),
            ("Not_wanted.csv", exportify(&all[..1])),
            ("Empty.csv", HEAD.into()),
            ("readme.txt", "hello".into()),
        ],
    );
    let seen = zipped_playlists(path.clone()).await.unwrap();
    let names: Vec<_> = seen.iter().map(|p| (p.title.as_str(), p.songs)).collect();
    assert_eq!(
        names,
        [
            ("Liked Songs (Spotify)", 3),
            ("Ngoma yethu", 40),
            ("Not wanted", 1)
        ]
    );

    let files = vec!["Liked_Songs.csv".to_string(), "Ngoma_yethu.csv".into()];
    assert_eq!(start_zip(&core, path.clone(), files).await.unwrap(), 2);
    std::fs::remove_file(&path).unwrap(); // not needed any more
    let waiting = running_imports().await.unwrap();
    assert_eq!(waiting.len(), 2);
    assert!(waiting.iter().all(|r| r.queued));

    resume_all(&core).await;
    for (r, n) in waiting.iter().zip([3, 40]) {
        assert_eq!(in_playlist(lib.as_ref(), &r.playlist_id).await, n);
    }
    assert!(running_imports().await.unwrap().is_empty());
    assert!(unfinished(&core).await.is_empty());
}

#[tokio::test]
async fn a_file_that_is_no_zip_says_so() {
    let dir = std::env::temp_dir().join(format!("serene-nozip-{}", std::process::id()));
    std::fs::write(&dir, "not a zip").unwrap();
    let e = zipped_playlists(dir.to_string_lossy().into_owned())
        .await
        .unwrap_err();
    assert!(e.to_string().contains("not a zip"), "{e}");
}

#[test]
fn spotifys_own_data_download_is_read() {
    let dir = std::env::temp_dir().join(format!("serene-spotify-{}", std::process::id()));
    let lists = r#"{"playlists":[
        {"name":"Empty","items":[]},
        {"name":"Maskandi","items":[
          {"track":{"trackName":"Ukufa","artistName":"Mgqashiyo Ndlovu","albumName":"A","trackUri":"spotify:track:1"},"episode":null},
          {"track":null,"episode":{"episodeName":"x"}}]},
        {"name":"Two","items":[{"track":{"trackName":"T","artistName":"Tyler, The Creator"}}]}]}"#;
    let liked = r#"{"tracks":[{"artist":"Eve","album":"K","track":"Kaizin","uri":"spotify:track:2"}],"albums":[]}"#;
    let path = zip_of(
        &dir,
        &[
            ("Spotify Account Data/Playlist1.json", lists.into()),
            ("Spotify Account Data/YourLibrary.json", liked.into()),
            ("Spotify Account Data/Userdata.json", "{}".into()),
        ],
    );
    let all = read_zip(&path, None).unwrap();
    let names: Vec<_> = all.iter().map(|(_, p)| p.title.as_str()).collect();
    assert_eq!(names, ["Maskandi", "Two", "Liked Songs (Spotify)"]);
    assert_eq!(all[0].1.tracks.len(), 1);
    assert_eq!(all[1].1.tracks[0].artists, ["Tyler, The Creator"]);
    let one = read_zip(&path, Some(&[all[1].0.clone()])).unwrap();
    assert_eq!(one.len(), 1);
    assert_eq!(one[0].1.title, "Two");
}
#[test]
fn one_damaged_file_or_an_odd_name_costs_no_other_playlist() {
    let dir = std::env::temp_dir().join(format!("serene-badzip-{}", std::process::id()));
    let csv = |song: &str| format!("Track Name,Artist Name(s)\n{song},Somebody\n");
    let path = zip_of(
        &dir,
        &[
            ("gym.csv", csv("One")),
            ("broken.csv", csv("Two")),
            (".csv", csv("Three")),
            ("._gym.csv", csv("Four")),
        ],
    );
    let good = read_zip(&path, None).unwrap();
    let names: Vec<&str> = good.iter().map(|(f, _)| f.as_str()).collect();
    assert_eq!(names, ["gym.csv", "broken.csv", ".csv"]);
    assert!(!good[2].1.title.trim().is_empty(), "it needs a name");

    // Damage what is kept of the second file (right after its name).
    let mut bytes = std::fs::read(&path).unwrap();
    let at = bytes.windows(10).position(|w| w == b"broken.csv").unwrap() + 10;
    bytes[at + 8] ^= 0xff;
    std::fs::write(&path, &bytes).unwrap();
    let left = read_zip(&path, None).unwrap();
    std::fs::remove_file(&dir).unwrap();
    let names: Vec<&str> = left.iter().map(|(f, _)| f.as_str()).collect();
    assert_eq!(names, ["gym.csv", ".csv"]);
}

#[tokio::test]
async fn a_playlist_that_is_there_already_gets_no_copy() {
    let _l = LOCK.lock().await;
    let (core, dir) = core_with_folder("again");
    let lib = core.services.library.clone();
    let all = songs(&core, 5).await;
    let gym = lib.create_playlist("Gym", None).await.unwrap(); // the person's own
    let zip = |files: &[(&str, String)]| zip_of(&dir.join("all.zip"), files);
    let count = || async { lib.playlists().await.unwrap().len() };

    let before = count().await;
    let path = zip(&[
        ("Ngoma_yethu.csv", exportify(&all[..3])),
        ("Gym.csv", exportify(&all[..2])),
    ]);
    let files = vec!["Ngoma_yethu.csv".to_string(), "Gym.csv".into()];
    let seen = zipped_playlists(path.clone()).await.unwrap();
    assert!(seen.iter().all(|p| !p.have && p.missing == p.songs));
    assert_eq!(
        start_zip(&core, path.clone(), files.clone()).await.unwrap(),
        2
    );
    // Asked for again before the songs were found: still no copy.
    assert!(zipped_playlists(path.clone()).await.unwrap()[0].have);
    start_zip(&core, path.clone(), files.clone()).await.unwrap();
    assert_eq!(count().await, before + 2);
    resume_all(&core).await;
    assert_eq!(in_playlist(lib.as_ref(), &gym.id.0).await, 0, "not touched");

    // Later the playlist has grown by two songs.
    let path = zip(&[
        ("Ngoma_yethu.csv", exportify(&all)),
        ("Gym.csv", exportify(&all[..2])),
    ]);
    let seen = zipped_playlists(path.clone()).await.unwrap();
    let said: Vec<_> = seen.iter().map(|p| (p.have, p.missing)).collect();
    assert_eq!(said, [(true, 2), (true, 0)]);
    start_zip(&core, path, files).await.unwrap();
    resume_all(&core).await;
    assert_eq!(count().await, before + 2);
    let lists = lib.playlists().await.unwrap();
    let ngoma = lists.iter().find(|p| p.name == "Ngoma yethu").unwrap();
    assert_eq!(in_playlist(lib.as_ref(), &ngoma.id.0).await, 5);

    // The same playlist as a file by itself.
    let file = dir.join("Ngoma_yethu.csv");
    std::fs::write(&file, exportify(&all)).unwrap();
    let from = From::File(file.to_string_lossy().into_owned());
    let (job, left) = begin(&core, from).await.unwrap();
    assert_eq!((job.playlist_id, left.len()), (ngoma.id.0.clone(), 0));
    assert_eq!(count().await, before + 2);
}

#[test]
fn names_are_compared_the_way_exportify_writes_them() {
    assert_eq!(plain_name("Drive: Away?"), plain_name("Drive Away"));
    assert_eq!(plain_name("Phonk "), plain_name("Phonk_"));
    assert_ne!(plain_name("LO-FI"), plain_name("LOFI"));
}

#[tokio::test]
async fn small_playlists_go_first_also_when_they_come_later() {
    let _l = LOCK.lock().await;
    let (core, dir) = core_with_folder("ladder");
    let lib = core.services.library.clone();
    let all = songs(&core, 200).await;
    let path = zip_of(
        &dir.join("all.zip"),
        &[
            ("Huge.csv", exportify(&all)),
            ("Middle.csv", exportify(&all[..30])),
            ("Small.csv", exportify(&all[..2])),
            ("Later.csv", exportify(&all[..4])),
        ],
    );
    let ask = |names: &[&str]| {
        let files = names.iter().map(|n| format!("{n}.csv")).collect();
        start_zip(&core, path.clone(), files)
    };
    ask(&["Huge", "Middle", "Small"]).await.unwrap();
    let mut ids = BTreeMap::new();
    for p in lib.playlists().await.unwrap() {
        ids.insert(p.name.clone(), p.id.0.clone());
    }
    let have = |name: &'static str| {
        let (lib, id) = (lib.clone(), ids[name].clone());
        async move { in_playlist(lib.as_ref(), &id).await }
    };

    let mut work = Box::pin(resume_all(&core));
    // Until the huge one has begun: the others are full by then.
    let mut huge = 0;
    while huge == 0 {
        tokio::select! {
            biased;
            _ = &mut work => panic!("it was all done before the huge one was seen"),
            _ = tokio::task::yield_now() => {}
        }
        huge = have("Huge").await;
    }
    assert_eq!((have("Small").await, have("Middle").await), (2, 30));

    ask(&["Later"]).await.unwrap();
    let lists = lib.playlists().await.unwrap();
    let later = lists
        .iter()
        .find(|p| p.name == "Later")
        .unwrap()
        .id
        .0
        .clone();
    while in_playlist(lib.as_ref(), &later).await < 4 {
        tokio::select! {
            biased;
            _ = &mut work => break,
            _ = tokio::task::yield_now() => {}
        }
    }
    let then = have("Huge").await;
    assert!(then < 200, "the huge one did not step aside");
    work.await;
    assert_eq!(have("Huge").await, 200, "and it finished after that");
    assert!(unfinished(&core).await.is_empty());
}
