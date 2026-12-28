# Privacy policy

*Last changed: 28 December 2026*

Serene is a free, open-source music app for Android and Windows, made by one person. It has no ads, no analytics and no trackers. Nothing about you is sold or shared for advertising.

This page says what Serene keeps, where, and who else gets to see something.

## What stays on your device

Your library, playlists, listening history, downloads, settings and logs are kept on your phone or PC. You can use Serene without an account, and then they stay there.

Music files on your device are only read so that Serene can play them. They are never uploaded.

## If you sign in

An account is only for sync: the same library on your phone and your PC. Serene then keeps on its server (hosted by [Supabase](https://supabase.com/privacy)):

- your email address, and your password in a form nobody can read back
- your library, likes, playlists and their covers, the artists you follow, and what you played and when
- the names of your devices and what is playing, so that one can control the other
- your settings, and the links of the sources and plugins you added
- a weekly backup of the above
- keys and passwords for plugins or AI, if you choose to sync them. These are locked on your device with your own passphrase first, so the server cannot read them

Rules on the server let each account read only its own data. Apart from those locked keys, this data is not end-to-end encrypted: the person who runs the server could technically see it. If you would rather not depend on that, you can use [a server of your own](supabase/README.md).

Downloads, music files, logs and the songs in your phone's folders are never synced.

## Services Serene talks to

To find songs, covers and lyrics, Serene asks other services. They see your internet address and what was asked, such as a song or artist name, as with any website. They have their own privacy policies.

| When | Who |
|---|---|
| Song details, covers and artist photos | MusicBrainz, Cover Art Archive, Deezer, iTunes |
| Lyrics | LRCLIB |
| Importing a playlist | Spotify or YouTube, whichever the link is from |
| Playing music | The sources you added yourself |
| Other plugins you add | The services that plugin names |
| Looking for updates and themes | GitHub |

You can turn plugins off in Settings.

## AI, if you add a key

AI features are off until you add your own key. When you use one, Serene sends the AI service you chose what it needs to answer: your question, the song that is playing, the names of some songs you played lately, how often you played your top songs and artists, the lyrics you asked about, or the titles of songs it has to recognise. That service's own policy applies.

## Logs

Serene writes a log on your device to help find problems. It holds song names, what the app did, and facts about your device. Passwords, keys, email addresses and what you type are left out.

A log leaves your device only when you press **Send log**. It is locked with a code that only you get, so only people you give the code to can read it. It is no longer readable after 3 days, and is removed after that.

## What Serene may use on your phone

- **Music and audio files**: to play songs on your device
- **Notifications**: the player controls, downloads and alarms
- **Alarms and starting with the phone**: for the alarm clock
- **Installing apps**: only for updates of Serene itself

## Themes and plugins

They are made by other people and come from GitHub. A theme can only draw. A plugin can reach only the services it names. Add only those you trust.

## Your data is yours

- **Delete what is on a device:** remove Serene, or clear its data.
- **Delete your account and what is on the server, or get a copy:** ask through [an issue](https://github.com/Serenity-MIST/Serene-Music/issues). Issues are public, so do not write your email address there; you will be told how to go on privately.

## Children

Serene is not made for children under 13, and accounts are not meant for them.

## Changes

If this policy changes, the new one is on this page with a new date, and every older version can be seen in its [history](https://github.com/Serenity-MIST/Serene-Music/commits/main/PRIVACY.md).
