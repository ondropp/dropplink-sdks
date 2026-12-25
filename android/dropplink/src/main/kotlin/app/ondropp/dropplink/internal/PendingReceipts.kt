package app.ondropp.dropplink.internal

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Push receipts from a process where [app.ondropp.dropplink.Dropplink.initialize] hadn't run (FCM or the dismiss
 * receiver started it, as in a Flutter or React Native app that was killed): the core sends them at its next start.
 */
internal class PendingReceipts(private val file: File) {
    @Synchronized
    fun add(event: String, messageId: String) {
        try {
            val items = read()
            if (items.any { it.first == event && it.second == messageId }) return
            val out = JSONArray()
            for ((e, m) in (items + (event to messageId)).takeLast(MAX)) out.put(JSONObject().put("event", e).put("mid", m))
            file.writeText(out.toString())
        } catch (_: Throwable) {
            // A lost receipt only lowers the report's delivered count.
        }
    }

    @Synchronized
    fun drain(): List<Pair<String, String>> {
        val items = try { read() } catch (_: Throwable) { emptyList() }
        if (file.exists()) file.delete()
        return items
    }

    private fun read(): List<Pair<String, String>> {
        if (!file.exists()) return emptyList()
        val arr = JSONArray(file.readText())
        return (0 until arr.length()).mapNotNull { i ->
            val o = arr.optJSONObject(i) ?: return@mapNotNull null
            val e = o.optString("event")
            val m = o.optString("mid")
            if ((e == PushRender.DELIVERED_EVENT || e == PushRender.DISMISS_EVENT) && PushOpen.parse { if (it == PushOpen.MESSAGE_KEY) m else null } != null) e to m else null
        }
    }

    private companion object {
        const val MAX = 200
    }
}
