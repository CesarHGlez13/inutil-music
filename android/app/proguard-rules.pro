# Keep audio integration APIs that may be reached from Flutter plugins or
# Android framework entry points.
-keep class com.ryanheise.audioservice.** { *; }
-keep class com.inutilmusic.app.InutilCanvasEnginePlugin { *; }
-keep class com.inutilmusic.app.moment.InutilMomentExporterPlugin { *; }

# Strip verbose debug logs in release builds to avoid leaking runtime hints.
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int d(...);
}
