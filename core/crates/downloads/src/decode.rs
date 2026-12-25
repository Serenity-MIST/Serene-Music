//! One decode loop for everything that listens to a saved file (loudness,
//! tempo and energy). Pure Rust: `symphonia` for mp3, aac/m4a, ogg vorbis,
//! flac and wav, `opus-pure` for Opus (webm and ogg).
//!
//! Samples are handed over packet by packet, so a whole decoded song is never
//! in memory.

use std::fs::File;
use std::io::ErrorKind;
use std::path::Path;
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{CODEC_TYPE_NULL, CODEC_TYPE_OPUS, DecoderOptions};
use symphonia::core::errors::Error as SymError;
use symphonia::core::formats::{FormatOptions, FormatReader};
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// Decode `path`, calling `each(sample rate, channels, interleaved samples)`
/// for every packet, until it answers false (heard enough). `Err` says why the file could not be read. A cut-off
/// tail is not an error: the part that decoded counts.
pub(crate) fn decode_file(
    path: &Path,
    each: impl FnMut(u32, usize, &[f32]) -> Result<bool, String>,
) -> Result<(), String> {
    // The readers can panic on a damaged file: that is one song without a
    // number, nothing more.
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| decode_inner(path, each)))
        .unwrap_or_else(|_| Err("the file is damaged".into()))
}

fn decode_inner(
    path: &Path,
    mut each: impl FnMut(u32, usize, &[f32]) -> Result<bool, String>,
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
    if track.codec_params.codec == CODEC_TYPE_OPUS {
        let head = track.codec_params.extra_data.clone();
        return decode_opus(format.as_mut(), track_id, head.as_deref(), each);
    }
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
            fed = true;
            if !each(spec.rate, channels, buf.samples())? {
                break;
            }
        }
    }
    if fed {
        Ok(())
    } else {
        Err("no audio could be decoded".into())
    }
}

/// Opus always decodes at this rate.
const OPUS_RATE: u32 = 48_000;
/// Longest Opus packet (120 ms), in samples per channel.
const OPUS_MAX_FRAME: usize = 5760;

/// The Opus part of [`decode_file`]. `head` is the file's `OpusHead`.
fn decode_opus(
    format: &mut dyn FormatReader,
    track_id: u32,
    head: Option<&[u8]>,
    mut each: impl FnMut(u32, usize, &[f32]) -> Result<bool, String>,
) -> Result<(), String> {
    let head = head.unwrap_or_default();
    let channels = usize::from(head.get(9).copied().unwrap_or(2));
    // Family 0 is mono or stereo; surround sound is stored another way.
    if !(1..=2).contains(&channels) || head.get(18).is_some_and(|family| *family != 0) {
        return Err("surround sound in Opus can't be measured".into());
    }
    // How much the player turns the file up or down (dB, in 256ths).
    let gain = match (head.get(16), head.get(17)) {
        (Some(a), Some(b)) => 10f32.powf(f32::from(i16::from_le_bytes([*a, *b])) / 256.0 / 20.0),
        _ => 1.0,
    };
    let mut decoder = opus_pure::OpusDecoder::new(OPUS_RATE as i32, channels)
        .map_err(|e| format!("cannot decode this codec: {e}"))?;
    let mut pcm = vec![0f32; OPUS_MAX_FRAME * channels];
    let mut fed = false;
    // A cut-off tail ends the loop: the part that decoded counts.
    while let Ok(packet) = format.next_packet() {
        if packet.track_id() != track_id {
            continue;
        }
        // One bad packet: skip it.
        let Ok(n) = decoder.decode(&packet.data, OPUS_MAX_FRAME, &mut pcm) else {
            continue;
        };
        let Some(samples) = pcm.get_mut(..n * channels).filter(|s| !s.is_empty()) else {
            continue;
        };
        for x in samples.iter_mut() {
            *x *= gain;
        }
        fed = true;
        if !each(OPUS_RATE, channels, samples)? {
            break;
        }
    }
    if fed {
        Ok(())
    } else {
        Err("no audio could be decoded".into())
    }
}
