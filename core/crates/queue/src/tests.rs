use super::*;
use std::collections::HashSet;

fn ids(prefix: &str, n: usize) -> Vec<SereneId> {
    (0..n)
        .map(|i| SereneId::from(format!("{prefix}{i}")))
        .collect()
}

fn tid(it: &Option<QueueItem>) -> String {
    it.as_ref()
        .map(|x| x.track_id.0.clone())
        .unwrap_or_default()
}

fn upcoming_ids(q: &Queue) -> Vec<String> {
    q.upcoming(usize::MAX)
        .iter()
        .map(|x| x.track_id.0.clone())
        .collect()
}

fn all_ids(q: &Queue) -> Vec<String> {
    q.state()
        .items
        .iter()
        .map(|x| x.track_id.0.clone())
        .collect()
}

/// Play to the end with `next`, returning every track id seen (current first).
fn play_all(q: &Queue) -> Vec<String> {
    let mut out = vec![tid(&q.current())];
    while let Some(it) = q.next() {
        out.push(it.track_id.0);
        assert!(out.len() < 10_000);
    }
    out
}

#[test]
fn set_queue_basics() {
    let q = Queue::with_seed(1);
    assert!(q.current().is_none());
    q.set_queue(vec![], 0, None, false);
    assert!(q.current().is_none());
    assert!(q.next().is_none());
    q.set_queue(ids("t", 4), 99, None, false);
    assert_eq!(tid(&q.current()), "t0");
    q.set_queue(ids("t", 4), 2, None, false);
    assert_eq!(tid(&q.current()), "t2");
    assert_eq!(upcoming_ids(&q), ["t3"]);
}

#[test]
fn shuffle_never_repeats_over_full_pass() {
    for seed in 0..8u64 {
        let q = Queue::with_seed(seed);
        q.set_queue(ids("t", 30), 7, None, true);
        assert_eq!(tid(&q.current()), "t7");
        let seen = play_all(&q);
        assert_eq!(seen.len(), 30);
        assert_eq!(seen.iter().collect::<HashSet<_>>().len(), 30);
        assert_ne!(
            seen,
            (7..30)
                .chain(0..7)
                .map(|i| format!("t{i}"))
                .collect::<Vec<_>>()
        );
    }
}

#[test]
fn shuffle_on_off_keeps_current_and_restores_order() {
    let q = Queue::with_seed(3);
    q.set_queue(ids("t", 20), 5, None, false);
    let original = all_ids(&q);
    q.next();
    q.next();
    assert_eq!(tid(&q.current()), "t7");
    q.set_shuffle(true);
    let st = q.state();
    assert!(st.shuffle && st.shuffle_seed.is_some());
    assert_eq!(tid(&q.current()), "t7");
    assert_eq!(st.original_order.len(), 20);
    // played songs stay behind, upcoming is a permutation of the rest
    let mut up = upcoming_ids(&q);
    up.sort();
    let mut expect: Vec<String> = (8..20).map(|i| format!("t{i}")).collect();
    expect.sort();
    assert_eq!(up, expect);
    q.set_shuffle(false);
    let st = q.state();
    assert!(!st.shuffle && st.original_order.is_empty() && st.shuffle_seed.is_none());
    assert_eq!(tid(&q.current()), "t7");
    assert_eq!(all_ids(&q), original);
    assert_eq!(st.index, 7);
}

#[test]
fn shuffle_keeps_user_items_first_in_order() {
    let q = Queue::with_seed(4);
    q.set_queue(ids("t", 10), 0, None, false);
    q.play_next(ids("p", 2));
    q.add_to_queue(ids("u", 2));
    q.set_shuffle(true);
    let up = upcoming_ids(&q);
    assert_eq!(&up[..4], ["p0", "p1", "u0", "u1"]);
    assert_eq!(up.len(), 13);
    q.set_shuffle(false);
    assert_eq!(upcoming_ids(&q)[..4], ["p0", "p1", "u0", "u1"]);
    assert_eq!(
        &upcoming_ids(&q)[4..],
        &(1..10).map(|i| format!("t{i}")).collect::<Vec<_>>()[..]
    );
}

#[test]
fn shuffle_off_with_user_item_current() {
    let q = Queue::with_seed(5);
    q.set_queue(ids("t", 6), 0, None, true);
    q.play_next(ids("p", 1));
    q.skip_next(); // p0 current
    assert_eq!(tid(&q.current()), "p0");
    q.set_shuffle(false);
    assert_eq!(tid(&q.current()), "p0");
    let st = q.state();
    assert_eq!(st.items.len(), 7);
    // t0 was played, the other five follow in original order
    assert_eq!(st.items[0].track_id.0, "t0");
    assert_eq!(upcoming_ids(&q), ["t1", "t2", "t3", "t4", "t5"]);
}

