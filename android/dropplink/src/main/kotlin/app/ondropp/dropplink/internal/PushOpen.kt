package app.ondropp.dropplink.internal

/**
 * A notification tap (spec section 11, Push opens). Messages Dropplink sends carry `dropplink_mid` (the
 * message id) and, when the message has a link, `dropplink_link` in their data. Anything else isn't ours.
 */
internal object PushOpen {
    const val MESSAGE_KEY = "dropplink_mid"
    const val LINK_KEY = "dropplink_link"
    const val EVENT = "dropplink_push_open"
    const val MESSAGE_PROP = "message_id"

    /** Opens remembered this launch, so a re-delivered intent (rotation, onNewIntent) counts once. */
    const val REMEMBERED = 50

    private val MESSAGE_ID = Regex("^[A-Za-z0-9_-]{1,64}$")

    data class Open(val messageId: String, val link: String?)

    /** The open, or `null` for a notification Dropplink didn't send. [get] reads one data value. */
    fun parse(get: (String) -> String?): Open? {
        val messageId = get(MESSAGE_KEY)?.trim() ?: return null
        if (!MESSAGE_ID.matches(messageId)) return null
        val link = get(LINK_KEY)?.trim()?.takeIf { DropplinkCore.isHttpUrl(it) }
        return Open(messageId, link)
    }
}
