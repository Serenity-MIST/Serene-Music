import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Test builds install as their own app next to anything else on the phone:
//   debug   -> music.serene.app.debug  ("Serene Dev", amber-band icon from src/debug/res)
//   profile -> music.serene.app         ("Serene Dev", same icon; Flutter copies debug before the
//                                        suffix below is set, so it keeps the plain id)
//   release -> music.serene.app.test   ("Serene Test")   (default during testing)
//   release -> music.serene.app        ("Serene")        with -PsereneProd=true
// flutter build apk --release -PsereneProd=true   (or put sereneProd=true in gradle.properties)
val sereneProd: Boolean = (project.findProperty("sereneProd") as String?)?.toBoolean() ?: false

// Release signing. Reads app/android/key.properties (gitignored; CI writes it from
// GitHub secrets) or, failing that, the SERENE_KEYSTORE_* environment variables.
// With neither, release falls back to the debug key so local builds still install.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
fun signingValue(prop: String, env: String): String? =
    (keyProps.getProperty(prop) ?: System.getenv(env))?.takeIf { it.isNotBlank() }
val releaseStoreFile = signingValue("storeFile", "SERENE_KEYSTORE_FILE")
val releaseStorePassword = signingValue("storePassword", "SERENE_KEYSTORE_PASSWORD")
val releaseKeyAlias = signingValue("keyAlias", "SERENE_KEY_ALIAS")
val releaseKeyPassword = signingValue("keyPassword", "SERENE_KEY_PASSWORD")
val haveReleaseKey = listOf(releaseStoreFile, releaseStorePassword, releaseKeyAlias, releaseKeyPassword).all { it != null }

android {
    namespace = "music.serene.serene_music"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        // Needed for the per-build-type app_name below.
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "music.serene.app"
        // 24 must match --platform in scripts/build-android-core.ps1.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resValue("string", "app_name", "Serene")
    }

    signingConfigs {
        if (haveReleaseKey) {
            create("release") {
                storeFile = file(releaseStoreFile!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    // Profile builds are debuggable too: same name and icon as debug.
    sourceSets.matching { it.name == "profile" }.configureEach {
        res.srcDir("src/debug/res")
    }
    buildTypes.matching { it.name == "profile" }.configureEach {
        resValue("string", "app_name", "Serene Dev")
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            resValue("string", "app_name", "Serene Dev")
        }
        release {
            // One release key (GitHub secrets in CI). Debug key only when no key is given.
            signingConfig = if (haveReleaseKey) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            if (!sereneProd) {
                applicationIdSuffix = ".test"
                versionNameSuffix = "-test"
                resValue("string", "app_name", "Serene Test")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
