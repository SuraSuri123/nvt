# Flutter's embedding is reached reflectively from the engine, so it must stay.
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugin.common.** { *; }
-keep class io.flutter.view.FlutterMain { *; }

# The method channel handler is looked up by name from Dart.
-keep class com.nvt.app.MainActivity { *; }

# Everything else may be shrunk and renamed.
-dontwarn io.flutter.**
-dontwarn com.google.android.play.core.**
-dontnote io.flutter.**

# Three optimisation passes over a codebase this small costs seconds and
# removes noticeably more than the single default pass.
-optimizationpasses 3
-allowaccessmodification
-repackageclasses ''
-mergeinterfacesaggressively

# Logging is dead weight in a release build.
-assumenosideeffects class android.util.Log {
    public static *** d(...);
    public static *** v(...);
    public static *** i(...);
}
