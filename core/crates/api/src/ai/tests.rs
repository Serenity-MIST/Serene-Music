use super::client::{self, TEST_BASE, json_in};
use super::keys;
use crate::ai_api::*;
use crate::models::PlaybackUpdateKind;
use crate::tests::{LOCK, fresh};
use crate::{logging, secrets_api, state};
use serde_json::json;
use serene_types as st;
use serene_types::fakes::data;
use serene_types::traits::Catalog;
use std::time::Duration;
use wiremock::matchers::{header, method, path, path_regex};
use wiremock::{Mock, MockServer, ResponseTemplate};

const PHONE_KEY: &str = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=";

fn new_key(provider: AiProvider, key: &str) -> NewAiKey {
    NewAiKey {
        provider,
        key: key.into(),
        model: None,
        base_url: None,
        paid: false,
        daily_limit: 0,
        online: false,
    }
}

async fn setup() -> (std::sync::Arc<state::Core>, MockServer) {
    let core = fresh();
    ai_set_device_key(PHONE_KEY.into()).await.unwrap();
    let server = MockServer::start().await;
    *TEST_BASE.write() = Some(server.uri());
    (core, server)
}

fn gemini_says(text: &str) -> ResponseTemplate {
    ResponseTemplate::new(200).set_body_json(json!({
        "candidates": [{ "content": { "parts": [{ "text": text }] } }]
    }))
}

async fn gemini(server: &MockServer, key: &str, answer: ResponseTemplate) {
    Mock::given(method("POST"))
        .and(path_regex("generateContent$"))
        .and(header("x-goog-api-key", key))
        .respond_with(answer)
        .mount(server)
        .await;
}

async fn claude(server: &MockServer, text: &str) {
    Mock::given(method("POST"))
        .and(path_regex("/v1/messages$"))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_json(json!({ "content": [{ "type": "text", "text": text }] })),
        )
        .mount(server)
        .await;
}

#[tokio::test]
async fn keys_are_encrypted_ordered_and_at_most_three() {
    let _l = LOCK.lock().await;
    let (core, _server) = setup().await;
    let a = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    let b = ai_add_key(new_key(AiProvider::Claude, "claude-secret-2222"))
        .await
        .unwrap();
    assert_eq!(a.hint, "…1111");
    assert!(
        ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
            .await
            .is_err()
    );
    let mut other = new_key(AiProvider::Other, "other-secret-3333");
    other.model = Some("some-model".into());
    other.base_url = Some("http://plain.example".into());
    assert!(ai_add_key(other.clone()).await.is_err(), "http is refused");
    other.base_url = Some("https://ai.example/v1/".into());
    let c = ai_add_key(other).await.unwrap();
    assert_eq!(c.label, "ai.example");
    assert!(
        ai_add_key(new_key(AiProvider::OpenAi, "openai-secret-4444"))
            .await
            .is_err()
    );

    ai_reorder_keys(vec![c.id.clone(), a.id.clone(), b.id.clone()])
        .await
        .unwrap();
    let ids: Vec<String> = ai_keys().await.unwrap().into_iter().map(|k| k.id).collect();
    assert_eq!(ids, [c.id, a.id.clone(), b.id]);

    let lib = &core.services.library;
    let kept = lib.device_setting("ai.keys.device").await.unwrap().unwrap();
    assert!(!kept.to_string().contains("secret"), "never in plain text");
    assert!(
        lib.setting(keys::ONLINE).await.unwrap().is_none(),
        "never synced"
    );
    assert!(!logging::redact("oops gemini-secret-1111").contains("secret"));

    ai_remove_key(a.id).await.unwrap();
    assert_eq!(ai_keys().await.unwrap().len(), 2);
}

