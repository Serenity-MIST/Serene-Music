//! The locked box a theme's own animation code runs in.
//!
//! The code gets a few drawing words (`theme_box.js`) and nothing else: no `host`, no
//! modules, no internet, no files. Each frame it hands back a list of numbers saying what
//! to draw; the app checks and draws it. It runs on its own thread, so slow code can
//! never hold up the app, and code that is too heavy is stopped.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use rquickjs::context::intrinsic;
use rquickjs::{CatchResultExt, Context, Function, Object, Persistent, Runtime};
use tokio::sync::oneshot;

const PRELUDE: &str = include_str!("theme_box.js");

/// The most code a theme may bring.
pub const MOST_CODE: usize = 256 * 1024;
const MEMORY: usize = 48 * 1024 * 1024;
const STACK: usize = 256 * 1024;
const TO_START: Duration = Duration::from_millis(1500);
/// One frame may take this long before it is broken off.
const TO_DRAW: Duration = Duration::from_millis(60);
/// How long the app waits for a box that does not answer at all.
const TO_ANSWER: Duration = Duration::from_millis(2500);
/// A frame slower than this counts against the code, a quick one for it.
const SLOW: Duration = Duration::from_millis(14);
const STRIKES: u32 = 60;

/// What one frame draws.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ThemeFrame {
    pub ops: Vec<f64>,
    pub words: Vec<String>,
    /// Something is still moving, so another frame is wanted.
    pub busy: bool,
}

/// Why the box is closed.
#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum ThemeBoxError {
    /// The code has a mistake or did something it may not.
    #[error("{0}")]
    Broken(String),
    #[error("the theme's code is too heavy for this device")]
    Heavy,
    /// It does not answer and cannot be broken off.
    #[error("the theme's code hangs")]
    Hangs,
}

enum Ask {
    Frame(String, oneshot::Sender<Result<ThemeFrame, ThemeBoxError>>),
}

/// One theme's code, running. Dropping it closes the box.
pub struct ThemeBox {
    ask: Mutex<Option<Sender<Ask>>>,
    shut: Arc<AtomicBool>,
    heard: Vec<String>,
}

type Kept = Persistent<Function<'static>>;

struct Inside {
    /// First, because QuickJS must have it back before the context goes.
    frame: Kept,
    context: Context,
    clock: Arc<Clock>,
    _runtime: Rest,
}

/// Keeps the QuickJS runtime itself from being freed. Freeing it ends the whole app when
/// code left something behind (it can after running out of memory), and no theme may do
/// that. Its context, with everything the code made, is freed as usual.
struct Rest(Runtime);

impl Drop for Rest {
    fn drop(&mut self) {
        self.0.set_interrupt_handler(None);
        self.0.run_gc();
        std::mem::forget(self.0.clone());
    }
}

/// When the code has to be done, as milliseconds since the box opened (0: no limit).
struct Clock {
    opened: Instant,
    until: AtomicU64,
}

impl Clock {
    fn give(&self, time: Duration) {
        let at = (self.opened.elapsed() + time).as_millis() as u64;
        self.until.store(at.max(1), Ordering::Relaxed);
    }
    fn over(&self) -> bool {
        let until = self.until.load(Ordering::Relaxed);
        until != 0 && self.opened.elapsed().as_millis() as u64 >= until
    }
}

impl ThemeBox {
    /// Runs [`code`] once, so it can say what it answers. `setup` is JSON with `sprites`
    /// (names), `dark` and `phone`.
    pub async fn open(code: String, setup: String) -> Result<Self, ThemeBoxError> {
        if code.len() > MOST_CODE {
            return Err(ThemeBoxError::Broken("the theme's code is too long".into()));
        }
        // It must be plain JSON, because it is put in front of the code.
        let setup: serde_json::Value =
            serde_json::from_str(&setup).map_err(|e| ThemeBoxError::Broken(e.to_string()))?;
        let (ask, asked) = channel();
        let (say, said) = oneshot::channel();
        let shut = Arc::new(AtomicBool::new(false));
        let stop = shut.clone();
        std::thread::Builder::new()
            .name("theme-box".into())
            .stack_size(1024 * 1024)
            .spawn(move || match Inside::open(&code, &setup, stop) {
                Ok((inside, heard)) => {
                    if say.send(Ok(heard)).is_ok() {
                        inside.serve(asked);
                    }
                }
                Err(e) => drop(say.send(Err(e))),
            })
            .map_err(|e| ThemeBoxError::Broken(e.to_string()))?;
        match tokio::time::timeout(TO_START + TO_ANSWER, said).await {
            Ok(Ok(Ok(heard))) => Ok(Self {
                ask: Mutex::new(Some(ask)),
                shut,
                heard,
            }),
            Ok(Ok(Err(e))) => Err(e),
            Ok(Err(_)) => Err(ThemeBoxError::Broken(
                "the theme's code could not start".into(),
            )),
            Err(_) => {
                shut.store(true, Ordering::Relaxed);
                Err(ThemeBoxError::Hangs)
            }
        }
    }

