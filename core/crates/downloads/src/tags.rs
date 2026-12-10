//! Writing tags and covers into downloaded files, reading tags of local files.

use lofty::config::WriteOptions;
use lofty::file::{AudioFile, TaggedFileExt};
use lofty::picture::{MimeType, Picture, PictureType};
use lofty::prelude::*;
use lofty::tag::{ItemKey, Tag};
use serene_types::{LocalTags, Track};
use std::path::Path;

/// A cover image and its mime type.
pub(crate) struct Cover {
    pub data: Vec<u8>,
    pub mime: Option<MimeType>,
}

/// Guess the mime type from the first bytes.
pub(crate) fn sniff_mime(data: &[u8]) -> Option<MimeType> {
    if data.starts_with(&[0xFF, 0xD8]) {
        Some(MimeType::Jpeg)
    } else if data.starts_with(&[0x89, b'P', b'N', b'G']) {
        Some(MimeType::Png)
    } else if data.starts_with(b"GIF8") {
        Some(MimeType::Gif)
    } else if data.starts_with(b"BM") {
        Some(MimeType::Bmp)
    } else {
        None
    }
}

/// Write title, artist, album, numbers, year, ISRC and cover into `path`.
pub(crate) fn write_tags(
    path: &Path,
    track: &Track,
    cover: Option<Cover>,
) -> Result<(), lofty::error::LoftyError> {
    let mut tagged = lofty::read_from_path(path)?;
    if tagged.primary_tag().is_none() {
        let tt = tagged.primary_tag_type();
        tagged.insert_tag(Tag::new(tt));
    }
    let Some(tag) = tagged.primary_tag_mut() else {
        return Ok(());
    };
    tag.set_title(track.title.clone());
    tag.set_artist(track.artist_display.clone());
    if let Some(a) = &track.album_title {
        tag.set_album(a.clone());
    }
    if let Some(n) = track.track_number {
        tag.set_track(n);
    }
    if let Some(n) = track.disc_number {
        tag.set_disk(n);
    }
    if let Some(y) = track
        .release_date
        .as_deref()
        .and_then(|d| d.get(..4))
        .and_then(|y| y.parse::<u32>().ok())
    {
        tag.set_year(y);
    }
    if let Some(isrc) = &track.isrc {
        tag.insert_text(ItemKey::Isrc, isrc.clone());
    }
    if let Some(c) = cover {
        tag.remove_picture_type(PictureType::CoverFront);
        tag.push_picture(Picture::new_unchecked(
            PictureType::CoverFront,
            c.mime,
            None,
            c.data,
        ));
    }
    tagged.save_to_path(path, WriteOptions::default())
}

/// Tags, duration and cover presence of an opened audio file.
fn tags_of(tagged: &lofty::file::TaggedFile) -> LocalTags {
    let duration = tagged.properties().duration().as_millis() as u64;
    let mut out = LocalTags {
        duration_ms: (duration > 0).then_some(duration),
        ..Default::default()
    };
    let Some(tag) = tagged.primary_tag().or_else(|| tagged.first_tag()) else {
        return out;
    };
    let clean = |s: Option<std::borrow::Cow<'_, str>>| {
        s.map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
    };
    out.title = clean(tag.title());
    out.artists = tag
        .get_strings(&ItemKey::TrackArtist)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    out.album = clean(tag.album());
    out.album_artist = tag
        .get_string(&ItemKey::AlbumArtist)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    out.track_number = tag.track();
    out.disc_number = tag.disk();
    out.year = tag.year().map(|y| y.to_string());
    out.genre = clean(tag.genre());
    out.isrc = tag
        .get_string(&ItemKey::Isrc)
        .map(|s| s.replace('-', "").trim().to_ascii_uppercase())
        .filter(|s| !s.is_empty());
    out.mbid = tag
        .get_string(&ItemKey::MusicBrainzRecordingId)
        .map(str::to_string)
        .filter(|s| !s.is_empty());
    out.has_cover = tag.picture_count() > 0;
    out
}

/// ReplayGain 2.0 reference loudness: a track with `REPLAYGAIN_TRACK_GAIN` of
/// `g` dB measures `-18 - g` LUFS.
const REPLAYGAIN_REFERENCE_LUFS: f32 = -18.0;
/// R128 (Opus) reference loudness: `R128_TRACK_GAIN` brings a track to -23
/// LUFS, so a track with gain `g` dB measures `-23 - g` LUFS.
const R128_REFERENCE_LUFS: f32 = -23.0;

/// "-6.54 dB", "+3.2dB", "-6,5" -> dB. Anything not a sane number is `None`.
pub(crate) fn parse_gain_db(s: &str) -> Option<f32> {
    let t = s.trim();
    let t = t
        .strip_suffix("dB")
        .or_else(|| t.strip_suffix("db"))
        .or_else(|| t.strip_suffix("DB"))
        .unwrap_or(t)
        .trim()
        .replace(',', ".");
    let g: f32 = t.parse().ok()?;
    (g.is_finite() && g.abs() <= 60.0).then_some(g)
}