#[tokio::test]
async fn a_key_on_the_account_needs_the_passphrase_once_per_phone() {
    let _l = LOCK.lock().await;
    let (core, _server) = setup().await;
    let mut k = new_key(AiProvider::Gemini, "gemini-secret-1111");
    k.online = true;
    assert!(ai_add_key(k.clone()).await.is_err(), "no passphrase yet");
    secrets_api::set_up_secrets("correct horse".into())
        .await
        .unwrap();
    let k = ai_add_key(k).await.unwrap();
    let lib = core.services.library.clone();
    let synced = lib.setting(keys::ONLINE).await.unwrap().unwrap();
    assert!(!synced.to_string().contains("gemini-secret"));

    // After a restart the phone's own copy is enough.
    core.services.secrets.lock();
    assert!(!ai_keys().await.unwrap()[0].locked);
    // Another phone has no copy: locked until the passphrase is typed.
    lib.set_device_setting("ai.keys.copies", &json!({}))
        .await
        .unwrap();
    assert!(ai_keys().await.unwrap()[0].locked);
    secrets_api::unlock_secrets("correct horse".into())
        .await
        .unwrap();
    core.services.secrets.lock();
    assert!(!ai_keys().await.unwrap()[0].locked);

    // A new passphrase must still open it.
    secrets_api::unlock_secrets("correct horse".into())
        .await
        .unwrap();
    secrets_api::change_passphrase("correct horse".into(), "battery staple".into())
        .await
        .unwrap();
    lib.set_device_setting("ai.keys.copies", &json!({}))
        .await
        .unwrap();
    assert!(!ai_keys().await.unwrap()[0].locked);

    ai_set_online(k.id.clone(), false).await.unwrap();
    assert_eq!(lib.setting(keys::ONLINE).await.unwrap().unwrap(), json!([]));
    assert!(!ai_keys().await.unwrap()[0].online);
    ai_set_online(k.id.clone(), true).await.unwrap();
    ai_remove_key(k.id).await.unwrap();
    assert_eq!(lib.setting(keys::ONLINE).await.unwrap().unwrap(), json!([]));
    assert!(ai_keys().await.unwrap().is_empty());
}

#[tokio::test]
async fn one_passphrase_opens_every_key_and_holds_until_lock_now() {
    let _l = LOCK.lock().await;
    let (core, _server) = setup().await;
    let (s, lib) = (&core.services, core.services.library.clone());
    secrets_api::set_up_secrets("correct horse".into())
        .await
        .unwrap();
    for (p, secret) in [
        (AiProvider::Gemini, "gemini-secret-1111"),
        (AiProvider::OpenAi, "openai-secret-2222"),
        (AiProvider::Claude, "claude-secret-3333"),
    ] {
        let mut k = new_key(p, secret);
        k.online = true;
        ai_add_key(k).await.unwrap();
    }
    let locked = || async { ai_keys().await.unwrap().iter().filter(|k| k.locked).count() };

    // A second phone: the keys came with the sync, nothing typed yet.
    secrets_api::lock_secrets().await.unwrap();
    lib.set_device_setting("ai.keys.copies", &json!({}))
        .await
        .unwrap();
    assert_eq!(locked().await, 3);
    secrets_api::unlock_secrets("correct horse".into())
        .await
        .unwrap();
    assert_eq!(locked().await, 0, "one passphrase, once");

    // The app restarts: memory is gone, the kept key opens it again.
    let kept = lib
        .device_setting(secrets_api::KEPT)
        .await
        .unwrap()
        .unwrap();
    let raw = s.secrets.kept_key().unwrap();
    assert!(!kept.to_string().contains(&raw), "encrypted on the phone");
    assert!(!kept.to_string().contains("correct horse"));
    assert!(!logging::redact(&format!("oops {raw}")).contains(&raw));
    assert!(
        lib.setting(secrets_api::KEPT).await.unwrap().is_none(),
        "never synced"
    );
    s.secrets.lock();
    ai_set_device_key(PHONE_KEY.into()).await.unwrap();
    assert!(secrets_api::secrets_unlocked().await.unwrap());

    // Lock now holds over restarts.
    secrets_api::lock_secrets().await.unwrap();
    ai_set_device_key(PHONE_KEY.into()).await.unwrap();
    assert!(!secrets_api::secrets_unlocked().await.unwrap());

    // Signing out forgets it as well.
    secrets_api::unlock_secrets("correct horse".into())
        .await
        .unwrap();
    crate::sync_api::sign_out().await.unwrap();
    ai_set_device_key(PHONE_KEY.into()).await.unwrap();
    assert!(!secrets_api::secrets_unlocked().await.unwrap());
}