    /// What the code answers: the names it gave to `serene.on`.
    pub fn heard(&self) -> &[String] {
        &self.heard
    }

    /// The next frame. `input` is JSON with `dt`, `w`, `h`, `x`, `y` and `events`.
    /// After an error the box is closed for good.
    pub async fn frame(&self, input: String) -> Result<ThemeFrame, ThemeBoxError> {
        let closed = || ThemeBoxError::Broken("the theme's code was stopped".into());
        let (say, said) = oneshot::channel();
        self.ask
            .lock()
            .as_ref()
            .ok_or_else(closed)?
            .send(Ask::Frame(input, say))
            .map_err(|_| closed())?;
        let answer = match tokio::time::timeout(TO_ANSWER, said).await {
            Ok(Ok(a)) => a,
            Ok(Err(_)) => Err(closed()),
            Err(_) => Err(ThemeBoxError::Hangs),
        };
        if answer.is_err() {
            self.close();
        }
        answer
    }

    pub fn close(&self) {
        self.shut.store(true, Ordering::Relaxed);
        *self.ask.lock() = None;
    }
}

impl Drop for ThemeBox {
    fn drop(&mut self) {
        self.close();
    }
}

impl Inside {
    fn open(
        code: &str,
        setup: &serde_json::Value,
        shut: Arc<AtomicBool>,
    ) -> Result<(Self, Vec<String>), ThemeBoxError> {
        let broken = |e: rquickjs::Error| ThemeBoxError::Broken(e.to_string());
        let rest = Rest(Runtime::new().map_err(broken)?);
        let runtime = rest.0.clone();
        runtime.set_memory_limit(MEMORY);
        runtime.set_max_stack_size(STACK);
        let clock = Arc::new(Clock {
            opened: Instant::now(),
            until: AtomicU64::new(0),
        });
        let c = clock.clone();
        runtime.set_interrupt_handler(Some(Box::new(move || {
            shut.load(Ordering::Relaxed) || c.over()
        })));
        // Only the language itself. No Date, no Promise, no Proxy, and no RegExp, whose
        // matching could run on without being broken off.
        let context = Context::builder()
            .with::<intrinsic::Eval>()
            .with::<intrinsic::Json>()
            .with::<intrinsic::MapSet>()
            .with::<intrinsic::TypedArrays>()
            .build(&runtime)
            .map_err(broken)?;
        clock.give(TO_START);
        let (frame, heard) = context.with(|ctx| {
            let told = |e: rquickjs::CaughtError<'_>| ThemeBoxError::Broken(short(&e.to_string()));
            ctx.eval::<(), _>(format!("globalThis.__setup = {setup};"))
                .catch(&ctx)
                .map_err(told)?;
            let kit: Object = ctx.eval(PRELUDE).catch(&ctx).map_err(told)?;
            ctx.eval::<(), _>("delete globalThis.__setup;")
                .catch(&ctx)
                .map_err(told)?;
            // In a function of its own, so the theme's names stay its own.
            ctx.eval::<(), _>(format!("(() => {{'use strict';\n{code}\n}})();"))
                .catch(&ctx)
                .map_err(told)?;
            let heard: Function = kit.get("heard").catch(&ctx).map_err(told)?;
            let heard: Vec<String> = heard.call(()).catch(&ctx).map_err(told)?;
            let frame: Function = kit.get("frame").catch(&ctx).map_err(told)?;
            Ok::<_, ThemeBoxError>((Persistent::save(&ctx, frame), heard))
        })?;
        clock.until.store(0, Ordering::Relaxed);
        Ok((
            Self {
                frame,
                context,
                clock,
                _runtime: rest,
            },
            heard,
        ))
    }

