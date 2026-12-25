package app.ondropp.dropplink.internal

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import app.ondropp.dropplink.PushDismissReceiver
import java.net.HttpURLConnection
import java.net.URL

private const val IMAGE_TIMEOUT_MS = 5_000
private const val MAX_IMAGE_BYTES = 5 * 1024 * 1024

/** Draws a Dropplink data message as a notification: the tap opens the app, the swipe tells [PushDismissReceiver]. */
internal class PushNotifier(private val context: Context, private val logger: Logger) {

    /** On a background thread (onMessageReceived). `false` if the phone doesn't show the app's notifications. */
    fun show(notice: PushRender.Notice, data: Map<String, String>): Boolean {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false
        if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) {
            logger.debug("push ${notice.messageId} not shown: notifications are off")
            return false
        }
        val channel = channel(manager, notice.channelId)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel) else legacyBuilder(notice)
        builder
            .setSmallIcon(smallIcon())
            .setContentTitle(notice.title)
            .setContentText(notice.body)
            .setAutoCancel(true)
            .setContentIntent(tapIntent(notice, data))
            .setDeleteIntent(dismissIntent(notice))
        val picture = notice.image?.let(::download)
        if (picture != null) {
            builder.setLargeIcon(picture).setStyle(Notification.BigPictureStyle().bigPicture(picture).also { it.bigLargeIcon(null as Bitmap?) })
        } else {
            builder.setStyle(Notification.BigTextStyle().bigText(notice.body))
        }
        manager.notify(notice.tag ?: notice.messageId, 0, builder.build())
        return true
    }

    @Suppress("DEPRECATION")
    private fun legacyBuilder(notice: PushRender.Notice): Notification.Builder =
        Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH).apply {
            when (val sound = notice.sound) {
                null -> {}
                "default" -> setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION))
                else -> setSound(Uri.parse("android.resource://${context.packageName}/raw/${sound.substringBeforeLast('.')}"))
            }
        }

    /** The push's channel if the app created it, else the app's FCM default, else Dropplink's own. */
    private fun channel(manager: NotificationManager, requested: String?): String {
        if (Build.VERSION.SDK_INT < 26) return requested ?: PushRender.DEFAULT_CHANNEL
        for (id in listOfNotNull(requested, metaString("com.google.firebase.messaging.default_notification_channel_id"))) {
            if (manager.getNotificationChannel(id) != null) return id
        }
        if (manager.getNotificationChannel(PushRender.DEFAULT_CHANNEL) == null) {
            manager.createNotificationChannel(NotificationChannel(PushRender.DEFAULT_CHANNEL, "Notifications", NotificationManager.IMPORTANCE_HIGH))
        }
        return PushRender.DEFAULT_CHANNEL
    }

    /** The app's FCM default notification icon (the same manifest entry FCM reads), else the app icon. */
    private fun smallIcon(): Int = metaBundle()?.getInt("com.google.firebase.messaging.default_notification_icon", 0)?.takeIf { it != 0 }
        ?: context.applicationInfo.icon.takeIf { it != 0 }
        ?: android.R.drawable.ic_dialog_info

    /** Opens the app's launcher activity with the push's data as extras, which handlePushOpen(intent) reads. */
    private fun tapIntent(notice: PushRender.Notice, data: Map<String, String>): PendingIntent? {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        for ((k, v) in data) launch.putExtra(k, v)
        return PendingIntent.getActivity(context, notice.messageId.hashCode(), launch, immutable(PendingIntent.FLAG_UPDATE_CURRENT))
    }

    private fun dismissIntent(notice: PushRender.Notice): PendingIntent {
        val intent = Intent(context, PushDismissReceiver::class.java).putExtra(PushRender.DISMISS_EXTRA, notice.messageId)
        return PendingIntent.getBroadcast(context, notice.messageId.hashCode(), intent, immutable(PendingIntent.FLAG_UPDATE_CURRENT))
    }

    private fun immutable(flags: Int) = if (Build.VERSION.SDK_INT >= 23) flags or PendingIntent.FLAG_IMMUTABLE else flags

    private fun download(url: String): Bitmap? = try {
        val conn = URL(url).openConnection() as HttpURLConnection
        conn.connectTimeout = IMAGE_TIMEOUT_MS
        conn.readTimeout = IMAGE_TIMEOUT_MS
        try {
            if (conn.responseCode != 200 || conn.contentLengthLong > MAX_IMAGE_BYTES) null
            else conn.inputStream.use { BitmapFactory.decodeStream(it) }
        } finally {
            conn.disconnect()
        }
    } catch (t: Throwable) {
        logger.debug("push image not loaded: $t")
        null
    }

    private fun metaBundle(): Bundle? = try {
        val pm = context.packageManager
        val info = if (Build.VERSION.SDK_INT >= 33) {
            pm.getApplicationInfo(context.packageName, PackageManager.ApplicationInfoFlags.of(PackageManager.GET_META_DATA.toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
        }
        info.metaData
    } catch (t: Throwable) {
        null
    }

    private fun metaString(key: String): String? = metaBundle()?.getString(key)
}