#[tokio::test]
async fn a_passphrase_changed_on_another_phone_is_asked_for_again() {
    let _l = LOCK.lock().await;
    let (core, _server) = setup().await;
    let (s, lib) = (&core.services, core.services.library.clone());
    secrets_api::set_up_secrets("correct horse".into())
        .await
        .unwrap();
    let mut k = new_key(AiProvider::Gemini, "gemini-secret-1111");
    k.online = true;
    ai_add_key(k).await.unwrap();

    // The other phone's new passphrase arrives with a sync, while this one runs.
    let other = serene_types::fakes::FakeSecrets::new(lib.clone());
    use serene_types::traits::Secrets;
    other
        .change_passphrase("correct horse", "battery staple")
        .await
        .unwrap();
    assert!(!secrets_api::secrets_unlocked().await.unwrap());
    assert!(
        lib.device_setting(secrets_api::KEPT)
            .await
            .unwrap()
            .unwrap()
            .is_null()
    );

    // The same found out at a start: dropped once, no loop.
    secrets_api::unlock_secrets("battery staple".into())
        .await
        .unwrap();
    other
        .change_passphrase("battery staple", "purple lantern")
        .await
        .unwrap();
    s.secrets.lock();
    ai_set_device_key(PHONE_KEY.into()).await.unwrap();
    assert!(!secrets_api::secrets_unlocked().await.unwrap());
    assert!(
        lib.device_setting(secrets_api::KEPT)
            .await
            .unwrap()
            .unwrap()
            .is_null()
    );

    // The key was left under a passphrase nobody has now. This phone still has
    // its copy and puts it under the one passphrase.
    secrets_api::unlock_secrets("purple lantern".into())
        .await
        .unwrap();
    lib.set_device_setting("ai.keys.copies", &json!({}))
        .await
        .unwrap();
    assert!(!ai_keys().await.unwrap()[0].locked);
}

#[tokio::test]
async fn the_next_key_takes_over_but_a_paid_one_is_asked_first() {
    let _l = LOCK.lock().await;
    let (_core, server) = setup().await;
    let real = data::sample_tracks().remove(0);
    let answer = json!({
        "action": "playlist", "title": "Mix", "message": "Here you go.",
        "songs": [
            { "title": real.title, "artist": real.artist_display },
            { "title": "A Song Nobody Made", "artist": "No Such Person" },
        ],
    })
    .to_string();
    gemini(&server, "gemini-secret-1111", ResponseTemplate::new(429)).await;
    gemini(&server, "gemini-secret-5555", gemini_says(&answer)).await;
    claude(&server, &format!("Sure!\n```json\n{answer}\n```")).await;

    let err = ask_serene("anything".into(), false).await.unwrap_err();
    assert!(err.to_string().contains("Add an AI key"), "{err}");

    let first = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    let mut paid = new_key(AiProvider::Claude, "claude-secret-2222");
    paid.paid = true;
    let paid = ai_add_key(paid).await.unwrap();

    let r = ask_serene("amapiano for a drive".into(), false)
        .await
        .unwrap();
    assert_eq!(r.kind, AskKind::NeedsPaidOk);
    let r = ask_serene("amapiano for a drive".into(), true)
        .await
        .unwrap();
    assert_eq!(
        (r.kind, r.answered_by.as_str()),
        (AskKind::Playlist, "Claude")
    );
    assert_eq!(r.tracks.len(), 1, "the invented song is left out");
    assert_eq!(r.tracks[0].title, real.title);
    assert_eq!(r.not_found, 1);

    // Paid first in the person's own order: used without asking.
    ai_reorder_keys(vec![paid.id.clone(), first.id.clone()])
        .await
        .unwrap();
    let r = ask_serene("again".into(), false).await.unwrap();
    assert_eq!(r.answered_by, "Claude");

    // A second free key takes over by itself.
    let free = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-5555"))
        .await
        .unwrap();
    ai_reorder_keys(vec![first.id.clone(), free.id, paid.id.clone()])
        .await
        .unwrap();
    let r = ask_serene("again".into(), false).await.unwrap();
    assert_eq!(r.answered_by, "Gemini");

    // The daily limit the person set is kept.
    let used = ai_keys().await.unwrap()[0].used_today;
    assert!(used >= 3, "{used}");
    ai_update_key(first.id, false, used).await.unwrap();
    ask_serene("again".into(), false).await.unwrap();
    assert_eq!(ai_keys().await.unwrap()[0].used_today, used);
}

