-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugin.common.** { *; }
-keep class io.flutter.view.FlutterMain { *; }

-keep class com.nvt.app.MainActivity { *; }

-dontwarn io.flutter.**
-dontwarn com.google.android.play.core.**
-dontnote io.flutter.**

-optimizationpasses 3
-allowaccessmodification
-repackageclasses ''
-mergeinterfacesaggressively

-assumenosideeffects class android.util.Log {
    public static *** d(...);
    public static *** v(...);
    public static *** i(...);
}
