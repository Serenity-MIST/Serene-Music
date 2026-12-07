//! User overrides: which fields can be edited, validation, and applying them
//! on top of a merged row.

use crate::normalise::{normalise_isrc, normalise_mbid, valid_date};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;
use serene_types::{Album, Artist, EntityType, MetadataOverride, Result, SereneError, Track};

const TRACK_FIELDS: &[&str] = &[
    "title",
    "artist_display",
    "album_title",
    "duration_ms",
    "isrc",
    "mbid",
    "track_number",
    "disc_number",
    "explicit",
    "release_date",
    "bpm",
    "genres",
    "credits",
    "artwork_url",
];
const ALBUM_FIELDS: &[&str] = &[
    "title",
    "artist_display",
    "album_type",
    "release_date",
    "upc",
    "mbid",
    "label",
    "artwork_url",
    "track_count",
    "genres",
];
const ARTIST_FIELDS: &[&str] = &["name", "sort_name", "mbid", "artwork_url", "genres", "bio"];

/// The columns a user may override for an entity type.
pub fn editable_fields(entity_type: EntityType) -> &'static [&'static str] {
    match entity_type {
        EntityType::Track => TRACK_FIELDS,
        EntityType::Album => ALBUM_FIELDS,
        EntityType::Artist => ARTIST_FIELDS,
        _ => &[],
    }
}

fn bad(msg: impl Into<String>) -> SereneError {
    SereneError::InvalidInput(msg.into())
}

/// Check that `field` is an editable column of `entity_type` and that `value`
/// has the right type for it (and a sensible shape: non-empty title/name,
/// 12-character ISRC, valid MBID, "YYYY[-MM[-DD]]" dates).
pub fn validate(
    entity_type: EntityType,
    field: &str,
    value: &Value,
    current: &Value,
) -> Result<()> {
    let fields = editable_fields(entity_type);
    if fields.is_empty() {
        return Err(bad(format!("cannot edit {}", entity_type.as_str())));
    }
    if !fields.contains(&field) {
        return Err(bad(format!(
            "{field} is not an editable field of a {}",
            entity_type.as_str()
        )));
    }
    let text = value.as_str();
    match field {
        "title" | "name" if text.is_none_or(|s| s.trim().is_empty()) => {
            return Err(bad(format!("{field} must be a non-empty text")));
        }
        "isrc" if !value.is_null() && text.and_then(normalise_isrc).as_deref() != text => {
            return Err(bad(
                "isrc must be 12 upper-case letters/digits without dashes",
            ));
        }
        "mbid" if !value.is_null() && text.and_then(normalise_mbid).as_deref() != text => {
            return Err(bad("mbid must be a lower-case UUID"));
        }
        "release_date" if !value.is_null() && text.and_then(valid_date).as_deref() != text => {
            return Err(bad("release_date must be YYYY, YYYY-MM or YYYY-MM-DD"));
        }
        _ => {}
    }
    let mut candidate = current.clone();
    candidate
        .as_object_mut()
        .ok_or_else(|| bad("entity is not an object"))?
        .insert(field.to_string(), value.clone());
    let ok = match entity_type {
        EntityType::Track => serde_json::from_value::<Track>(candidate).is_ok(),
        EntityType::Album => serde_json::from_value::<Album>(candidate).is_ok(),
        _ => serde_json::from_value::<Artist>(candidate).is_ok(),
    };
    if ok {
        Ok(())
    } else {
        Err(bad(format!("the value does not fit {field}")))
    }
}

fn apply<T: Serialize + DeserializeOwned + Clone>(
    v: &T,
    ovs: &[MetadataOverride],
    editable: &[&str],
) -> T {
    let Ok(mut json) = serde_json::to_value(v) else {
        return v.clone();
    };
    let mut changed = false;
    for ov in ovs.iter().filter(|o| editable.contains(&o.field.as_str())) {
        let Some(obj) = json.as_object_mut() else {
            break;
        };
        let previous = obj.insert(ov.field.clone(), ov.value.clone());
        if serde_json::from_value::<T>(json.clone()).is_ok() {
            changed = true;
        } else {
            // A synced value of the wrong type must not break the whole row.
            tracing::warn!(field = %ov.field, "ignoring override with the wrong type");
            if let (Some(obj), Some(prev)) = (json.as_object_mut(), previous) {
                obj.insert(ov.field.clone(), prev);
            }
        }
    }
    if !changed {
        return v.clone();
    }
    serde_json::from_value(json).unwrap_or_else(|_| v.clone())
}

/// A track with every override applied.
pub fn apply_track(t: &Track, ovs: &[MetadataOverride]) -> Track {
    apply(t, ovs, TRACK_FIELDS)
}

/// An album with every override applied.
pub fn apply_album(a: &Album, ovs: &[MetadataOverride]) -> Album {
    apply(a, ovs, ALBUM_FIELDS)
}

/// An artist with every override applied.
pub fn apply_artist(a: &Artist, ovs: &[MetadataOverride]) -> Artist {
    apply(a, ovs, ARTIST_FIELDS)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn ov(field: &str, value: Value) -> MetadataOverride {
        MetadataOverride {
            entity_type: EntityType::Track,
            entity_id: "t".into(),
            field: field.into(),
            value,
            updated_at: 0,
        }
    }

    #[test]
    fn applies_and_skips_bad_values() {
        let t = Track {
            title: "A".into(),
            ..Default::default()
        };
        let out = apply_track(
            &t,
            &[
                ov("title", json!("B")),
                ov("bpm", json!("fast")),
                ov("id", json!("zzz")),
            ],
        );
        assert_eq!(out.title, "B");
        assert_eq!(out.bpm, None);
        assert_eq!(out.id, t.id);
    }

    #[test]
    fn validation() {
        let cur = serde_json::to_value(Track::default()).unwrap();
        assert!(validate(EntityType::Track, "title", &json!("x"), &cur).is_ok());
        assert!(validate(EntityType::Track, "title", &json!(""), &cur).is_err());
        assert!(validate(EntityType::Track, "title", &json!(3), &cur).is_err());
        assert!(validate(EntityType::Track, "bpm", &json!("x"), &cur).is_err());
        assert!(validate(EntityType::Track, "nope", &json!(1), &cur).is_err());
        assert!(validate(EntityType::Track, "id", &json!("x"), &cur).is_err());
        assert!(validate(EntityType::Track, "genres", &json!(["a", "b"]), &cur).is_ok());
        assert!(validate(EntityType::Track, "genres", &json!("a"), &cur).is_err());
        assert!(validate(EntityType::Track, "isrc", &json!("GB-ABC"), &cur).is_err());
        assert!(validate(EntityType::Track, "release_date", &json!("2020-05"), &cur).is_ok());
        assert!(validate(EntityType::Playlist, "name", &json!("x"), &cur).is_err());
    }
}
