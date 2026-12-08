# Release signing: what you need to set up

Every release APK must be signed with a key Android trusts as the same owner. Phones that already have Serene installed were signed with the old debug key (the one in `C:\Users\USER1\.android\debug.keystore`). From now on releases are signed with your new release key. The release build also adds a "key rotation" proof, so those phones can update in place with no uninstall, and no data lost.

## How it works

- `app/android/app/build.gradle.kts` signs the release build with a key from `app/android/key.properties` (never committed) or from the environment variables `SERENE_KEYSTORE_FILE`, `SERENE_KEYSTORE_PASSWORD`, `SERENE_KEY_ALIAS`, `SERENE_KEY_PASSWORD`. With neither, local release builds fall back to the debug key so they still install.
- On GitHub, `.github/workflows/release.yml` builds the real app (`music.serene.app`, built with `sereneProd=true`), signs it with the release key, then, if the old keystore secret is set, re-signs every APK with `scripts/sign-with-rotation.sh`. That script makes a lineage file (old key, then new key) and signs with both. Then `scripts/check-apk-signer.sh` checks the release key is the newest signer. The key files are deleted at the end.
- Android 9 and newer (API 28+) see the new key and follow the proof back to the old one, so they accept the update. Android 7 and 8 (the app's minimum is Android 7, API 24) cannot read the proof, so those phones are shown the old key and also accept the update.
- You can leave the old-key secret out. Then the APKs carry only the release key, and phones signed with the debug key will refuse the update.

## a. Make the release key (once)

Use the Java in `tools\jdk17\bin`. Keep the file outside the repo, for example in `C:\Users\USER1\keys\`:

```
tools\jdk17\bin\keytool -genkeypair -v -keystore C:\Users\USER1\keys\serene-release.jks -alias serene -keyalg RSA -keysize 2048 -validity 10000
```

It asks for a password (a long one), then your name and so on (any answer is fine). Write down the keystore password, the alias (`serene`) and the key password (press Enter to reuse the keystore password).

## b. Back it up now

Back up two files straight away, each in two places (a USB stick, plus your password manager or private cloud storage):

- `serene-release.jks`, with its passwords.
- `C:\Users\USER1\.android\debug.keystore`. Every future release needs this old key for as long as any phone still has an old install. If it is lost, those phones can no longer update in place.

If you lose the release key you can never publish an update that installs over the app. Nobody, including Google and GitHub, can recover it. Never email or post either file: anyone with the file and passwords can publish fake updates.

## c. Set the GitHub secrets

Run these from PowerShell. The two file ones read the file and pipe it in. For the password ones, `gh` asks you to type the value, so it never appears on a command line:

```
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\Users\USER1\keys\serene-release.jks")) | gh secret set ANDROID_KEYSTORE_BASE64 --repo Serenity-MIST/Serene-Music
gh secret set ANDROID_KEYSTORE_PASSWORD --repo Serenity-MIST/Serene-Music
gh secret set ANDROID_KEY_ALIAS --repo Serenity-MIST/Serene-Music
gh secret set ANDROID_KEY_PASSWORD --repo Serenity-MIST/Serene-Music
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\Users\USER1\.android\debug.keystore")) | gh secret set ANDROID_OLD_KEYSTORE_BASE64 --repo Serenity-MIST/Serene-Music
```

At each prompt type the value and press Enter (the alias is `serene`). The old key's alias and passwords default to the standard debug values (`androiddebugkey` and `android`), so you do not need to set them. Only if you ever use a different old keystore, also set `ANDROID_OLD_KEY_ALIAS` and `ANDROID_OLD_KEYSTORE_PASSWORD` the same way.

If `ANDROID_KEYSTORE_BASE64` is missing, the release workflow stops straight away with a clear error.

## d. Local release builds on another PC

Copy `serene-release.jks` over (by USB, not email) and make `app/android/key.properties` (it is gitignored):

```
storeFile=C:\\path\\to\\serene-release.jks
storePassword=the keystore password
keyAlias=serene
keyPassword=the key password
```

Local builds are signed with the release key only (no rotation proof), so a phone that has the debug-signed app will not accept them as an update. Use the GitHub release for those phones.

## Check it worked

Push a version tag as usual. In the Android job, "Check the APKs are signed with the release key" prints the release key's SHA-256 and each APK's signers. Write the release one down. Every later release must show the same one.

## Good to know

- Debug and profile builds are named "Serene Dev" and have an amber band on the icon. They are never signed with the release key.
- The release workflow now builds the real app id `music.serene.app` ("Serene"). Local release builds still default to `music.serene.app.test` unless built with `sereneProd=true`.