/// "I have a headache, something soothing" gave songs from the person's own lists.
#[tokio::test]
async fn songs_the_person_already_has_only_fill_up_a_short_list() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    let lib = core.services.library.clone();
    let songs = data::sample_tracks();
    let plays = songs.len();
    assert!(plays >= 12);

    // Enough new songs: the known ones are left out, the order stays.
    let known = songs[..3].iter().map(|t| t.id.clone()).collect();
    let new = super::ask::new_first(songs.clone(), &known);
    assert_eq!(new, songs[3..].to_vec());
    // Too few: known ones fill it up, after the new ones.
    let known = songs[2..].iter().map(|t| t.id.clone()).collect();
    let few = super::ask::new_first(songs.clone(), &known);
    assert_eq!(few, songs[..8].to_vec());

    // A liked song and one in a playlist are known.
    lib.like_track(&songs[0].id).await.unwrap();
    let list = lib.create_playlist("Mine", None).await.unwrap();
    lib.add_to_playlist(&list.id, &[songs[1].id.clone()], st::InsertAt::End)
        .await
        .unwrap();
    let known = super::ask::known(&core.services).await;
    assert!(known.contains(&songs[0].id) && known.contains(&songs[1].id));

    // Asked for their own songs: those are what they get.
    let answer = json!({
        "action": "playlist", "title": "Yours", "message": "Your songs.", "own_songs": true,
        "songs": songs.iter().map(|t| json!({ "title": t.title, "artist": t.artist_display })).collect::<Vec<_>>(),
    });
    gemini(
        &server,
        "gemini-secret-1111",
        gemini_says(&answer.to_string()),
    )
    .await;
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    let r = ask_serene("my favourites".into(), false).await.unwrap();
    assert_eq!(r.tracks.len(), plays);
}

