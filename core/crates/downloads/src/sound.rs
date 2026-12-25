//! How a saved song sounds: tempo, energy, first beat and where the intro
//! ends. Worked out on the phone from the file, no network.
//!
//! The file is streamed: only a few numbers per hundredth of a second are
//! kept. Blocking and heavy, so run it in `spawn_blocking`, one at a time.

use crate::decode::decode_file;
use crate::loudness::Loudness;
use std::path::Path;

/// What was heard in one file.
#[derive(Debug, Clone, PartialEq)]
pub struct Sound {
    /// Beats a minute (70 to 180), or None without a steady beat.
    pub bpm: Option<f64>,
    /// 0 calm to 1 party.
    pub energy: f64,
    pub first_beat_ms: Option<i64>,
    /// Where the full sound comes in: the first lasting rise in level, only
    /// when it is after 8 s and before 40 % of the song.
    pub intro_end_ms: Option<i64>,
    /// How loud the whole song is (LUFS), None for silence.
    pub lufs: Option<f32>,
}

/// Frames kept per second.
const FRAMES_PER_SEC: u32 = 100;
/// Anything after this is not listened to (a DJ set says enough by then).
const MAX_SECS: usize = 20 * 60;
const BPM_MIN: f64 = 70.0;
const BPM_MAX: f64 = 180.0;
/// Levels are never taken as lower than this, so silence has a number.
const FLOOR_DB: f64 = -60.0;

/// Loudness of three bands in one hundredth of a second (mean squares).
#[derive(Clone, Copy, Default)]
struct Frame {
    low: f32,
    mid: f32,
    high: f32,
}

impl Frame {
    fn total(self) -> f64 {
        f64::from(self.low) + f64::from(self.mid) + f64::from(self.high)
    }
}

/// Splits the sound into bands and adds it up per frame.
struct Meter {
    rate: f64,
    hop: usize,
    a_low: f64,
    a_high: f64,
    lp_low: f64,
    lp_high: f64,
    acc: [f64; 3],
    n: usize,
    frames: Vec<Frame>,
}

impl Meter {
    fn new(rate: u32) -> Meter {
        let coef = |hz: f64| 1.0 - (-2.0 * std::f64::consts::PI * hz / f64::from(rate)).exp();
        Meter {
            rate: f64::from(rate),
            hop: (rate / FRAMES_PER_SEC).max(1) as usize,
            a_low: coef(180.0),
            a_high: coef(2500.0),
            lp_low: 0.0,
            lp_high: 0.0,
            acc: [0.0; 3],
            n: 0,
            frames: Vec::new(),
        }
    }

    fn full(&self) -> bool {
        self.frames.len() >= MAX_SECS * FRAMES_PER_SEC as usize
    }

    fn push(&mut self, x: f64) {
        // One-pole filters: cheap, and enough to tell a kick from a hi-hat.
        self.lp_low += self.a_low * (x - self.lp_low);
        self.lp_high += self.a_high * (x - self.lp_high);
        let (low, high) = (self.lp_low, x - self.lp_high);
        let mid = self.lp_high - self.lp_low;
        self.acc[0] += low * low;
        self.acc[1] += mid * mid;
        self.acc[2] += high * high;
        self.n += 1;
        if self.n >= self.hop {
            let n = self.n as f64;
            self.frames.push(Frame {
                low: (self.acc[0] / n) as f32,
                mid: (self.acc[1] / n) as f32,
                high: (self.acc[2] / n) as f32,
            });
            self.acc = [0.0; 3];
            self.n = 0;
        }
    }

    /// Exact frames per second (22 050 Hz does not divide by 100).
    fn fps(&self) -> f64 {
        self.rate / self.hop as f64
    }
}

/// Listen to a saved file. `Err` says in plain words why it can't be done.
pub fn analyse_sound(path: &Path) -> Result<Sound, String> {
    let mut loud = Loudness::default();
    let mut meter: Option<Meter> = None;
    decode_file(path, |rate, channels, samples| {
        let m = meter.get_or_insert_with(|| Meter::new(rate));
        if !m.full() {
            for f in samples.chunks_exact(channels.max(1)) {
                let sum: f64 = f.iter().map(|s| f64::from(*s)).sum();
                m.push(sum / channels.max(1) as f64);
            }
        }
        Ok(loud.add(rate, channels, samples)? || !m.full())
    })?;
    let m = meter.ok_or("no audio could be decoded")?;
    let fps = m.fps();
    if (m.frames.len() as f64) < fps * 5.0 {
        return Err("The song is too short to work out how it sounds.".into());
    }
    let onsets = onset_strength(&m.frames);
    let beat = tempo(&onsets, fps);
    Ok(Sound {
        bpm: beat.map(|b| (b * 10.0).round() / 10.0),
        energy: energy(&m.frames, &onsets, fps),
        first_beat_ms: beat.and_then(|b| first_beat(&onsets, fps, b)),
        intro_end_ms: intro_end(&m.frames, fps),
        lufs: loud.lufs()?,
    })
}

