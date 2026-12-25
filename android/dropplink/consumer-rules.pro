# Keep the public API (spec section 2) so apps and the Flutter / React Native bridges that reach it
# reflectively or from other modules always find it. Internals may be shrunk and renamed freely.
-keep class app.ondropp.dropplink.Dropplink { public *; }
-keep class app.ondropp.dropplink.DropplinkConfig { public *; }
-keep class app.ondropp.dropplink.DeepLink { public *; }
-keep class app.ondropp.dropplink.Attribution { public *; }
-keep interface app.ondropp.dropplink.DeepLinkListener { *; }
-keep class app.ondropp.dropplink.Revenue { public *; }

# The launch-time push token pickup reads Firebase Messaging reflectively, when the app includes it.
-keepclassmembers class com.google.firebase.messaging.FirebaseMessaging {
    public static ** getInstance();
    public ** getToken();
}
-keepclassmembers class com.google.android.gms.tasks.Tasks {
    public static ** await(com.google.android.gms.tasks.Task, long, java.util.concurrent.TimeUnit);
}