/// Loudness in LUFS from a ReplayGain track gain tag value (dB text).
pub(crate) fn lufs_from_replaygain(value: &str) -> Option<f32> {
    parse_gain_db(value).map(|g| REPLAYGAIN_REFERENCE_LUFS - g)
}

/// Loudness in LUFS from an Opus `R128_TRACK_GAIN` value (Q7.8 fixed point:
/// 256 units per dB, relative to -23 LUFS).
pub(crate) fn lufs_from_r128(value: &str) -> Option<f32> {
    let q: i32 = value.trim().parse().ok()?;
    let g = q as f32 / 256.0;
    (g.abs() <= 60.0).then_some(R128_REFERENCE_LUFS - g)
}

/// The track loudness a tag carries, as LUFS (what `Track::loudness_lufs`
/// holds). ReplayGain wins over R128 when both are there.
pub(crate) fn loudness_from_tag(tag: &Tag) -> Option<f32> {
    let sane = |l: f32| (-70.0..=0.0).contains(&l).then_some(l);
    if let Some(l) = tag
        .get_string(&ItemKey::ReplayGainTrackGain)
        .and_then(lufs_from_replaygain)
        .and_then(sane)
    {
        return Some(l);
    }
    // Vorbis comments: any other key (R128_*) is kept under its own name.
    // Some taggers write REPLAYGAIN_* in another case, which also lands here.
    let mut r128 = None;
    for item in tag.items() {
        let ItemKey::Unknown(k) = item.key() else {
            continue;
        };
        let Some(v) = item.value().text() else {
            continue;
        };
        if k.eq_ignore_ascii_case("REPLAYGAIN_TRACK_GAIN") {
            if let Some(l) = lufs_from_replaygain(v).and_then(sane) {
                return Some(l);
            }
        } else if k.eq_ignore_ascii_case("R128_TRACK_GAIN") {
            r128 = lufs_from_r128(v).and_then(sane);
        }
    }
    r128
}

/// Tags plus the loudness the tags carry (read once).
pub(crate) fn read_tags_and_loudness(
    path: &Path,
) -> Result<(LocalTags, Option<f32>), lofty::error::LoftyError> {
    let tagged = lofty::read_from_path(path)?;
    let loudness = tagged
        .primary_tag()
        .and_then(loudness_from_tag)
        .or_else(|| tagged.tags().iter().find_map(loudness_from_tag));
    Ok((tags_of(&tagged), loudness))
}

/// Only the loudness of a file's tags (`None` when untagged or unreadable).
pub(crate) fn read_loudness_lufs(path: &Path) -> Option<f32> {
    let tagged = lofty::read_from_path(path).ok()?;
    tagged
        .primary_tag()
        .and_then(loudness_from_tag)
        .or_else(|| tagged.tags().iter().find_map(loudness_from_tag))
}

#[cfg(test)]
mod loudness_tests {
    use super::*;

    fn close(got: Option<f32>, want: f32) -> bool {
        got.is_some_and(|g| (g - want).abs() < 0.001)
    }

    #[test]
    fn replaygain_text_becomes_lufs_on_the_minus_18_reference() {
        assert!(close(lufs_from_replaygain("-6.54 dB"), -11.46));
        assert!(close(lufs_from_replaygain("+3.2dB"), -21.2));
        assert!(close(lufs_from_replaygain(" -6,5 DB "), -11.5));
        assert_eq!(lufs_from_replaygain("loud"), None);
        assert_eq!(lufs_from_replaygain("999 dB"), None);
    }

    #[test]
    fn r128_is_q7_8_on_the_minus_23_reference() {
        // -2.0 dB (-512) brings the track to -23, so it was at -21.
        assert_eq!(lufs_from_r128("-512"), Some(-21.0));
        assert_eq!(lufs_from_r128("256"), Some(-24.0));
        assert_eq!(lufs_from_r128("x"), None);
    }

    fn tag_with(key: ItemKey, value: &str) -> Tag {
        let mut t = Tag::new(lofty::tag::TagType::VorbisComments);
        t.push_unchecked(lofty::tag::TagItem::new(
            key,
            lofty::tag::ItemValue::Text(value.to_string()),
        ));
        t
    }

    #[test]
    fn a_tag_gives_its_loudness_and_untagged_gives_none() {
        let t = tag_with(ItemKey::ReplayGainTrackGain, "-4.00 dB");
        assert_eq!(loudness_from_tag(&t), Some(-14.0));
        let o = tag_with(ItemKey::Unknown("R128_TRACK_GAIN".into()), "-768");
        assert_eq!(loudness_from_tag(&o), Some(-20.0));
        let n = tag_with(ItemKey::TrackTitle, "Song");
        assert_eq!(loudness_from_tag(&n), None);
        // Nonsense (a track at +10 LUFS) is dropped.
        let bad = tag_with(ItemKey::ReplayGainTrackGain, "-28 dB");
        assert_eq!(loudness_from_tag(&bad), None);
    }
}
