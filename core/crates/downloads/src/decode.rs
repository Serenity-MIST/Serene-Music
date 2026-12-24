//! One decode loop for everything that listens to a saved file (loudness,
//! tempo and energy). Pure Rust (`symphonia`): mp3, aac/m4a, ogg vorbis, flac
//! and wav. Opus has no decoder there and is reported as an error.
//!
//! Samples are handed over packet by packet, so a whole decoded song is never
//! in memory.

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

/// Decode `path`, calling `each(sample rate, channels, interleaved samples)`
/// for every packet. `Err` says why the file could not be read. A cut-off
/// tail is not an error: the part that decoded counts.
pub(crate) fn decode_file(
    path: &Path,
    mut each: impl FnMut(u32, usize, &[f32]) -> Result<(), String>,
) -> Result<(), String> {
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

    let mut samples: Option<SampleBuffer<f32>> = None;
    let mut fed = false;
    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(SymError::IoError(e)) if e.kind() == ErrorKind::UnexpectedEof => break,
            Err(SymError::ResetRequired) => break,
            Err(e) if !fed => return Err(format!("cannot read the file: {e}")),
            // A cut-off tail: the part that decoded is what we measure.
            Err(_) => break,
        };
        if packet.track_id() != track_id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(d) => d,
            // One bad frame: skip it.
            Err(SymError::DecodeError(_)) => continue,
            Err(e) if !fed => return Err(format!("cannot decode: {e}")),
            Err(_) => break,
        };
        let spec = *decoded.spec();
        let channels = spec.channels.count();
        let need = decoded.capacity() as u64;
        if samples
            .as_ref()
            .is_none_or(|s| (s.capacity() as u64) < need * channels as u64)
        {
            samples = Some(SampleBuffer::<f32>::new(need, spec));
        }
        let Some(buf) = samples.as_mut() else {
            continue;
        };
        buf.copy_interleaved_ref(decoded);
        if !buf.samples().is_empty() {
            each(spec.rate, channels, buf.samples())?;
            fed = true;
        }
    }
    if fed {
        Ok(())
    } else {
        Err("no audio could be decoded".into())
    }
}