#[tokio::test]
async fn one_service_that_cannot_be_reached_does_not_stop_the_next_key() {
    let _l = LOCK.lock().await;
    let (_core, server) = setup().await;
    gemini(
        &server,
        "gemini-secret-5555",
        gemini_says(r#"{"action":"none","message":"Hi"}"#),
    )
    .await;
    let mut dead = new_key(AiProvider::Other, "other-secret-9999");
    dead.base_url = Some("https://127.0.0.1:9".into());
    dead.model = Some("any".into());
    let dead = ai_add_key(dead).await;
    assert!(dead.is_ok(), "{dead:?}");
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-5555"))
        .await
        .unwrap();
    let r = ask_serene("hello".into(), false).await.unwrap();
    assert_eq!(r.answered_by, "Gemini");
}

#[tokio::test]
async fn a_model_without_the_quick_switch_is_asked_the_plain_way() {
    let _l = LOCK.lock().await;
    let (_core, server) = setup().await;
    Mock::given(method("POST"))
        .and(wiremock::matchers::body_string_contains("thinkingLevel"))
        .respond_with(ResponseTemplate::new(400).set_body_json(json!({
            "error": { "message": "Thinking level is not supported for this model." }
        })))
        .with_priority(1)
        .expect(1)
        .mount(&server)
        .await;
    gemini(&server, "gemini-secret-1111", gemini_says("OK")).await;
    let k = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    assert_eq!(ai_test_key(k.id).await.unwrap(), "Gemini works.");
}

#[tokio::test]
async fn an_overloaded_service_is_asked_again_then_its_lighter_model() {
    let _l = LOCK.lock().await;
    let (_core, server) = setup().await;
    // Busy once, then fine.
    Mock::given(method("POST"))
        .and(path("/v1beta/models/gemini-flash-latest:generateContent"))
        .and(header("x-goog-api-key", "gemini-secret-1111"))
        .respond_with(ResponseTemplate::new(503))
        .up_to_n_times(1)
        .with_priority(1)
        .mount(&server)
        .await;
    gemini(&server, "gemini-secret-1111", gemini_says("OK")).await;
    let k = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    assert_eq!(ai_test_key(k.id).await.unwrap(), "Gemini works.");

    // The usual model stays busy: the lighter one answers.
    gemini(&server, "gemini-secret-5555", ResponseTemplate::new(503)).await;
    Mock::given(method("POST"))
        .and(path(
            "/v1beta/models/gemini-flash-lite-latest:generateContent",
        ))
        .and(header("x-goog-api-key", "gemini-secret-5555"))
        .respond_with(gemini_says("OK"))
        .with_priority(1)
        .mount(&server)
        .await;
    let k = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-5555"))
        .await
        .unwrap();
    assert_eq!(ai_test_key(k.id).await.unwrap(), "Gemini works.");

    // Busy all the way: the person is told whose fault it is.
    Mock::given(method("POST"))
        .and(path_regex("/v1/messages$"))
        .respond_with(ResponseTemplate::new(529))
        .mount(&server)
        .await;
    let k = ai_add_key(new_key(AiProvider::Claude, "claude-secret-2222"))
        .await
        .unwrap();
    let err = ai_test_key(k.id).await.unwrap_err().to_string();
    assert!(err.contains("overloaded"), "{err}");
}

const USUAL: &str = "/v1beta/models/gemini-flash-latest:generateContent";
const LIGHTER: &str = "/v1beta/models/gemini-flash-lite-latest:generateContent";

/// The first `times` questions to `model` get `answer`.
async fn model_says(server: &MockServer, model: &str, times: u64, answer: ResponseTemplate) {
    Mock::given(method("POST"))
        .and(path(model))
        .respond_with(answer)
        .up_to_n_times(times)
        .mount(server)
        .await;
}

async fn asked(server: &MockServer, model: &str) -> usize {
    let all = server.received_requests().await.unwrap();
    all.iter().filter(|r| r.url.path() == model).count()
}

/// One question with `ms` to answer it: the answer, or why there is none.
async fn question(core: &state::Core, ms: u64) -> Result<String, String> {
    let limit = Duration::from_millis(ms);
    let began = std::time::Instant::now();
    let got = client::ask(&core.services, "s", "u", false, client::Pay::Never, limit).await;
    assert!(began.elapsed() < limit + Duration::from_millis(500));
    match got.unwrap() {
        client::Asked::Got(a) => Ok(a.text),
        client::Asked::Failed(why) => Err(why),
        _ => panic!("no usable key"),
    }
}

fn hangs() -> ResponseTemplate {
    gemini_says("too late").set_delay(Duration::from_secs(30))
}

/// The 24 Dec 2026 log: busy, then a second try that hung for all 45 s.
#[tokio::test]
async fn a_try_that_hangs_leaves_time_for_the_lighter_model() {
    let _l = LOCK.lock().await;
    for busy_first in [true, false] {
        let (core, server) = setup().await;
        if busy_first {
            model_says(&server, USUAL, 1, ResponseTemplate::new(503)).await;
        }
        model_says(&server, USUAL, 9, hangs()).await;
        model_says(&server, LIGHTER, 9, gemini_says("light")).await;
        ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
            .await
            .unwrap();
        assert_eq!(question(&core, 1500).await.unwrap(), "light");
        // The model that hung is not asked again.
        assert_eq!(asked(&server, USUAL).await, 1 + usize::from(busy_first));
        assert_eq!(asked(&server, LIGHTER).await, 1);
    }
}

#[tokio::test]
async fn a_long_first_answer_is_waited_for() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    let slow = gemini_says("long").set_delay(Duration::from_millis(1500));
    model_says(&server, USUAL, 1, slow).await;
    let k = ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    assert_eq!(question(&core, 3000).await.unwrap(), "long");
    assert_eq!(asked(&server, LIGHTER).await, 0);
    ai_remove_key(k.id).await.unwrap();

    // No lighter model to fall back on: nearly all the time is the first try's.
    Mock::given(method("POST"))
        .and(path("/v1/messages"))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_json(json!({ "content": [{ "type": "text", "text": "long" }] }))
                .set_delay(Duration::from_millis(1600)),
        )
        .expect(1)
        .mount(&server)
        .await;
    ai_add_key(new_key(AiProvider::Claude, "claude-secret-2222"))
        .await
        .unwrap();
    assert_eq!(question(&core, 2000).await.unwrap(), "long");
}

#[tokio::test]
async fn when_everything_hangs_the_person_is_told_and_a_bad_key_is_not_retried() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    model_says(&server, USUAL, 1, ResponseTemplate::new(503)).await;
    model_says(&server, USUAL, 9, hangs()).await;
    model_says(&server, LIGHTER, 9, hangs()).await;
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    let why = question(&core, 1200).await.unwrap_err();
    assert!(why.contains("overloaded"), "{why}");
    assert_eq!(asked(&server, LIGHTER).await, 1);

    for status in [403, 429] {
        let (core, server) = setup().await;
        model_says(&server, USUAL, 9, ResponseTemplate::new(status)).await;
        ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
            .await
            .unwrap();
        question(&core, 2000).await.unwrap_err();
        assert_eq!(asked(&server, USUAL).await, 1, "{status}");
        assert_eq!(asked(&server, LIGHTER).await, 0, "{status}");
    }
}

