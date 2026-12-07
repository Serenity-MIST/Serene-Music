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

/// Read tags, duration and cover presence from an audio file.
pub(crate) fn read_tags(path: &Path) -> Result<LocalTags, lofty::error::LoftyError> {
    let tagged = lofty::read_from_path(path)?;
    let duration = tagged.properties().duration().as_millis() as u64;
    let mut out = LocalTags {
        duration_ms: (duration > 0).then_some(duration),
        ..Default::default()
    };
    let Some(tag) = tagged.primary_tag().or_else(|| tagged.first_tag()) else {
        return Ok(out);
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
    Ok(out)
}
