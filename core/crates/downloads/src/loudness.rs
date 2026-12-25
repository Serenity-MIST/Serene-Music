//! Integrated loudness (EBU R128) of a decoded audio file, in LUFS.
//!
//! Pure Rust (see `decode`), so it builds for Android.

use crate::decode::decode_file;
use ebur128::{EbuR128, Mode};
use std::path::Path;

/// Anything after this is not listened to (a DJ set says enough by then).
const MAX_SECS: u64 = 20 * 60;

/// Adds up the loudness of decoded samples.
#[derive(Default)]
pub(crate) struct Loudness {
    meter: Option<EbuR128>,
    frames: u64,
}

impl Loudness {
    /// False once enough was heard.
    pub(crate) fn add(
        &mut self,
        rate: u32,
        channels: usize,
        samples: &[f32],
    ) -> Result<bool, String> {
        let m = match &mut self.meter {
            Some(m) => m,
            none => none.insert(
                EbuR128::new(channels as u32, rate, Mode::I)
                    .map_err(|e| format!("cannot measure this audio: {e:?}"))?,
            ),
        };
        m.add_frames_f32(samples)
            .map_err(|e| format!("measuring failed: {e:?}"))?;
        self.frames += (samples.len() / channels.max(1)) as u64;
        Ok(self.frames < MAX_SECS * u64::from(rate))
    }

    /// In LUFS, `None` for silence.
    pub(crate) fn lufs(&self) -> Result<Option<f32>, String> {
        let m = self.meter.as_ref().ok_or("no audio could be decoded")?;
        let l = m
            .loudness_global()
            .map_err(|e| format!("measuring failed: {e:?}"))?;
        Ok((l.is_finite() && l < 10.0).then_some(l as f32))
    }
}

/// Loudness in LUFS, `Ok(None)` for silence. `Err` says why the file could
/// not be measured (unsupported codec, broken file, no audio).
pub(crate) fn measure_lufs(path: &Path) -> Result<Option<f32>, String> {
    let mut l = Loudness::default();
    decode_file(path, |rate, channels, samples| {
        l.add(rate, channels, samples)
    })?;
    l.lufs()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A 16-bit stereo WAV of a 1 kHz sine at `dbfs` for `secs` seconds.
    pub(crate) fn sine_wav(dbfs: f64, secs: u32) -> Vec<u8> {
        let rate = 48_000u32;
        let amp = 10f64.powf(dbfs / 20.0) * f64::from(i16::MAX);
        let frames = rate * secs;
        let mut data = Vec::with_capacity(frames as usize * 4);
        for n in 0..frames {
            let v = (amp
                * (2.0 * std::f64::consts::PI * 1000.0 * f64::from(n) / f64::from(rate)).sin())
                as i16;
            data.extend(v.to_le_bytes());
            data.extend(v.to_le_bytes());
        }
        let mut out = Vec::new();
        out.extend(b"RIFF");
        out.extend((36 + data.len() as u32).to_le_bytes());
        out.extend(b"WAVEfmt ");
        out.extend(16u32.to_le_bytes());
        out.extend(1u16.to_le_bytes());
        out.extend(2u16.to_le_bytes());
        out.extend(rate.to_le_bytes());
        out.extend((rate * 4).to_le_bytes());
        out.extend(4u16.to_le_bytes());
        out.extend(16u16.to_le_bytes());
        out.extend(b"data");
        out.extend((data.len() as u32).to_le_bytes());
        out.extend(data);
        out
    }

    #[test]
    fn a_sine_wav_measures_to_the_expected_lufs() {
        let dir = tempfile::tempdir().unwrap();
        for (dbfs, want) in [(-20.0, -20.0), (-14.0, -14.0)] {
            let p = dir.path().join("s.wav");
            std::fs::write(&p, sine_wav(dbfs, 3)).unwrap();
            let got = measure_lufs(&p).unwrap().unwrap();
            assert!((f64::from(got) - want).abs() <= 1.0, "{dbfs}: {got}");
        }
    }

    #[test]
    fn silence_has_no_loudness_and_broken_files_are_errors() {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("quiet.wav");
        std::fs::write(&p, sine_wav(-200.0, 1)).unwrap();
        assert_eq!(measure_lufs(&p).unwrap(), None);
        let b = dir.path().join("broken.mp3");
        std::fs::write(&b, b"this is not audio at all, just some words").unwrap();
        assert!(measure_lufs(&b).is_err());
        assert!(measure_lufs(&dir.path().join("missing.flac")).is_err());
    }

    fn clip(name: &str) -> std::path::PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/clips")
            .join(name)
    }

    /// What ffmpeg's `ebur128` filter says about the same files.
    #[test]
    fn opus_files_measure_like_ffmpeg() {
        for (name, want) in [("st.webm", -30.8), ("mono.webm", -34.7), ("st.opus", -30.8)] {
            let got = measure_lufs(&clip(name)).unwrap().unwrap();
            assert!((got - want).abs() < 0.3, "{name}: {got}");
        }
    }

    #[test]
    fn damaged_opus_files_never_panic() {
        let dir = tempfile::tempdir().unwrap();
        let whole = std::fs::read(clip("st.webm")).unwrap();
        let p = dir.path().join("cut.webm");
        std::fs::write(&p, &whole[..whole.len() / 2]).unwrap();
        // No number, or about the right one.
        if let Ok(Some(got)) = measure_lufs(&p) {
            assert!((got + 30.8).abs() < 1.5, "{got}");
        }
        let mut bad = whole;
        for (i, b) in bad.iter_mut().enumerate().skip(2000).step_by(7) {
            *b ^= i as u8;
        }
        std::fs::write(&p, &bad).unwrap();
        let _ = measure_lufs(&p);
        std::fs::write(&p, b"not a song").unwrap();
        assert!(measure_lufs(&p).is_err());
    }
}
