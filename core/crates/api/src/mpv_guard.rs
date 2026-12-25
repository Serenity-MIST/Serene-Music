//! Closes a music player (libmpv) whose Dart side went away.
//!
//! Android can end the app's Dart side and start it again inside the same
//! process (swiped away, then opened again). The old player keeps running and
//! calls back into Dart code that is gone, which kills the whole app. Dart
//! runs [`serene_mpv_close`] as a finalizer, before its callbacks are deleted.
//!
//! Plain C functions, called from `mpv_guard.dart`; not part of the bridge.

use std::ffi::c_void;

type SetWakeup =
    unsafe extern "C" fn(*mut c_void, Option<unsafe extern "C" fn(*mut c_void)>, *mut c_void);
type Destroy = unsafe extern "C" fn(*mut c_void);

/// A live player and the two libmpv functions that close it.
struct Guard {
    player: *mut c_void,
    set_wakeup: SetWakeup,
    destroy: Destroy,
}

/// A player's address, handed to the thread that closes it.
struct Closing(*mut c_void, Destroy);
// SAFETY: libmpv's functions may be called from any thread, and nobody else
// uses this player any more.
unsafe impl Send for Closing {}

impl Closing {
    fn run(self) {
        tracing::info!("closing a player left behind when the app's Dart side ended");
        // SAFETY: a live libmpv handle, closed only here.
        unsafe { (self.1)(self.0) };
        tracing::info!("the player left behind is closed");
    }
}

/// Remember a player. Give the result to one of the two functions below, once.
///
/// # Safety
/// `player` is a live `mpv_handle`; the functions are libmpv's
/// `mpv_set_wakeup_callback` and `mpv_terminate_destroy`.
#[unsafe(no_mangle)]
unsafe extern "C" fn serene_mpv_guard(
    player: *mut c_void,
    set_wakeup: SetWakeup,
    destroy: Destroy,
) -> *mut c_void {
    Box::into_raw(Box::new(Guard {
        player,
        set_wakeup,
        destroy,
    }))
    .cast()
}

/// The Dart side is gone: silence the player now, close it on another thread
/// (closing waits for the player, which must not hold up the shutdown).
///
/// # Safety
/// `guard` comes from [`serene_mpv_guard`] and is not used again.
#[unsafe(no_mangle)]
unsafe extern "C" fn serene_mpv_close(guard: *mut c_void) {
    if guard.is_null() {
        return;
    }
    // SAFETY: see above; the player is alive until `destroy`.
    let g = unsafe { Box::from_raw(guard.cast::<Guard>()) };
    unsafe { (g.set_wakeup)(g.player, None, std::ptr::null_mut()) };
    let closing = Closing(g.player, g.destroy);
    // No thread to be had: the silenced player stays, which is harmless.
    let _ = std::thread::Builder::new()
        .name("mpv-close".into())
        .spawn(move || closing.run());
}

/// The player was closed the normal way: only forget it.
///
/// # Safety
/// `guard` comes from [`serene_mpv_guard`] and is not used again.
#[unsafe(no_mangle)]
unsafe extern "C" fn serene_mpv_forget(guard: *mut c_void) {
    if !guard.is_null() {
        // SAFETY: see above.
        drop(unsafe { Box::from_raw(guard.cast::<Guard>()) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;
    use std::time::{Duration, Instant};

    /// Stands in for the player: what was done to it, in order.
    type Log = Mutex<Vec<&'static str>>;

    unsafe extern "C" fn set_wakeup(
        p: *mut c_void,
        cb: Option<unsafe extern "C" fn(*mut c_void)>,
        _: *mut c_void,
    ) {
        assert!(cb.is_none());
        unsafe { &*p.cast::<Log>() }.lock().unwrap().push("silent");
    }

    unsafe extern "C" fn destroy(p: *mut c_void) {
        unsafe { &*p.cast::<Log>() }.lock().unwrap().push("closed");
    }

    #[test]
    fn a_left_over_player_is_silenced_then_closed() {
        let log: &'static Log = Box::leak(Box::default());
        let p = std::ptr::from_ref(log).cast_mut().cast();
        unsafe { serene_mpv_close(serene_mpv_guard(p, set_wakeup, destroy)) };
        let began = Instant::now();
        while log.lock().unwrap().len() < 2 && began.elapsed() < Duration::from_secs(5) {
            std::thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(*log.lock().unwrap(), ["silent", "closed"]);
    }

    #[test]
    fn a_player_closed_the_normal_way_is_left_alone() {
        let log: &'static Log = Box::leak(Box::default());
        let p = std::ptr::from_ref(log).cast_mut().cast();
        unsafe { serene_mpv_forget(serene_mpv_guard(p, set_wakeup, destroy)) };
        assert!(log.lock().unwrap().is_empty());
        unsafe { serene_mpv_close(std::ptr::null_mut()) };
    }
}
