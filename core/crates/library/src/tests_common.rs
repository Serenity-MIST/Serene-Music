//! Helpers shared by the unit tests of every store module.

use crate::SqliteStore;
use serene_types::*;

/// A fresh in-memory store.
pub(crate) fn store() -> SqliteStore {
    SqliteStore::open_in_memory().expect("open in-memory store")
}

/// An artist with a fixed id.
pub(crate) fn artist(id: &str, name: &str) -> Artist {
    Artist {
        id: SereneId::from(id),
        name: name.to_string(),
        ..Default::default()
    }
}

/// A track by one artist (the artist must be upserted first).
pub(crate) fn track(id: &str, title: &str, artist: &Artist) -> Track {
    Track {
        id: SereneId::from(id),
        title: title.to_string(),
        artists: vec![ArtistCredit {
            artist_id: artist.id.clone(),
            name: artist.name.clone(),
            featured: false,
        }],
        artist_display: artist.name.clone(),
        duration_ms: Some(200_000),
        ..Default::default()
    }
}