#[tokio::test]
async fn testing_a_key_says_what_is_wrong() {
    let _l = LOCK.lock().await;
    let (_core, server) = setup().await;
    gemini(&server, "gemini-good-1111", gemini_says("OK")).await;
    gemini(
        &server,
        "gemini-bad-2222",
        ResponseTemplate::new(400).set_body_string("API key not valid. gemini-bad-2222"),
    )
    .await;
    let good = ai_add_key(new_key(AiProvider::Gemini, "gemini-good-1111"))
        .await
        .unwrap();
    let bad = ai_add_key(new_key(AiProvider::Gemini, "gemini-bad-2222"))
        .await
        .unwrap();
    assert_eq!(ai_test_key(good.id).await.unwrap(), "Gemini works.");
    let err = ai_test_key(bad.id).await.unwrap_err().to_string();
    assert!(err.contains("doesn't accept this key"), "{err}");
    assert!(!err.contains("2222"));
}

#[tokio::test]
async fn the_dj_is_silent_unless_turned_on_and_never_uses_a_paid_key() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    let next = data::sample_tracks().remove(0).id.to_string();
    claude(&server, "\"Here comes a good one.\"").await;
    let mut paid = new_key(AiProvider::Claude, "claude-secret-2222");
    paid.paid = true;
    let k = ai_add_key(paid).await.unwrap();
    assert_eq!(dj_line(None, next.clone()).await.unwrap(), None);
    core.services
        .library
        .set_device_setting("dj_voice", &json!(true))
        .await
        .unwrap();
    assert_eq!(dj_line(None, next.clone()).await.unwrap(), None);
    ai_update_key(k.id, false, 0).await.unwrap();
    assert_eq!(
        dj_line(None, next).await.unwrap().as_deref(),
        Some("Here comes a good one.")
    );
}

#[tokio::test]
async fn an_unsure_match_is_chosen_once_and_remembered() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    gemini(
        &server,
        "gemini-secret-1111",
        gemini_says("{\"n\":0,\"sure\":true}"),
    )
    .await;
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    let t = data::sample_tracks().remove(0);
    let s = &core.services;
    s.library.clear_stream_pick(&t.id).await.unwrap();
    assert!(super::ask::choose_match(s, &t).await.unwrap());
    assert!(s.library.stream_pick(&t.id).await.unwrap().is_some());
    assert!(!super::ask::choose_match(s, &t).await.unwrap());
}

/// A song that only somebody else's upload has, with the real matcher.
async fn uploaded_song(secs: u64) -> (std::sync::Arc<state::Core>, MockServer, st::Track) {
    let mut b = serene_types::fakes::FakeBundle::sample();
    let song = |id: &str, by: &str, secs: u64| st::ProviderTrack {
        id: id.into(),
        title: "Ukufa".into(),
        artists: vec![st::ProviderArtistRef {
            id: None,
            name: by.into(),
            mbid: None,
        }],
        duration_ms: Some(secs * 1000),
        ..Default::default()
    };
    b.runtime
        .add_upload(data::PLUGIN_TEST_SOURCE, song("up-1", "Zulu Hits", secs));
    b.services.matcher = std::sync::Arc::new(serene_matcher::StreamMatcher::new(
        b.store.clone(),
        b.store.clone(),
        b.sources.clone(),
        b.catalog.clone(),
    ));
    let t = b
        .catalog
        .ingest_track(&st::ProviderTrackRef {
            plugin_id: data::PLUGIN_DEEZER.into(),
            track: song("dz-1", "uMgqashiyo Ndlovu", 290),
        })
        .await
        .unwrap();
    crate::player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    let core = state::install_for_tests(b.services, crate::tests::config());
    ai_set_device_key(PHONE_KEY.into()).await.unwrap();
    let server = MockServer::start().await;
    *TEST_BASE.write() = Some(server.uri());
    (core, server, t)
}

/// Play the song and wait for what the background look comes to.
async fn play_and_wait(t: &st::Track) -> Option<PlaybackUpdateKind> {
    let mut rx = crate::player::subscribe().unwrap();
    let play = crate::player::play_tracks(vec![t.id.to_string()], 0, None, false);
    assert!(
        play.await.is_err(),
        "no sure match: nothing plays by itself"
    );
    let wait = async {
        loop {
            let u = rx.recv().await.unwrap();
            if matches!(
                u.kind,
                PlaybackUpdateKind::Choices | PlaybackUpdateKind::NowPlaying
            ) {
                assert_eq!(u.track.unwrap().id, t.id.0);
                return u.kind;
            }
        }
    };
    tokio::time::timeout(Duration::from_secs(5), wait)
        .await
        .ok()
}