#[test]
fn repeat_one_all_off() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 3), 0, None, false);
    q.set_repeat(RepeatMode::One);
    assert_eq!(tid(&q.next()), "t0");
    assert_eq!(tid(&q.next()), "t0");
    assert_eq!(tid(&q.skip_next()), "t1");
    assert_eq!(tid(&q.next()), "t1");
    q.set_repeat(RepeatMode::All);
    assert_eq!(tid(&q.next()), "t2");
    assert_eq!(tid(&q.next()), "t0");
    q.set_repeat(RepeatMode::Off);
    q.next();
    q.next();
    assert!(q.next().is_none());
    assert_eq!(tid(&q.current()), "t2");
    assert!(q.skip_next().is_none());
    assert_eq!(q.state().index, 2);
}

#[test]
fn repeat_all_with_shuffle_reshuffles_without_immediate_repeat() {
    for seed in 0..10u64 {
        let q = Queue::with_seed(seed);
        q.set_repeat(RepeatMode::All);
        q.set_queue(ids("t", 6), 0, None, true);
        let first_round: Vec<String> = (0..6)
            .map(|i| {
                let c = tid(&q.current());
                if i < 5 {
                    q.next();
                }
                c
            })
            .collect();
        let last = first_round[5].clone();
        let n = q.next();
        assert_ne!(tid(&n), last);
        let mut round2 = vec![tid(&n)];
        for _ in 0..5 {
            round2.push(tid(&q.next()));
        }
        assert_eq!(round2.iter().collect::<HashSet<_>>().len(), 6);
        assert_eq!(q.state().original_order.len(), 6);
    }
}

#[test]
fn repeat_all_wrap_drops_used_user_items() {
    let q = Queue::with_seed(1);
    q.set_repeat(RepeatMode::All);
    q.set_queue(ids("t", 2), 0, None, false);
    q.play_next(ids("p", 1));
    q.next();
    q.next();
    q.next();
    assert_eq!(all_ids(&q), ["t0", "t1"]);
}

#[test]
fn play_next_and_add_to_queue_ordering() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 4), 1, None, false);
    q.add_to_queue(ids("u", 1));
    q.play_next(ids("a", 1));
    q.play_next(ids("b", 2));
    q.add_to_queue(ids("v", 1));
    assert_eq!(upcoming_ids(&q), ["a0", "b0", "b1", "u0", "v0", "t2", "t3"]);
    let o: Vec<QueueOrigin> = q.upcoming(10).iter().map(|x| x.origin).collect();
    assert_eq!(o[0], QueueOrigin::PlayNext);
    assert_eq!(o[3], QueueOrigin::User);
    assert_eq!(o[5], QueueOrigin::Context);
}

#[test]
fn adding_to_empty_queue_makes_first_current() {
    let q = Queue::with_seed(1);
    q.add_to_queue(ids("u", 2));
    assert_eq!(tid(&q.current()), "u0");
    let q = Queue::with_seed(1);
    q.play_next(ids("p", 1));
    assert_eq!(tid(&q.current()), "p0");
}

#[test]
fn radio_goes_last() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 3), 0, None, false);
    q.append_radio(ids("r", 2));
    q.add_to_queue(ids("u", 1));
    q.play_next(ids("p", 1));
    assert_eq!(upcoming_ids(&q), ["p0", "u0", "t1", "t2", "r0", "r1"]);
    q.set_shuffle(true);
    let up = upcoming_ids(&q);
    assert_eq!(&up[..2], ["p0", "u0"]);
    assert_eq!(&up[4..], ["r0", "r1"]);
    assert_eq!(q.state().original_order.len(), 3);
    q.set_shuffle(false);
    assert_eq!(upcoming_ids(&q), ["p0", "u0", "t1", "t2", "r0", "r1"]);
}

#[test]
fn previous_three_second_rule() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 3), 0, None, false);
    q.next();
    q.next();
    q.set_position(5000);
    assert_eq!(tid(&q.previous(3001)), "t2");
    assert_eq!(q.state().position_ms, 0);
    assert_eq!(tid(&q.previous(3000)), "t1");
    assert_eq!(tid(&q.previous(100)), "t0");
    assert_eq!(tid(&q.previous(100)), "t0");
    assert_eq!(q.state().index, 0);
}

#[test]
fn previous_goes_round_with_repeat_all() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 3), 2, None, false);
    q.set_repeat(RepeatMode::All);
    assert_eq!(tid(&q.skip_next()), "t0");
    assert_eq!(tid(&q.previous(5000)), "t0", "over 3 s restarts the song");
    assert_eq!(tid(&q.previous(1000)), "t2");
    // Shuffled: the next round has a new order, the song just heard comes back.
    q.set_shuffle(true);
    while q.state().index + 1 < 3 {
        q.skip_next();
    }
    let last = tid(&q.current()).to_string();
    q.skip_next();
    assert_eq!(q.state().index, 0);
    assert_eq!(tid(&q.previous(1000)), last);
}

