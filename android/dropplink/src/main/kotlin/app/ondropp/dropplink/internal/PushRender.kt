package app.ondropp.dropplink.internal

/**
 * A data message the SDK draws itself (the device registered with `render`, docs/sdk-spec.md section 11, Push
 * rendering): the server sends the notification's fields as data so the app's FirebaseMessagingService runs
 * for every Dropplink push, in the background too, and the SDK can report delivery and dismissal.
 */
internal object PushRender {
    const val RENDER_KEY = "dropplink_render"
    const val DELIVERED_EVENT = "dropplink_push_delivered"
    const val DISMISS_EVENT = "dropplink_push_dismiss"
    /** The dismiss receiver's intent extra. */
    const val DISMISS_EXTRA = "dropplink_dismiss_mid"
    const val DEFAULT_CHANNEL = "dropplink"

    data class Notice(
        val messageId: String,
        val title: String,
        val body: String,
        val image: String?,
        /** "default", a sound file in res/raw, or null for silent. */
        val sound: String?,
        val channelId: String?,
        /** A newer push with the same tag replaces this one on the phone. */
        val tag: String?,
    )

    /** The notification to draw, or `null` for a message that isn't a Dropplink data message. */
    fun parse(get: (String) -> String?): Notice? {
        if (get(RENDER_KEY) != "1") return null
        val open = PushOpen.parse(get) ?: return null
        val title = get("dropplink_title")?.takeIf { it.isNotBlank() } ?: return null
        return Notice(
            messageId = open.messageId,
            title = title,
            body = get("dropplink_body") ?: "",
            image = get("dropplink_image")?.trim()?.takeIf { DropplinkCore.isHttpUrl(it) },
            sound = get("dropplink_sound")?.takeIf { SOUND.matches(it) },
            channelId = get("dropplink_channel")?.takeIf { it.isNotBlank() },
            tag = get("dropplink_tag")?.takeIf { it.isNotBlank() },
        )
    }

    private val SOUND = Regex("^[A-Za-z0-9_.-]{1,64}$")
}