#[tokio::test]
async fn an_upload_the_ai_is_sure_of_plays_and_only_names_are_sent() {
    let _l = LOCK.lock().await;
    let (core, server, t) = uploaded_song(291).await;
    gemini(
        &server,
        "gemini-secret-1111",
        gemini_says("{\"n\":0,\"sure\":true}"),
    )
    .await;
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    assert_eq!(
        play_and_wait(&t).await,
        Some(PlaybackUpdateKind::NowPlaying)
    );
    let pick = core.services.library.stream_pick(&t.id).await.unwrap();
    assert_eq!(pick.unwrap().1, "up-1");
    let sent = server.received_requests().await.unwrap();
    let sent = String::from_utf8(sent[0].body.clone()).unwrap();
    for wanted in ["Ukufa", "uMgqashiyo Ndlovu", "Zulu Hits", "291"] {
        assert!(sent.contains(wanted), "{sent}");
    }
    for private in ["up-1", t.id.as_str(), data::PLUGIN_TEST_SOURCE] {
        assert!(!sent.contains(private), "{sent}");
    }
}

#[tokio::test]
async fn an_unsure_ai_leaves_the_choice_to_the_person_and_is_asked_once() {
    let _l = LOCK.lock().await;
    let (core, server, t) = uploaded_song(291).await;
    gemini(
        &server,
        "gemini-secret-1111",
        gemini_says("{\"n\":0,\"sure\":false}"),
    )
    .await;
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    assert_eq!(play_and_wait(&t).await, Some(PlaybackUpdateKind::Choices));
    // After a restart of the app it is still not asked again.
    super::ask::forget_asked();
    assert_eq!(play_and_wait(&t).await, Some(PlaybackUpdateKind::Choices));
    assert_eq!(server.received_requests().await.unwrap().len(), 1);
    // The person chooses: the silent song starts.
    let list = crate::player::stream_candidates(t.id.to_string())
        .await
        .unwrap();
    crate::player::pick_stream(
        t.id.to_string(),
        list[0].plugin_id.clone(),
        list[0].source_ref.clone(),
    )
    .await
    .unwrap();
    let now = core.player.lock().current_stream.clone();
    assert_eq!(now.unwrap().source_ref, "up-1");
}

#[tokio::test]
async fn without_a_key_the_choices_are_still_shown() {
    let _l = LOCK.lock().await;
    let (_core, server, t) = uploaded_song(291).await;
    assert_eq!(play_and_wait(&t).await, Some(PlaybackUpdateKind::Choices));
    assert!(server.received_requests().await.unwrap().is_empty());
}

#[tokio::test]
async fn a_sure_ai_is_not_believed_when_the_length_is_far_off() {
    let _l = LOCK.lock().await;
    let (_core, server, t) = uploaded_song(420).await;
    gemini(
        &server,
        "gemini-secret-1111",
        gemini_says("{\"n\":0,\"sure\":true}"),
    )
    .await;
    ai_add_key(new_key(AiProvider::Gemini, "gemini-secret-1111"))
        .await
        .unwrap();
    assert_eq!(play_and_wait(&t).await, Some(PlaybackUpdateKind::Choices));
    assert_eq!(server.received_requests().await.unwrap().len(), 1);
}

#[tokio::test]
async fn the_story_works_without_an_ai() {
    let _l = LOCK.lock().await;
    let (_core, _server) = setup().await;
    match music_story(None, false).await {
        Ok(r) => {
            assert!(r.message.contains("You listened for"), "{}", r.message);
            assert!(r.answered_by.is_empty());
        }
        Err(e) => assert!(e.to_string().contains("nothing to tell"), "{e}"),
    }
}

#[test]
fn json_is_found_in_a_wordy_answer() {
    assert_eq!(json_in("Here: ```json\n{\"a\":1}\n``` ok").unwrap()["a"], 1);
    assert!(json_in("no").is_none());
    assert!(json_in("} {").is_none());
}