    fn serve(self, asked: Receiver<Ask>) {
        let mut strikes = 0u32;
        while let Ok(Ask::Frame(input, say)) = asked.recv() {
            let from = Instant::now();
            self.clock.give(TO_DRAW);
            let answer = self.draw(&input);
            let took = from.elapsed();
            let cut = self.clock.over();
            self.clock.until.store(0, Ordering::Relaxed);
            // A phone that is busy with something else may be slow now and then.
            strikes = if cut {
                strikes + 12
            } else if took > SLOW {
                strikes + 1
            } else {
                strikes.saturating_sub(1)
            };
            let answer = match answer {
                _ if strikes >= STRIKES => Err(ThemeBoxError::Heavy),
                // This frame is lost; the next may be fine.
                Err(_) if cut => Ok(ThemeFrame {
                    busy: true,
                    ..Default::default()
                }),
                a => a,
            };
            let end = answer.is_err();
            if say.send(answer).is_err() || end {
                break;
            }
        }
    }

    fn draw(&self, input: &str) -> Result<ThemeFrame, ThemeBoxError> {
        self.context.with(|ctx| {
            let told = |e: rquickjs::CaughtError<'_>| ThemeBoxError::Broken(short(&e.to_string()));
            let frame = self.frame.clone().restore(&ctx).catch(&ctx).map_err(told)?;
            let f: Object = frame.call((input,)).catch(&ctx).map_err(told)?;
            Ok(ThemeFrame {
                ops: f.get("ops").catch(&ctx).map_err(told)?,
                words: f.get("words").catch(&ctx).map_err(told)?,
                busy: f.get("busy").catch(&ctx).map_err(told)?,
            })
        })
    }
}

