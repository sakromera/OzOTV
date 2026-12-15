# Keep Kotlinx Serialization models
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.AnnotationsKt
-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class com.ozotv.byd.model.**$$serializer { *; }
-keepclassmembers class com.ozotv.byd.model.** {
    *** Companion;
}
-keepclasseswithmembers class com.ozotv.byd.model.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# Keep OkHttp and Media3 reflection targets
-dontwarn okhttp3.**
-dontwarn okio.**
-keep class androidx.media3.** { *; }