#[tokio::test]
async fn a_passphrase_change_that_was_cut_off_is_finished_at_the_next_start() {
    use serene_types::traits::Secrets;
    let _l = LOCK.lock().await;
    let (core, _server) = setup().await;
    let (s, lib) = (&core.services, core.services.library.clone());
    secrets_api::set_up_secrets("correct horse".into())
        .await
        .unwrap();
    let mut k = new_key(AiProvider::Gemini, "gemini-secret-1111");
    k.online = true;
    ai_add_key(k).await.unwrap();
    // The app closed right after the new passphrase was saved.
    let changing = json!({
        "old_params": lib.setting("secrets.kdf").await.unwrap().unwrap(),
        "old_passphrase": keys::seal("correct horse").unwrap(),
    });
    lib.set_device_setting(secrets_api::CHANGING, &changing)
        .await
        .unwrap();
    serene_types::fakes::FakeSecrets::new(lib.clone())
        .change_passphrase("correct horse", "battery staple")
        .await
        .unwrap();
    s.secrets.lock();
    lib.set_device_setting("ai.keys.copies", &json!({}))
        .await
        .unwrap();
    secrets_api::unlock_secrets("battery staple".into())
        .await
        .unwrap();
    lib.set_device_setting("ai.keys.copies", &json!({}))
        .await
        .unwrap();
    assert!(!ai_keys().await.unwrap()[0].locked);
    let left = lib.device_setting(secrets_api::CHANGING).await.unwrap();
    assert!(left.unwrap().is_null(), "the old passphrase is not kept");
}

/// With another free key ready, an overloaded service gets one try only.
#[tokio::test]
async fn an_overloaded_service_gives_way_to_the_next_free_key_at_once() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    gemini(&server, "gemini-secret-1111", ResponseTemplate::new(503)).await;
    claude(&server, "hello").await;
    for k in [
        new_key(AiProvider::Gemini, "gemini-secret-1111"),
        new_key(AiProvider::Claude, "claude-secret-2222"),
    ] {
        ai_add_key(k).await.unwrap();
    }
    assert_eq!(question(&core, 5_000).await, Ok("hello".into()));
    assert_eq!(asked(&server, USUAL).await, 1);
    assert_eq!(asked(&server, LIGHTER).await, 0);
}

/// The next key fails too: the overloaded one still gets its lighter model.
#[tokio::test]
async fn an_overloaded_service_is_asked_again_when_no_other_key_answers() {
    let _l = LOCK.lock().await;
    let (core, server) = setup().await;
    model_says(&server, USUAL, 99, ResponseTemplate::new(503)).await;
    model_says(&server, LIGHTER, 99, gemini_says("hello")).await;
    Mock::given(method("POST"))
        .and(path_regex("/v1/messages$"))
        .respond_with(ResponseTemplate::new(429))
        .mount(&server)
        .await;
    for k in [
        new_key(AiProvider::Gemini, "gemini-secret-1111"),
        new_key(AiProvider::Claude, "claude-secret-2222"),
    ] {
        ai_add_key(k).await.unwrap();
    }
    assert_eq!(question(&core, 5_000).await, Ok("hello".into()));
    assert_eq!(asked(&server, LIGHTER).await, 1);
}

/// iTunes allows few questions a minute: it is kept for the songs the other
/// sources do not have, and still asked when it is the only one.
#[test]
fn itunes_is_asked_last() {
    let ids = |l: &[&str]| l.iter().map(|x| x.to_string()).collect::<Vec<_>>();
    assert_eq!(
        super::ask::asked_in_turn(ids(&["serene.itunes", "serene.deezer", "serene.dlp"])),
        (
            ids(&["serene.deezer", "serene.dlp"]),
            ids(&["serene.itunes"])
        )
    );
    assert_eq!(
        super::ask::asked_in_turn(ids(&["serene.itunes"])),
        (ids(&["serene.itunes"]), vec![])
    );
}

#[tokio::test]
async fn the_first_source_that_has_the_song_wins_over_slow_and_failing_ones() {
    let ids: Vec<st::PluginId> = ["fails", "none", "poor", "quick", "slow"]
        .map(String::from)
        .to_vec();
    let track = |title: &str| st::Track {
        title: title.into(),
        ..Default::default()
    };
    let began = std::time::Instant::now();
    let got = super::ask::first_good(&ids, Duration::from_secs(5), |id| async move {
        match id.as_str() {
            "fails" => Err(st::SereneError::Network("down".into())),
            "none" => Ok(None),
            "poor" => Ok(Some((track("poor"), 0.3))),
            "quick" => {
                tokio::time::sleep(Duration::from_millis(50)).await;
                Ok(Some((track("quick"), 0.9)))
            }
            _ => {
                tokio::time::sleep(Duration::from_secs(30)).await;
                Ok(Some((track("slow"), 1.0)))
            }
        }
    })
    .await;
    assert_eq!(got.unwrap().title, "quick");
    assert!(began.elapsed() < Duration::from_secs(2));
}