fn db(mean_square: f64) -> f64 {
    (10.0 * mean_square.max(1e-12).log10()).max(FLOOR_DB)
}

/// How much louder each frame got, all bands together (never negative).
fn onset_strength(frames: &[Frame]) -> Vec<f64> {
    let bands = |f: &Frame| [f.low, f.mid, f.high].map(|v| db(f64::from(v)));
    let mut prev = [FLOOR_DB; 3];
    let mut out: Vec<f64> = frames
        .iter()
        .map(|f| {
            let now = bands(f);
            // Rises of under 1 dB are ripple, not hits.
            let up = now
                .iter()
                .zip(prev)
                .map(|(n, p)| (n - p - 1.0).max(0.0))
                .sum();
            prev = now;
            up
        })
        .collect();
    // The jump from nothing to the first sample is not a beat of its own size.
    if let Some(first) = out.first_mut() {
        *first = first.min(20.0);
    }
    out
}

/// Beats a minute from how well the hits line up with themselves later on.
fn tempo(onsets: &[f64], fps: f64) -> Option<f64> {
    let mean = onsets.iter().sum::<f64>() / onsets.len().max(1) as f64;
    let x: Vec<f64> = onsets.iter().map(|v| v - mean).collect();
    let zero: f64 = x.iter().map(|v| v * v).sum::<f64>();
    if zero <= 1e-6 {
        return None;
    }
    const HARMONICS: usize = 4;
    let max_lag = (fps * 60.0 / BPM_MIN) as usize * HARMONICS + 2;
    let ac: Vec<f64> = (0..=max_lag)
        .map(|lag| {
            if lag >= x.len() {
                return 0.0;
            }
            x.iter().zip(&x[lag..]).map(|(a, b)| a * b).sum::<f64>() / zero
        })
        .collect();
    let at = |lag: f64| {
        let i = lag as usize;
        match (ac.get(i), ac.get(i + 1)) {
            (Some(a), Some(b)) => a + (b - a) * (lag - i as f64),
            _ => 0.0,
        }
    };
    let steps = ((BPM_MAX - BPM_MIN) * 4.0) as usize;
    let (bpm, fit) = (0..=steps)
        .map(|i| {
            let bpm = BPM_MIN + i as f64 / 4.0;
            let lag = fps * 60.0 / bpm;
            // One, two, three and four beats later: longer distances make the
            // answer finer than one frame.
            let fit = (1..=HARMONICS).map(|k| at(lag * k as f64)).sum::<f64>() / HARMONICS as f64;
            // Between a tempo and its double, people tap the one nearer 115.
            let away = (bpm / 115.0).log2();
            (bpm, fit, fit * (-0.5 * away * away).exp())
        })
        .max_by(|a, b| a.2.total_cmp(&b.2))
        .map(|(bpm, fit, _)| (bpm, fit))?;
    (fit > 0.06).then(|| finer(&x, zero, fps, bpm, fit))
}

/// The same tempo measured over sixteen beats, so that the beats counted from
/// it do not slide away. A song that does not keep time stays as it was.
fn finer(x: &[f64], zero: f64, fps: f64, bpm: f64, fit: f64) -> f64 {
    const BEATS: f64 = 16.0;
    let far = fps * 60.0 / bpm * BEATS;
    let (from, to) = ((far * 0.985) as usize, (far * 1.015).ceil() as usize);
    if to * 2 > x.len() {
        return bpm;
    }
    let ac: Vec<f64> = (from..=to)
        .map(|lag| x.iter().zip(&x[lag..]).map(|(a, b)| a * b).sum::<f64>() / zero)
        .collect();
    let Some(top) = (0..ac.len()).max_by(|a, b| ac[*a].total_cmp(&ac[*b])) else {
        return bpm;
    };
    if ac[top] < fit * 0.4 {
        return bpm;
    }
    // The middle of the peak, which is finer than one frame.
    let around = top.saturating_sub(1)..(top + 2).min(ac.len());
    let weight: f64 = around.clone().map(|i| ac[i].max(0.0)).sum();
    if weight <= 0.0 {
        return bpm;
    }
    let lag = around.map(|i| i as f64 * ac[i].max(0.0)).sum::<f64>() / weight + from as f64;
    (fps * 60.0 * BEATS / lag).clamp(BPM_MIN, BPM_MAX)
}

