# ── flutter_local_notifications (v18.0.1) ─────────────────────────────────────
# R8 strips the Signature attribute from anonymous TypeToken subclasses used by
# Gson inside FlutterLocalNotificationsPlugin.loadScheduledNotifications().
# This causes "TypeToken must be created with a type argument" at runtime.
# -keepattributes Signature preserves generic type signatures required by Gson.
# See: https://github.com/google/gson/blob/main/Troubleshooting.md#r8-full-mode
-keepattributes Signature
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken { *; }

# ── Firebase ComponentRegistrar (firebase_core 3.8.0 / app_check 0.3.2) ───────
# R8 removes no-arg constructors from ComponentRegistrar implementations because
# they appear unused — Firebase's ComponentDiscovery instantiates them via
# reflection. Each class listed below triggered NoSuchMethodException in logcat.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

# ── Flutter plugin annotations ─────────────────────────────────────────────────
# Required by Flutter's plugin registry mechanism.
-keepattributes *Annotation*

# ── Reglas extra de Gson / notificaciones (rama rutinas-ia) ───────────────────
-keep class com.dexterous.** { *; }
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
-dontwarn sun.misc.**
