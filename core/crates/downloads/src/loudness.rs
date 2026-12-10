//! Integrated loudness (EBU R128) of a decoded audio file, in LUFS.
//!
//! Pure Rust (`symphonia` decodes, `ebur128` measures), so it builds for
//! Android. Decodes mp3, aac/m4a, ogg vorbis, flac and wav. Opus (ogg or
//! webm) has no decoder in symphonia: those files are reported as unsupported
//! and the caller skips them.

use ebur128::{EbuR128, Mode};
use std::fs::File;
use std::io::ErrorKind;
use std::path::Path;
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{CODEC_TYPE_NULL, DecoderOptions};
use symphonia::core::errors::Error as SymError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// Loudness in LUFS, `Ok(None)` for silence. `Err` says why the file could
/// not be measured (unsupported codec, broken file, no audio).
pub(crate) fn measure_lufs(path: &Path) -> Result<Option<f32>, String> {
    let file = File::open(path).map_err(|e| format!("cannot open: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }
    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| format!("not a format that can be measured: {e}"))?;
    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or("no audio track")?;
    let track_id = track.id;
    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .map_err(|e| format!("cannot decode this codec: {e}"))?;

    let mut meter: Option<EbuR128> = None;
    let mut samples: Option<SampleBuffer<f32>> = None;
    let mut fed = 0u64;
    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(SymError::IoError(e)) if e.kind() == ErrorKind::UnexpectedEof => break,
            Err(SymError::ResetRequired) => break,
            Err(e) => {
                if fed == 0 {
                    return Err(format!("cannot read the file: {e}"));
                }
                // A cut-off tail: the part that decoded is what we measure.
                break;
            }
        };
        if packet.track_id() != track_id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(d) => d,
            // One bad frame: skip it.
            Err(SymError::DecodeError(_)) => continue,
            Err(e) => {
                if fed == 0 {
                    return Err(format!("cannot decode: {e}"));
                }
                break;
            }
        };
        let spec = *decoded.spec();
        if meter.is_none() {
            let channels = spec.channels.count() as u32;
            meter = Some(
                EbuR128::new(channels, spec.rate, Mode::I)
                    .map_err(|e| format!("cannot measure this audio: {e:?}"))?,
            );
        }
        let need = decoded.capacity() as u64;
        if samples
            .as_ref()
            .is_none_or(|s| (s.capacity() as u64) < need * spec.channels.count() as u64)
        {
            samples = Some(SampleBuffer::<f32>::new(need, spec));
        }
        let (Some(m), Some(buf)) = (meter.as_mut(), samples.as_mut()) else {
            continue;
        };
        buf.copy_interleaved_ref(decoded);
        m.add_frames_f32(buf.samples())
            .map_err(|e| format!("measuring failed: {e:?}"))?;
        fed += buf.samples().len() as u64;
    }
    let Some(m) = meter else {
        return Err("no audio could be decoded".into());
    };
    if fed == 0 {
        return Err("no audio could be decoded".into());
    }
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
