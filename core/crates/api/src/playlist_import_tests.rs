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

/// `n` songs: the fake library's, over and over, each under a name of its own
/// (the ISRC finds it).
async fn songs(core: &Core, n: usize) -> Vec<st::ImportedTrack> {
    let mut out = Vec::new();
    for i in 0..n {
        let id = st::SereneId(data::LATE_NIGHT_TRACKS[i % 5].into());
        let t = core.services.library.track(&id).await.unwrap().unwrap();
        out.push(st::ImportedTrack {
            position: i as u32,
            title: format!("{} (take {i})", t.title),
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
async fn all_songs_show_at_once_and_a_closed_app_carries_on() {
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
    let pid = st::SereneId(id.clone());
    let show = || async {
        let items = lib.playlist_items(&pid).await.unwrap();
        let titles: Vec<String> = items.into_iter().map(|i| i.track.title).collect();
        titles
    };
    let then = show().await;
    assert_eq!(then.len(), 60, "every song shows, found or not");
    let named = then.iter().filter(|t| t.contains("(take")).count();
    assert!((1..=60 - BATCH).contains(&named), "still to find: {named}");
    assert_eq!(then[59], all[59].title, "in the order of the file");
    assert!(running_imports().await.unwrap().is_empty());

    resume_all(&core).await;
    let real = show().await;
    assert_eq!(real.len(), 60);
    for (i, t) in real.iter().enumerate() {
        assert_eq!(
            format!("{t} (take {i})"),
            all[i].title,
            "found, in its place"
        );
    }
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
            // Songs of their own: a song found for one is found for all.
            ("Huge.csv", exportify(&all[36..])),
            ("Middle.csv", exportify(&all[..30])),
            ("Small.csv", exportify(&all[30..32])),
            ("Later.csv", exportify(&all[32..36])),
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
    let found = |id: String| {
        let lib = lib.clone();
        async move {
            let items = lib.playlist_items(&st::SereneId(id)).await.unwrap();
            let real = |i: &&st::PlaylistItem| !i.track.title.contains("(take");
            items.iter().filter(real).count()
        }
    };
    let have = |name: &'static str| found(ids[name].clone());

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
    while found(later.clone()).await < 4 {
        tokio::select! {
            biased;
            _ = &mut work => break,
            _ = tokio::task::yield_now() => {}
        }
    }
    let then = have("Huge").await;
    assert!(then < 164, "the huge one did not step aside");
    work.await;
    assert_eq!(have("Huge").await, 164, "and it finished after that");
    assert!(unfinished(&core).await.is_empty());
}

#[tokio::test]
async fn a_listening_history_is_read_straight_from_its_zip() {
    use crate::history_import_api::{ReadCounts, read_history_zip};
    let dir = std::env::temp_dir().join(format!("serene-history-zip-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let play = |t: &str| {
        format!(
            r#"{{"ts":"2026-05-01T12:30:00Z","master_metadata_track_name":"{t}","master_metadata_album_artist_name":"A","ms_played":200000}}"#
        )
    };
    let folder = "Spotify Extended Streaming History";
    let zip = zip_of(
        &dir.join("my_spotify_data.zip"),
        &[
            (
                &format!("{folder}/Streaming_History_Audio_2025_1.json"),
                format!("[{},{}]", play("One"), play("Two")),
            ),
            (
                &format!("{folder}/Streaming_History_Audio_2026_2.json"),
                format!("[{},", play("Cut off")),
            ),
            (
                &format!("{folder}/Streaming_History_Video_2026.json"),
                "[]".into(),
            ),
            (&format!("{folder}/ReadMeFirst.pdf"), "x".into()),
        ],
    );
    let (mut names, mut plays, mut counts) = (Vec::new(), Vec::new(), ReadCounts::default());
    let done = read_history_zip(&zip, &mut names, &mut plays, &mut counts).unwrap();
    assert_eq!(done, (1, 1), "one read, one damaged");
    assert_eq!(names, ["Streaming_History_Audio_2025_1.json"]);
    let titles: Vec<&str> = plays.iter().map(|p| p.title.as_str()).collect();
    assert_eq!(titles, ["One", "Two"], "nothing of the damaged file");

    let holds = zip_holds(zip).await.unwrap();
    assert_eq!((holds.playlists, holds.history), (false, true));
    let lists = zip_of(&dir.join("lists.zip"), &[("Gym.csv", "x".into())]);
    let holds = zip_holds(lists.clone()).await.unwrap();
    assert_eq!((holds.playlists, holds.history), (true, false));
    let e = read_history_zip(&lists, &mut names, &mut plays, &mut counts).unwrap_err();
    assert_eq!(e.to_string(), "There is no listening history in this zip.");
    std::fs::remove_dir_all(dir).unwrap();
}

/// The real library, not the fake one.
fn core_with_library(name: &str) -> (Arc<Core>, PathBuf) {
    let (core, dir) = core_with_folder(name);
    let mut services = serene_types::fakes::services();
    let db = serene_library::SqliteStore::open_in_memory().unwrap();
    services.library = Arc::new(db);
    state::install_for_tests(services, core.config.clone());
    (state::core().unwrap(), dir)
}

fn from_file(n: usize) -> Vec<st::ImportedTrack> {
    (0..n)
        .map(|i| st::ImportedTrack {
            position: i as u32,
            title: format!("Song {i}"),
            artists: vec![format!("Artist {}", i % 700), "Guest".into()],
            duration_ms: Some(180_000 + i as u64),
            ..Default::default()
        })
        .collect()
}

async fn import_of(
    core: &Arc<Core>,
    tracks: Vec<st::ImportedTrack>,
) -> (Job, Vec<st::ImportedTrack>) {
    let p = st::ImportedPlaylist {
        title: "Mine".into(),
        tracks,
        complete: true,
        ..Default::default()
    };
    make(core, "file".into(), String::new(), p, None)
        .await
        .unwrap()
}

#[tokio::test]
async fn a_long_playlist_is_whole_within_seconds() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_library("long");
    let lib = core.services.library.clone();
    let (job, songs) = import_of(&core, from_file(3_000)).await;
    let started = std::time::Instant::now();
    let (job, rows) = name_songs(&core, job, &songs).await.unwrap();
    let took = started.elapsed();
    eprintln!("3,000 songs in {took:?}");
    assert!(took < Duration::from_secs(40), "took {took:?}");
    assert_eq!((job.named, rows.len()), (3_000, 3_000));
    let pid = st::SereneId(job.playlist_id.clone());
    let items = lib.playlist_items(&pid).await.unwrap();
    assert_eq!(items.len(), 3_000);
    let (first, last) = (&items[0].track, &items[2_999].track);
    assert_eq!(
        (first.title.as_str(), last.title.as_str()),
        ("Song 0", "Song 2999")
    );
    assert_eq!(first.duration_ms, Some(180_000));

    // Asked again: nothing is added twice.
    let (_, again) = name_songs(&core, job, &songs).await.unwrap();
    assert_eq!(again, rows);
    assert_eq!(lib.playlist_items(&pid).await.unwrap().len(), 3_000);
}

#[tokio::test]
async fn a_name_is_swapped_everywhere_and_known_songs_are_not_looked_up() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_library("swap");
    let lib = core.services.library.clone();
    let (job, songs) = import_of(&core, from_file(3)).await;
    let pid = st::SereneId(job.playlist_id.clone());
    let (_, rows) = name_songs(&core, job, &songs).await.unwrap();
    let name = st::SereneId(rows[1].id.clone());
    lib.like_track(&name).await.unwrap();

    let real = st::Track {
        id: st::SereneId::new(),
        title: "Song 1 (Official)".into(),
        ..Default::default()
    };
    lib.upsert_track(&real).await.unwrap();
    swap(&core, &pid, &name, &real.id).await.unwrap();
    let items = lib.playlist_items(&pid).await.unwrap();
    let titles: Vec<&str> = items.iter().map(|i| i.track.title.as_str()).collect();
    assert_eq!(titles, ["Song 0", "Song 1 (Official)", "Song 2"]);
    assert!(lib.is_liked(&real.id).await.unwrap());

    // The next playlist with that song has the real one from the start.
    let (job, songs) = import_of(&core, from_file(2)).await;
    let (_, rows) = name_songs(&core, job, &songs).await.unwrap();
    assert_eq!(
        rows[1],
        Row {
            id: real.id.0,
            found: true
        }
    );
    assert!(!rows[0].found);
}

/// Begun by 1.1.1, which added songs only once they were found.
#[tokio::test]
async fn an_import_begun_by_the_version_before_goes_on() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_library("older");
    let lib = core.services.library.clone();
    let (mut job, songs) = import_of(&core, from_file(5)).await;
    let pid = st::SereneId(job.playlist_id.clone());
    job.done = 2;
    save(&core, &job_path(&core, &pid.0), &job).await;
    let (_, rows) = name_songs(&core, job, &songs).await.unwrap();
    assert_eq!(rows[1], Row::default());
    let items = lib.playlist_items(&pid).await.unwrap();
    let titles: Vec<&str> = items.iter().map(|i| i.track.title.as_str()).collect();
    assert_eq!(titles, ["Song 2", "Song 3", "Song 4"]);
}

/// Two playlists hold recordings of different length under one name.
#[tokio::test]
async fn another_recording_takes_the_place_only_in_its_own_playlist() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_library("versions");
    let lib = core.services.library.clone();
    let mut lists = Vec::new();
    let mut name = st::SereneId::default();
    for _ in 0..2 {
        let (job, songs) = import_of(&core, from_file(1)).await;
        let pid = st::SereneId(job.playlist_id.clone());
        let (_, rows) = name_songs(&core, job, &songs).await.unwrap();
        name = st::SereneId(rows[0].id.clone());
        lists.push(pid);
    }
    lib.like_track(&name).await.unwrap();
    let mut ids = Vec::new();
    for ms in [180_000, 360_000, 181_000] {
        let t = st::Track {
            id: st::SereneId::new(),
            title: format!("Real {ms}"),
            duration_ms: Some(ms),
            ..Default::default()
        };
        lib.upsert_track(&t).await.unwrap();
        ids.push(t.id);
    }
    swap(&core, &lists[0], &name, &ids[0]).await.unwrap();
    swap(&core, &lists[1], &name, &ids[1]).await.unwrap();
    let only = |l: Vec<st::PlaylistItem>| l.into_iter().map(|i| i.track.id).collect::<Vec<_>>();
    let show = |i: usize| lib.playlist_items(&lists[i]);
    assert_eq!(only(show(0).await.unwrap()), [ids[0].clone()]);
    assert_eq!(only(show(1).await.unwrap()), [ids[1].clone()]);
    assert!(lib.is_liked(&ids[0]).await.unwrap());
    assert!(!lib.is_liked(&ids[1]).await.unwrap());
    // Nearly the same length: the same song, it stays.
    swap(&core, &lists[0], &name, &ids[2]).await.unwrap();
    assert_eq!(only(show(0).await.unwrap()), [ids[0].clone()]);
}

#[tokio::test]
async fn names_kept_but_not_put_in_when_the_app_closed_are_put_in() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_library("half");
    let lib = core.services.library.clone();
    let (job, songs) = import_of(&core, from_file(4)).await;
    let id = job.playlist_id.clone();
    // The names were written, the job was not.
    save(&core, &rows_path(&core, &id), &vec![Row::default(); 4]).await;
    name_songs(&core, job, &songs).await.unwrap();
    assert_eq!(in_playlist(lib.as_ref(), &id).await, 4);
}

