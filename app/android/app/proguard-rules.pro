# Room constructs the generated WorkManager database via reflection.
-keep class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}

# WorkManager creates workers by their class name and constructor at runtime.
-keep public class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