#[test]
fn history_order_cap_and_rule() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 150), 0, None, false);
    for _ in 0..3 {
        q.next();
    }
    assert_eq!(
        q.history(10)
            .iter()
            .map(|x| x.0.clone())
            .collect::<Vec<_>>(),
        ["t2", "t1", "t0"]
    );
    q.previous(0); // does not record
    q.skip_to(10); // records the song left (t2)
    assert_eq!(q.history(1)[0].0, "t2");
    q.skip_to(10); // same index: nothing
    assert_eq!(q.state().history.len(), 4);
    for _ in 0..140 {
        q.next();
    }
    let st = q.state();
    assert_eq!(st.history.len(), HISTORY_CAP);
    assert_eq!(q.history(2).len(), 2);
    assert_eq!(q.history(1)[0], st.history[99]);
}

#[test]
fn history_end_of_queue_records_last_once() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 2), 0, None, false);
    q.next();
    assert!(q.next().is_none());
    assert!(q.next().is_none());
    assert_eq!(q.history(10).len(), 2);
    assert_eq!(q.history(1)[0].0, "t1");
}

#[test]
fn remove_move_clear() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 6), 2, None, false);
    let items = q.state().items;
    // remove current: next becomes current
    q.remove(&items[2].uid);
    assert_eq!(tid(&q.current()), "t3");
    // remove before current: current unchanged
    q.remove(&items[0].uid);
    assert_eq!(tid(&q.current()), "t3");
    // move keeps current
    q.move_item(&items[5].uid, 0);
    assert_eq!(tid(&q.current()), "t3");
    assert_eq!(all_ids(&q), ["t5", "t1", "t3", "t4"]);
    q.move_item(&items[3].uid, 0);
    assert_eq!(tid(&q.current()), "t3");
    q.remove("nope");
    q.clear_upcoming();
    assert_eq!(tid(&q.current()), "t3");
    assert!(q.upcoming(10).is_empty());
    assert_eq!(q.state().items.len(), q.state().index + 1);
}

#[test]
fn remove_last_current_falls_back() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 2), 1, None, false);
    let uid = q.current().unwrap().uid;
    q.remove(&uid);
    assert_eq!(tid(&q.current()), "t0");
    let uid = q.current().unwrap().uid;
    q.remove(&uid);
    assert!(q.current().is_none());
}

#[test]
fn updated_at_bumps() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 3), 0, None, false);
    let mut last = q.state().updated_at;
    assert!(last > 0);
    std::thread::sleep(std::time::Duration::from_millis(3));
    q.set_position(10);
    assert!(q.state().updated_at > last);
    last = q.state().updated_at;
    std::thread::sleep(std::time::Duration::from_millis(3));
    q.set_repeat(RepeatMode::All);
    assert!(q.state().updated_at > last);
}

#[test]
fn peek_next_matches_next() {
    let q = Queue::with_seed(1);
    q.set_queue(ids("t", 3), 0, None, false);
    for _ in 0..2 {
        let p = q.peek_next();
        assert_eq!(p, q.next());
    }
    assert!(q.peek_next().is_none());
    q.set_repeat(RepeatMode::All);
    assert_eq!(tid(&q.peek_next()), "t0");
    q.set_repeat(RepeatMode::One);
    assert_eq!(tid(&q.peek_next()), "t2");
}

#[test]
fn state_restore_gives_identical_behaviour() {
    let a = Queue::with_seed(9);
    a.set_queue(ids("t", 12), 3, Some(PlayContext::default()), true);
    a.set_repeat(RepeatMode::All);
    a.play_next(ids("p", 2));
    a.add_to_queue(ids("u", 1));
    a.append_radio(ids("r", 1));
    a.next();
    a.next();
    a.set_position(1234);
    let saved = serde_json::to_string(&a.state()).unwrap();
    let state: QueueState = serde_json::from_str(&saved).unwrap();
    assert_eq!(state, a.state());
    let b = Queue::with_seed(1234);
    b.restore(state);
    assert_eq!(a.state(), b.state());
    assert_eq!(upcoming_ids(&a), upcoming_ids(&b));
    // run both through a wrap and into the next shuffled round
    for _ in 0..30 {
        assert_eq!(a.next(), b.next());
    }
    assert_eq!(upcoming_ids(&a), upcoming_ids(&b));
    assert_eq!(a.history(100), b.history(100));
}

#[test]
fn uids_unique_after_restore_and_inserts() {
    let a = Queue::with_seed(2);
    a.set_queue(ids("t", 5), 0, None, false);
    a.play_next(ids("p", 3));
    let b = Queue::with_seed(2);
    b.restore(a.state());
    b.add_to_queue(ids("u", 4));
    b.play_next(ids("q", 4));
    b.append_radio(ids("r", 4));
    let st = b.state();
    let set: HashSet<&str> = st.items.iter().map(|x| x.uid.as_str()).collect();
    assert_eq!(set.len(), st.items.len());
    assert_eq!(st.items.len(), 20);
}

#[test]
fn queue_is_send_sync_object() {
    let q: std::sync::Arc<dyn QueueEngine> = std::sync::Arc::new(Queue::new());
    q.set_queue(ids("t", 2), 0, None, true);
    assert_eq!(q.upcoming(5).len(), 1);
}
