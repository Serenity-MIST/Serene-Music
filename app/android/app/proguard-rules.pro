# audio_service: the service/receiver are created by the system from the manifest.
-keep class com.ryanheise.audioservice.** { *; }
# media_kit (libmpv JNI bindings) and its helper classes.
-keep class com.alexmercerind.** { *; }
-keep class media.kit.** { *; }
# Serene alarm receivers are referenced from the manifest.
-keep class music.serene.serene_music.** { *; }
