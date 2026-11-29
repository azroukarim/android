# Flutter plugins are registered through reflection by the embedding, and the
# media players talk to their Android side through generated Pigeon channels.
# Keep all of that even if minification is ever re-enabled.
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keep class io.flutter.plugins.** { *; }
-keep class dev.flutter.pigeon.** { *; }
-keep class software.solid.fluttervlcplayer.** { *; }
-keep class io.flutter.plugins.videoplayer.** { *; }
-keep class com.alexmercerind.mediakitandroidhelper.** { *; }
