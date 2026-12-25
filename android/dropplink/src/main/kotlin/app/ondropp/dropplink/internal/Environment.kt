package app.ondropp.dropplink.internal

/** Everything the core needs from the device. The Android implementation is [AndroidEnvironment]. */
internal interface Environment {
    val appVersion: String
    fun deviceInfo(): DeviceInfo

    /** Blocks the calling (background) thread. `null` if the API failed or isn't available. */
    fun readInstallReferrer(): InstallReferrer?

    /** Opens [url] in a browser, never in this app. `false` if no browser could be started. */
    fun openInBrowser(url: String): Boolean

    /** Whether the phone shows this app's notifications now. */
    fun notificationsEnabled(): Boolean

    /**
     * The app's current FCM token when the app includes Firebase Messaging, read without depending on it.
     * Blocks the calling (background) thread. `null` when Firebase is absent, not set up, or failed.
     */
    fun firebasePushToken(): String?

    /** Draws a Dropplink data message as a notification. `false` if the phone doesn't show the app's notifications. */
    fun showPush(notice: PushRender.Notice, data: Map<String, String>): Boolean

    /** Push receipts recorded while the SDK wasn't initialized ([PendingReceipts]): (event, message id). */
    fun drainPendingReceipts(): List<Pair<String, String>>
}