fn short(s: &str) -> String {
    s.chars().take(300).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SETUP: &str = r#"{"sprites":["petal","rib"],"dark":true,"phone":false}"#;

    async fn open(code: &str) -> Result<ThemeBox, ThemeBoxError> {
        ThemeBox::open(code.into(), SETUP.into()).await
    }
    fn input(dt: f64, events: &str) -> String {
        format!(r#"{{"dt":{dt},"w":300,"h":600,"x":5,"y":6,"events":[{events}]}}"#)
    }
    const TAP: &str = r#"{"name":"tap","x":10,"y":20}"#;

    #[tokio::test]
    async fn draws_what_the_code_says_and_then_rests() {
        let b = open("serene.on('tap', (e) => serene.animate(0.1, (pen, t) => pen.sprite('petal', e.x, e.y, 40 * t, {turn: 90})));").await.unwrap();
        assert_eq!(b.heard(), ["tap"]);
        let f = b.frame(input(0.0, TAP)).await.unwrap();
        assert!(f.busy);
        assert_eq!(
            f.ops,
            [1.0, 0.0, 10.0, 20.0, 0.0, 90.0, 1.0, 0.0, 1.0, 1.0, -1.0]
        );
        let f = b.frame(input(0.05, "")).await.unwrap();
        assert_eq!(f.ops[4], 20.0);
        let f = b.frame(input(0.06, "")).await.unwrap();
        assert_eq!(f, ThemeFrame::default());
    }

    #[tokio::test]
    async fn the_size_the_person_wants_is_kept_while_it_runs() {
        let b = open("serene.on('page', (e) => serene.animate(1, (pen) => pen.sprite('petal', e.x, e.y, 40)));").await.unwrap();
        // About the middle of what was pressed.
        let f = b
            .frame(input(
                0.0,
                r#"{"name":"page","x":10,"y":20,"size":0.5,"box":{"x":30,"y":40,"width":8,"height":8}}"#,
            ))
            .await
            .unwrap();
        assert_eq!(
            f.ops[..12],
            [
                7.0, 30.0, 40.0, 0.0, 0.5, 0.5, 7.0, -30.0, -40.0, 0.0, 1.0, 1.0
            ]
        );
        assert_eq!(f.ops[16], 40.0);
        assert_eq!(f.ops[f.ops.len() - 2..], [8.0, 8.0]);
        // The next one has its own size; this one only its pictures.
        let f = b
            .frame(input(
                0.1,
                r#"{"name":"page","x":10,"y":20,"size":0.5,"each":true}"#,
            ))
            .await
            .unwrap();
        assert_eq!(f.ops[0], 7.0);
        assert_eq!(f.ops[25..30], [1.0, 0.0, 10.0, 20.0, 20.0]);
    }

    #[tokio::test]
    async fn every_drawing_word_works() {
        let b = open(
            "serene.on('tap', () => { serene.play('spark', 1, 2); serene.animate(1, (pen) => {
                pen.circle(1, 2, 3, '#ff0000', {line: 2}); pen.glow(1, 2, 3, '#00ff0080'); pen.rect(1, 2, 3, 4, '#fff', {round: 1});
                pen.path([0, 0, 5, 5, 9, 0], 'ff00ff', {smooth: true}); pen.text('Hi', 1, 2, 30, '#000');
                pen.group({x: 5, scale: 2}, () => pen.sprite('rib', 0, 0, 9, {frame: 3})); pen.sprite('nothing', 0, 0, 1); pen.circle(NaN, 0, 1, 7);
            }); });",
        )
        .await
        .unwrap();
        let f = b.frame(input(0.0, TAP)).await.unwrap();
        assert_eq!(f.words, ["spark", "Hi"]);
        assert_eq!(f.ops[..4], [9.0, 0.0, 1.0, 2.0]);
        assert_eq!(
            f.ops[4..12],
            [2.0, 1.0, 2.0, 3.0, 4294901760.0, 2.0, 1.0, 0.0]
        );
        assert!(f.ops.iter().all(|n| n.is_finite()));
        assert_eq!(
            f.ops[f.ops.len() - 8..],
            [2.0, 0.0, 0.0, 1.0, 7.0, 0.0, 1.0, 0.0]
        );
    }

    #[tokio::test]
    async fn there_is_nothing_to_reach_out_with() {
        let b = open(
            "const out = ['fetch','host','require','process','XMLHttpRequest','WebSocket','Date','Promise','RegExp','console','std','os','__setup','setTimeout'].filter((n) => typeof globalThis[n] !== 'undefined');
             if (out.length) throw new Error(out.join());",
        )
        .await;
        assert!(b.is_ok(), "{:?}", b.err());
        assert!(open("import fs from 'fs';").await.is_err());
        // There is nothing to load modules with, so this never gives anything back.
        let b = open("let got = 0; const p = import('fs'); if (p && p.then) p.then(() => { got = 1; }); serene.on('tap', () => { if (got) throw new Error('got out'); });").await;
        if let Ok(b) = b {
            for _ in 0..3 {
                b.frame(input(0.1, TAP)).await.unwrap();
            }
        }
    }

    #[tokio::test]
    async fn a_loop_inside_the_language_itself_does_not_hold_up_the_app() {
        let from = Instant::now();
        assert!(open("new Array(4294967295).indexOf(1); new Array(4294967295).lastIndexOf(1); while (true) {}").await.is_err());
        assert!(from.elapsed() < Duration::from_secs(6));
    }

    #[tokio::test]
    async fn a_mistake_is_told_in_words() {
        let e = open("serene.on('tap', () => {").await.err().unwrap();
        assert!(matches!(e, ThemeBoxError::Broken(_)));
        let b = open("serene.on('tap', () => { nope(); });").await.unwrap();
        let e = b.frame(input(0.0, TAP)).await.unwrap_err();
        assert!(e.to_string().contains("nope"), "{e}");
        assert!(b.frame(input(0.0, "")).await.is_err(), "it stays closed");
    }

    #[tokio::test]
    async fn code_without_an_end_is_broken_off() {
        assert!(open("while (true) {}").await.is_err());
        let b = open("serene.on('tap', () => serene.animate(9, () => { while (true) {} }));")
            .await
            .unwrap();
        let mut last = b.frame(input(0.0, TAP)).await;
        let mut n = 0;
        while last.is_ok() && n < 20 {
            last = b.frame(input(0.01, "")).await;
            n += 1;
        }
        assert_eq!(last, Err(ThemeBoxError::Heavy));
    }

    #[tokio::test]
    async fn it_cannot_eat_the_memory_or_draw_without_end() {
        assert!(
            open("const a = []; while (true) a.push(new Array(1000).fill(1));")
                .await
                .is_err()
        );
        let b = open("serene.on('tap', () => serene.animate(1, (pen) => { for (let i = 0; i < 1e6; i++) pen.circle(1, 1, 1, 0); }));").await.unwrap();
        let mut last = b.frame(input(0.0, TAP)).await;
        for _ in 0..20 {
            if last.is_err() {
                break;
            }
            last = b.frame(input(0.001, "")).await;
        }
        assert!(last.is_err());
    }

    #[tokio::test]
    async fn setup_cannot_carry_code() {
        assert!(
            ThemeBox::open(String::new(), "{};throw 1".into())
                .await
                .is_err()
        );
        assert!(
            ThemeBox::open("x".repeat(MOST_CODE + 1), SETUP.into())
                .await
                .is_err()
        );
    }
}
