package app.ondropp.dropplink

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import app.ondropp.dropplink.internal.PushRender

/** Told when the user swipes away a notification the SDK drew; records `dropplink_push_dismiss`. Not for apps to use. */
public class PushDismissReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val messageId = intent.getStringExtra(PushRender.DISMISS_EXTRA) ?: return
        Dropplink.pushReceipt(context, PushRender.DISMISS_EVENT, messageId)
    }
}
