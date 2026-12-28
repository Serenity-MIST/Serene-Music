//! A theme's own animation code, in its locked box (see `ThemeBox` in plugin-host).

use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};

use anyhow::{Result, anyhow};
use parking_lot::Mutex;
use serene_plugin_host::{ThemeBox, ThemeBoxError};

/// The box that is open: only the theme that is on has one.
static OPEN: Mutex<Option<(u32, Arc<ThemeBox>)>> = Mutex::new(None);

/// The last one asked for. Of two that open at once, only the later may stay.
static NEWEST: AtomicU32 = AtomicU32::new(0);

/// A box that is open.
pub struct ThemeBoxOpened {
    /// Goes with every [`theme_box_frame`], so a frame for an older theme draws nothing.
    pub id: u32,
    /// What the code answers itself ("tap", "next"); the rest is played from theme.json.
    pub answers: Vec<String>,
}

/// One frame of a theme's own drawing.
pub struct ThemeBoxFrame {
    /// What to draw, as numbers; `theme_code.dart` reads them.
    pub ops: Vec<f64>,
    pub words: Vec<String>,
    /// Something is still moving, so another frame is wanted.
    pub busy: bool,
    /// Why the box was closed; empty while all is well.
    pub closed: String,
    /// The code hangs, so it must not be started again by itself.
    pub hangs: bool,
}

/// Opens the box for a theme's code and closes the one before. `setup` is JSON with the
/// picture names (`sprites`), `dark` and `phone`. Needs no `init_core`.
/// Used by: the theme that is on.
pub async fn theme_box_open(code: String, setup: String) -> Result<ThemeBoxOpened> {
    theme_box_close();
    let id = NEWEST.fetch_add(1, Ordering::Relaxed) + 1;
    let b = Arc::new(
        ThemeBox::open(code, setup)
            .await
            .map_err(|e| anyhow!(e.to_string()))?,
    );
    let mut open = OPEN.lock();
    if NEWEST.load(Ordering::Relaxed) != id {
        return Err(anyhow!("another theme is on"));
    }
    let answers = b.heard().to_vec();
    if let Some((_, old)) = open.replace((id, b)) {
        old.close();
    }
    Ok(ThemeBoxOpened { id, answers })
}

/// The next frame. `input` is JSON with `dt` (seconds), `w`, `h`, `x`, `y` and `events`.
/// Used by: the layer that draws a theme's effects.
pub async fn theme_box_frame(id: u32, input: String) -> ThemeBoxFrame {
    let shut = |closed: String, hangs| ThemeBoxFrame {
        ops: vec![],
        words: vec![],
        busy: false,
        closed,
        hangs,
    };
    let b = OPEN
        .lock()
        .as_ref()
        .filter(|(n, _)| *n == id)
        .map(|(_, b)| b.clone());
    let Some(b) = b else {
        return shut("another theme is on".into(), false);
    };
    match b.frame(input).await {
        Ok(f) => ThemeBoxFrame {
            ops: f.ops,
            words: f.words,
            busy: f.busy,
            closed: String::new(),
            hangs: false,
        },
        Err(e) => shut(e.to_string(), e == ThemeBoxError::Hangs),
    }
}

/// Closes the box, if one is open.
#[flutter_rust_bridge::frb(sync)]
pub fn theme_box_close() {
    if let Some((_, b)) = OPEN.lock().take() {
        b.close();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn only_the_newest_theme_draws() {
        let code =
            "serene.on('tap', (e) => serene.animate(1, (pen) => pen.circle(e.x, e.y, 5, '#fff')));"
                .to_string();
        let setup = r#"{"sprites":[],"dark":true,"phone":true}"#.to_string();
        let input = r#"{"dt":0,"w":10,"h":10,"x":0,"y":0,"events":[{"name":"tap","x":1,"y":2}]}"#
            .to_string();
        let a = theme_box_open(code.clone(), setup.clone()).await.unwrap();
        assert_eq!(a.answers, ["tap"]);
        assert!(theme_box_frame(a.id, input.clone()).await.busy);
        let b = theme_box_open(code, setup.clone()).await.unwrap();
        assert!(!theme_box_frame(a.id, input.clone()).await.closed.is_empty());
        assert_eq!(
            theme_box_frame(b.id, input.clone()).await.ops[1..3],
            [1.0, 2.0]
        );
        theme_box_close();
        assert!(!theme_box_frame(b.id, input).await.closed.is_empty());
        assert!(theme_box_open("nope()".into(), setup).await.is_err());
    }
}
