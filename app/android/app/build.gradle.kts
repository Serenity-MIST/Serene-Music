plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Test builds install as their own app next to anything else on the phone:
//   debug   -> music.serene.app.debug  ("Serene Debug")
//   release -> music.serene.app.test   ("Serene Test")   (default during testing)
//   release -> music.serene.app        ("Serene")        with -PsereneProd=true
// flutter build apk --release -PsereneProd=true   (or put sereneProd=true in gradle.properties)
val sereneProd: Boolean = (project.findProperty("sereneProd") as String?)?.toBoolean() ?: false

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

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            resValue("string", "app_name", "Serene Debug")
        }
        release {
            // No release keystore yet: sign with the debug key so the APK installs.
            // Wave 4 replaces this with a real signing config (never commit a keystore).
            signingConfig = signingConfigs.getByName("debug")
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
