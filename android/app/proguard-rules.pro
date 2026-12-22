# The map SDK loads renderers and JNI bindings by name.
-keep class com.amap.api.** { *; }
-keep class com.autonavi.** { *; }
# Optional positioning libraries in the combined SDK. We do not start AMap location.
-dontwarn com.amap.ams.gnss.GnssSoftLocator
-dontwarn net.jafama.FastMath