fn first_beat(onsets: &[f64], fps: f64, bpm: f64) -> Option<i64> {
    let period = fps * 60.0 / bpm;
    let near = |pos: f64| {
        let i = pos.round() as usize;
        let from = i.saturating_sub(1);
        let to = (i + 2).min(onsets.len());
        onsets
            .get(from..to)
            .map_or(0.0, |w| w.iter().copied().fold(0.0, f64::max))
    };
    // The first 24 beats are enough to find where they fall; over more, a
    // tempo that is slightly off would slide away from them.
    let start = onsets.iter().position(|v| *v > 3.0)? as f64;
    let beats = ((onsets.len() as f64 - start) / period).min(24.0) as usize;
    if beats == 0 {
        return None;
    }
    let phases = period.ceil() as usize;
    let (offset, total) = (0..phases)
        .map(|p| {
            let sum: f64 = (0..beats)
                .map(|k| near(start + p as f64 + k as f64 * period))
                .sum();
            (p as f64, sum)
        })
        // The first of equals: the earliest place that fits.
        .fold((0.0, 0.0), |best, x| if x.1 > best.1 { x } else { best });
    let usual = total / beats as f64;
    let mut pos = (0..beats)
        .map(|k| start + offset + k as f64 * period)
        .find(|p| near(*p) >= usual * 0.5)?;
    // The offset may have landed on the second beat: is there one before it?
    while pos - period >= start - 2.0 && near(pos - period) >= usual * 0.5 {
        pos -= period;
    }
    // `near` looks one frame either side: give the frame that has the hit.
    let i = pos.round() as usize;
    let hit = (i.saturating_sub(1)..(i + 2).min(onsets.len()))
        .max_by(|a, b| onsets[*a].total_cmp(&onsets[*b]))?;
    Some((hit as f64 / fps * 1000.0).round() as i64)
}

/// 0 calm to 1 party: half how loud it is, a third how many hits a second,
/// the rest how bright it is.
fn energy(frames: &[Frame], onsets: &[f64], fps: f64) -> f64 {
    let heard: Vec<&Frame> = frames.iter().filter(|f| db(f.total()) > -50.0).collect();
    if heard.is_empty() {
        return 0.0;
    }
    let mean = heard.iter().map(|f| f.total()).sum::<f64>() / heard.len() as f64;
    let loud = ((db(mean) + 30.0) / 22.0).clamp(0.0, 1.0);
    let hits = onsets
        .windows(3)
        .filter(|w| w[1] > 4.0 && w[1] >= w[0] && w[1] > w[2])
        .count() as f64;
    let busy = (hits / (frames.len() as f64 / fps) / 5.0).clamp(0.0, 1.0);
    let high = heard.iter().map(|f| f64::from(f.high)).sum::<f64>();
    let all = heard.iter().map(|f| f.total()).sum::<f64>();
    let bright = (high / all / 0.25).clamp(0.0, 1.0);
    let e = 0.5 * loud + 0.3 * busy + 0.2 * bright;
    (e * 1000.0).round() / 1000.0
}

