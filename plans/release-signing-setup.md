# Release signing: what you need to set up

Every release APK must be signed with the same key, every time. Android only lets an update install over an older version if both were signed with the same key. Until now the release build used the debug key. The build now uses your own release key when it finds one.

## How it works

- `app/android/app/build.gradle.kts` signs the release build with a key from `app/android/key.properties` (a file that is never committed) or from these environment variables: `SERENE_KEYSTORE_FILE`, `SERENE_KEYSTORE_PASSWORD`, `SERENE_KEY_ALIAS`, `SERENE_KEY_PASSWORD`.
- If none of those are given, release builds on your PC fall back to the debug key, so they still install. Those APKs cannot update a build signed with the real key.
- On GitHub, the release workflow (`.github/workflows/release.yml`) turns four secrets into that `key.properties` file, builds, then checks the APKs are not signed with the debug key and fails if they are. It deletes the key files at the end.

## 1. Make the key (once)

You need Java installed. Use the one in `tools\jdk17\bin`:

```
tools\jdk17\bin\keytool -genkeypair -v -keystore serene-release.jks -alias serene -keyalg RSA -keysize 2048 -validity 10000
```

It asks for a password (use a long one), then your name and so on (any answer is fine). Write down:

- the keystore password
- the key alias (`serene` above)
- the key password (you can press Enter to use the same as the keystore password; then it is the same value)

Do not put the file inside the repo folder. Keep it somewhere private, for example `C:\Users\<you>\keys\`. The repo ignores `*.jks`, `*.keystore` and `key.properties`, but do not rely on that.

## 2. Back it up now

**Back up `serene-release.jks` and the passwords straight away: a copy on a USB stick and a copy in your password manager or private cloud storage.** If you lose the key or the passwords you can never publish an update that installs over the old app. Everyone would have to uninstall and lose their local data. Nobody, including Google and GitHub, can recover it for you.

Never email it or post it. Anyone who has the file and passwords can publish fake updates that install as Serene.

## 3. Add the four GitHub secrets

In the GitHub repo: Settings, Secrets and variables, Actions, New repository secret. Add:

| Secret name | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | the keystore file as text (see below) |
| `ANDROID_KEYSTORE_PASSWORD` | the keystore password |
| `ANDROID_KEY_ALIAS` | the alias (`serene`) |
| `ANDROID_KEY_PASSWORD` | the key password |

To get the file as text, in PowerShell:

```
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\path\to\serene-release.jks")) | Set-Clipboard
```

Then paste into the secret. (If the secret is missing, the release workflow stops straight away with a clear error.)

## 4. Check it worked

Push a version tag as usual. In the Android job, the step "Check the APKs use the release key, not the debug key" prints the certificate fingerprint for each APK. Write that SHA-256 down. Every later release must show the same one.

## Good to know

- The first release signed with the new key cannot install over a copy of the app that was signed with the debug key (for example a test build already on the phone). Uninstall that one once, or keep using it separately. After that, updates install over each other.
- Debug and profile builds are named "Serene Dev" and have an amber band on the icon. They are never signed with the release key.
- The default release build id is still `music.serene.app.test` ("Serene Test") unless built with `-PsereneProd=true`. The release workflow does not pass that flag, so check which one you want published before the first public release. (Not changed here.)
