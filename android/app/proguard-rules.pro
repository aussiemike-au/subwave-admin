# kotlinx.serialization ships its own consumer rules; keep the app's @Serializable models' companions too.
-keepclassmembers @kotlinx.serialization.Serializable class app.equinoxradio.admin.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keepattributes *Annotation*, InnerClasses, Signature