/// The first lasting rise in level, looked at in half seconds.
fn intro_end(frames: &[Frame], fps: f64) -> Option<i64> {
    let half = (fps / 2.0).round().max(1.0) as usize;
    let levels: Vec<f64> = frames
        .chunks_exact(half)
        .map(|c| db(c.iter().map(|f| f.total()).sum::<f64>() / half as f64))
        .collect();
    let secs = |i: usize| (i * half) as f64 / fps;
    let song = frames.len() as f64 / fps;
    let mean = |v: &[f64]| v.iter().sum::<f64>() / v.len().max(1) as f64;
    // "Lasting": most of the ten seconds after it stay up.
    const AFTER: usize = 20;
    for i in 1..levels.len().saturating_sub(AFTER) {
        if secs(i) < 8.0 {
            continue;
        }
        if secs(i) >= song * 0.4 {
            return None;
        }
        let before = mean(&levels[..i]);
        // The rise is here, not somewhere earlier: the last 2 s were quiet.
        let just_before = mean(&levels[i.saturating_sub(4)..i]);
        let after = &levels[i..i + AFTER];
        let stays = after.iter().filter(|l| **l >= before + 3.0).count();
        let up = before.max(just_before) + 4.0;
        if levels[i] >= up && mean(after) >= up && stays * 4 >= AFTER * 3 {
            return Some((secs(i) * 1000.0).round() as i64);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    /// A 16-bit mono WAV of `f(seconds)`.
    fn wav(dir: &Path, name: &str, secs: f64, f: impl Fn(f64) -> f64) -> PathBuf {
        let rate = 22_050u32;
        let n = (secs * f64::from(rate)) as u32;
        let mut out = Vec::with_capacity(44 + n as usize * 2);
        out.extend(b"RIFF");
        out.extend((36 + n * 2).to_le_bytes());
        out.extend(b"WAVEfmt ");
        out.extend(16u32.to_le_bytes());
        out.extend(1u16.to_le_bytes());
        out.extend(1u16.to_le_bytes());
        out.extend(rate.to_le_bytes());
        out.extend((rate * 2).to_le_bytes());
        out.extend(2u16.to_le_bytes());
        out.extend(16u16.to_le_bytes());
        out.extend(b"data");
        out.extend((n * 2).to_le_bytes());
        for i in 0..n {
            let v = f(f64::from(i) / f64::from(rate)).clamp(-1.0, 1.0);
            out.extend(((v * 32_000.0) as i16).to_le_bytes());
        }
        let p = dir.join(name);
        std::fs::write(&p, out).unwrap();
        p
    }

    fn tone(t: f64, hz: f64) -> f64 {
        (2.0 * std::f64::consts::PI * hz * t).sin()
    }

    /// A short click every beat, the first at `first` seconds.
    fn clicks(t: f64, bpm: f64, first: f64) -> f64 {
        if t < first {
            return 0.0;
        }
        let since = (t - first) % (60.0 / bpm);
        if since < 0.03 {
            0.8 * tone(t, 1000.0) * (1.0 - since / 0.03)
        } else {
            0.0
        }
    }

    #[test]
    fn click_tracks_give_their_tempo_and_first_beat() {
        let dir = tempfile::tempdir().unwrap();
        for bpm in [120.0, 90.0, 137.0] {
            let p = wav(dir.path(), "c.wav", 30.0, |t| clicks(t, bpm, 1.25));
            let s = analyse_sound(&p).unwrap();
            let got = s.bpm.unwrap();
            assert!((got - bpm).abs() <= 2.0, "{bpm}: {got}");
            let first = s.first_beat_ms.unwrap();
            assert!((first - 1250).abs() <= 40, "{bpm}: first beat {first}");
        }
    }

    #[test]
    fn the_end_of_a_quiet_intro_is_found() {
        let dir = tempfile::tempdir().unwrap();
        let song = |t: f64, rise: f64| {
            let loud = if t < rise { 0.05 } else { 0.6 };
            loud * tone(t, 220.0)
                + if t < rise {
                    0.0
                } else {
                    clicks(t, 120.0, 0.0) * 0.4
                }
        };
        let p = wav(dir.path(), "i.wav", 60.0, |t| song(t, 14.0));
        let end = analyse_sound(&p).unwrap().intro_end_ms.unwrap();
        assert!((end - 14_000).abs() <= 2_000, "{end}");
        // Too early, too late, or no rise at all: no intro.
        for rise in [4.0, 40.0, 0.0] {
            let p = wav(dir.path(), "n.wav", 60.0, |t| song(t, rise));
            assert_eq!(analyse_sound(&p).unwrap().intro_end_ms, None, "{rise}");
        }
        // One loud moment is not the full sound coming in.
        let p = wav(dir.path(), "b.wav", 60.0, |t| {
            let bang = (12.0..14.0).contains(&t);
            (if bang { 0.6 } else { 0.05 }) * tone(t, 220.0)
        });
        assert_eq!(analyse_sound(&p).unwrap().intro_end_ms, None);
    }

    #[test]
    fn a_loud_busy_song_has_more_energy_than_a_soft_steady_one() {
        let dir = tempfile::tempdir().unwrap();
        let calm = wav(dir.path(), "calm.wav", 20.0, |t| 0.05 * tone(t, 200.0));
        let party = wav(dir.path(), "party.wav", 20.0, |t| {
            // A kick on the beat and a hi-hat twice as often, over a chord.
            let dies = |every: f64| (-(t % every) * 25.0).exp();
            0.6 * dies(0.375) * tone(t, 100.0)
                + 0.4 * dies(0.1875) * tone(t, 5000.0)
                + 0.1 * tone(t, 440.0)
        });
        let calm = analyse_sound(&calm).unwrap();
        let party = analyse_sound(&party).unwrap();
        assert_eq!(calm.bpm, None, "a steady tone has no beat");
        assert!(calm.energy < 0.35, "{calm:?}");
        assert!(party.energy > 0.6, "{party:?}");
    }

    #[test]
    fn an_opus_song_is_heard_and_its_loudness_measured() {
        let p = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/clips/st.webm");
        let s = analyse_sound(&p).unwrap();
        assert!((s.lufs.unwrap() + 30.8).abs() < 0.3, "{s:?}");
    }

    #[test]
    fn what_cannot_be_heard_is_a_plain_error() {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("a.webm");
        std::fs::write(&p, b"x").unwrap();
        assert!(analyse_sound(&p).is_err());
        let p = wav(dir.path(), "s.wav", 1.0, |t| tone(t, 440.0));
        assert!(analyse_sound(&p).unwrap_err().contains("too short"));
        assert!(analyse_sound(&dir.path().join("gone.mp3")).is_err());
    }
}
