//! Integrated loudness (EBU R128) of a decoded audio file, in LUFS.
//!
//! Pure Rust (`symphonia` decodes, `ebur128` measures), so it builds for
//! Android. Decodes mp3, aac/m4a, ogg vorbis, flac and wav. Opus (ogg or
//! webm) has no decoder in symphonia: those files are reported as unsupported
//! and the caller skips them.

use crate::decode::decode_file;
use ebur128::{EbuR128, Mode};
use std::path::Path;

/// Loudness in LUFS, `Ok(None)` for silence. `Err` says why the file could
/// not be measured (unsupported codec, broken file, no audio).
pub(crate) fn measure_lufs(path: &Path) -> Result<Option<f32>, String> {
    let mut meter: Option<EbuR128> = None;
    decode_file(path, |rate, channels, samples| {
        let m = match &mut meter {
            Some(m) => m,
            none => none.insert(
                EbuR128::new(channels as u32, rate, Mode::I)
                    .map_err(|e| format!("cannot measure this audio: {e:?}"))?,
            ),
        };
        m.add_frames_f32(samples)
            .map_err(|e| format!("measuring failed: {e:?}"))
    })?;
    let m = meter.ok_or("no audio could be decoded")?;
    let l = m
        .loudness_global()
        .map_err(|e| format!("measuring failed: {e:?}"))?;
    Ok((l.is_finite() && l < 10.0).then_some(l as f32))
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
}
