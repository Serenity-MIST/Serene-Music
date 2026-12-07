//! Made-for-you mixes, built on the device. Used by Home and the Mix screen.

use crate::models::Mix;
use crate::{convert, state};

/// Every cached mix, without rebuilding (fast). Used by: Home "Made for you".
pub async fn home_mixes() -> anyhow::Result<Vec<Mix>> {
    Ok(convert::vec(state::services()?.mixes.all().await?))
}

/// Up to 6 daily mixes grouped by the styles you listen to. Rebuilt at most
/// once a day unless `force`. Used by: Home, pull to refresh.
pub async fn daily_mixes(force: bool) -> anyhow::Result<Vec<Mix>> {
    Ok(convert::vec(
        state::services()?.mixes.daily_mixes(force).await?,
    ))
}

/// Your Top Songs for a year. Used by: Home, Recap.
pub async fn top_songs_mix(year: i32) -> anyhow::Result<Mix> {
    Ok(state::services()?.mixes.top_songs(year).await?.into())
}

/// Songs you've played most in the last 30 days. Used by: Home.
pub async fn on_repeat_mix() -> anyhow::Result<Mix> {
    Ok(state::services()?.mixes.on_repeat().await?.into())
}

/// New releases from artists you follow (last 14 days). Used by: Home.
pub async fn release_radar_mix() -> anyhow::Result<Mix> {
    Ok(state::services()?.mixes.release_radar().await?.into())
}

/// Rebuild every mix now. Used by: Home pull to refresh, Settings.
pub async fn refresh_mixes() -> anyhow::Result<Vec<Mix>> {
    Ok(convert::vec(state::services()?.mixes.refresh_all().await?))
}

/// One cached mix by id ("daily:1", "on-repeat", ...), or None. Used by: Mix screen.
pub async fn get_mix(mix_id: String) -> anyhow::Result<Option<Mix>> {
    let all = state::services()?.mixes.all().await?;
    Ok(all.into_iter().find(|m| m.id == mix_id).map(Into::into))
}
