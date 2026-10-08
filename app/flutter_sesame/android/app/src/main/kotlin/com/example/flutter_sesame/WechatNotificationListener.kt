package com.example.flutter_sesame

import android.app.Notification
import android.content.ComponentName
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Receives the phone's notifications once the user grants notification
 * access, and forwards WeChat messages (sender and text) to [NoticeChannel].
 * Nothing is stored; if the Flutter side is not running the message is
 * dropped.
 */
class WechatNotificationListener : NotificationListenerService() {
    override fun onListenerConnected() {
        connected = true
        Log.i(TAG, "notification listener connected")
    }

    override fun onListenerDisconnected() {
        connected = false
        Log.w(TAG, "notification listener disconnected")
        try {
            requestRebind(ComponentName(this, WechatNotificationListener::class.java))
        } catch (error: Exception) {
            Log.w(TAG, "notification listener rebind failed", error)
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName != WECHAT_PACKAGE) return
        val notification = sbn.notification
        val skipped = Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_ONGOING_EVENT or
            Notification.FLAG_FOREGROUND_SERVICE
        if (notification.flags and skipped != 0) return
        val extras = notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty().trim()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty().trim()
        if (title.isEmpty() && text.isEmpty()) return
        Log.i(TAG, "WeChat message received")
        NoticeChannel.post(title, text, sbn.postTime)
    }

    companion object {
        /** Whether the system has bound this listener (it runs in the App's process). */
        @Volatile
        var connected = false
            private set

        const val WECHAT_PACKAGE = "com.tencent.mm"
        private const val TAG = "SesameNotice"
    }
}