/// The first songs were found, then the internet went away for good while.
#[tokio::test]
async fn a_lost_signal_never_uses_up_the_tries() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_folder("long-signal");
    let batch = songs(&core, 3).await;
    let left = AtomicU32::new(0);
    crate::player::PROBE_OVERRIDE.store(2, std::sync::atomic::Ordering::SeqCst);
    *core.network.write() = st::NetworkKind::None;
    let waits = std::sync::atomic::AtomicU32::new(0);
    let found = look_up(&core, &batch, &left, |_, _, waiting| {
        if waiting && waits.fetch_add(1, std::sync::atomic::Ordering::SeqCst) > 3 * SOURCE_TRIES {
            crate::player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
        }
    })
    .await;
    crate::player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    assert!(found.unwrap().iter().all(Result::is_ok));
}

#[tokio::test]
async fn an_import_gives_way_to_a_song_being_loaded() {
    let _l = LOCK.lock().await;
    let (core, _dir) = core_with_folder("gives-way");
    let batch = songs(&core, 3).await;
    let left = AtomicU32::new(0);
    let told = AtomicU32::new(0);
    let song = core.song_load();
    let looking = look_up(&core, &batch, &left, |_, _, _| {
        told.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    });
    tokio::pin!(looking);
    let early = tokio::time::timeout(Duration::from_millis(200), &mut looking).await;
    assert!(early.is_err(), "it waits for the song");
    assert_eq!(told.load(std::sync::atomic::Ordering::SeqCst), 0);
    drop(song);
    assert!(looking.await.unwrap().iter().all(Result::is_ok));
}
