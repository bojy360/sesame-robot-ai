package com.example.flutter_sesame

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.util.Log
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * WeChat notice bridge: the `sesame/notice` method channel checks and opens
 * the notification-access setting, and the `sesame/notice/events` event
 * channel delivers each message with a 128x64 one-bit rendering for the
 * robot's OLED (image2cpp layout: row-major, MSB first, 1 = lit).
 */
class NoticeChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val methods = MethodChannel(messenger, "sesame/notice")
    private val events = EventChannel(messenger, "sesame/notice/events")

    /** Declared before `init`, which may schedule it. */
    private val checkBound = Runnable {
        if (WechatNotificationListener.connected || !isAccessGranted()) return@Runnable
        Log.w(TAG, "notification listener still unbound, re-enabling its component")
        try {
            val packages = context.packageManager
            val component = listenerComponent()
            packages.setComponentEnabledSetting(
                component, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP
            )
            packages.setComponentEnabledSetting(
                component, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP
            )
        } catch (error: Exception) {
            Log.w(TAG, "notification listener re-enable failed", error)
        }
        requestRebind()
    }

    init {
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
        rebindListener()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAccessGranted" -> {
                val granted = isAccessGranted()
                if (granted) rebindListener()
                result.success(granted)
            }
            "openAccessSettings" -> {
                openAccessSettings()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        Companion.sink = sink
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun dispose() {
        main.removeCallbacks(checkBound)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
    }

    private fun listenerComponent() = ComponentName(context, WechatNotificationListener::class.java)

    private fun isAccessGranted(): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver, "enabled_notification_listeners"
        ) ?: return false
        val component = listenerComponent()
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == component }
    }

    /**
     * After the App is reinstalled or updated, Android keeps notification
     * access granted but often does not bind the listener again, so no
     * notifications arrive. Ask the system to rebind it; some ROMs (seen on
     * vivo) ignore that, so if the listener is still unbound a few seconds
     * later, disable and re-enable its component, which makes the system
     * bind it again while keeping the access grant.
     */
    private fun rebindListener() {
        if (WechatNotificationListener.connected || !isAccessGranted()) return
        requestRebind()
        main.removeCallbacks(checkBound)
        main.postDelayed(checkBound, BIND_CHECK_DELAY_MS)
    }

    private fun requestRebind() {
        try {
            NotificationListenerService.requestRebind(listenerComponent())
        } catch (error: Exception) {
            Log.w(TAG, "notification listener rebind failed", error)
        }
    }

    private fun openAccessSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                listenerComponent().flattenToString()
            )
        } else {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (_: Exception) {
            // Some ROMs lack the detail page; fall back to the list.
            context.startActivity(
                Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        }
    }

    companion object {
        private const val WIDTH = 128
        private const val HEIGHT = 64
        private const val HEADER_HEIGHT = 14
        private const val MARGIN = 2
        private const val TAG = "SesameNotice"
        private const val BIND_CHECK_DELAY_MS = 3000L

        private val main = Handler(Looper.getMainLooper())

        // Main thread only.
        private var sink: EventChannel.EventSink? = null

        /** Called by the listener service (main thread) for each message. */
        fun post(title: String, text: String, time: Long) {
            val bitmap = render(title, text)
            main.post {
                if (sink == null) Log.w(TAG, "WeChat message dropped: Flutter is not listening")
                sink?.success(
                    mapOf("title" to title, "text" to text, "time" to time, "bitmap" to bitmap)
                )
            }
        }

        /**
         * Draws "微信 · sender" in an inverted header bar and the message
         * below it, ellipsized to the lines that fit. Antialiasing is off so
         * glyphs stay crisp at one bit per pixel.
         */
        fun render(title: String, text: String): ByteArray {
            val image = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(image)
            canvas.drawColor(Color.BLACK)
            val paint = TextPaint().apply {
                isAntiAlias = false
                color = Color.WHITE
                textSize = 12f
            }
            canvas.drawRect(0f, 0f, WIDTH.toFloat(), HEADER_HEIGHT.toFloat(), Paint().apply {
                color = Color.WHITE
            })
            val headerPaint = TextPaint(paint).apply { color = Color.BLACK }
            val width = (WIDTH - 2 * MARGIN).toFloat()
            val header = TextUtils.ellipsize(
                if (title.isEmpty()) "微信" else "微信 · $title",
                headerPaint, width, TextUtils.TruncateAt.END
            )
            val metrics = headerPaint.fontMetrics
            val baseline = (HEADER_HEIGHT - (metrics.descent - metrics.ascent)) / 2 - metrics.ascent
            canvas.drawText(header, 0, header.length, MARGIN.toFloat(), baseline, headerPaint)

            val body = text.replace('\n', ' ')
            val available = HEIGHT - HEADER_HEIGHT - 2
            var layout = bodyLayout(body, paint, width.toInt(), 3)
            if (layout.lineCount > 0) {
                val fit = (available / layout.getLineBottom(0)).coerceIn(1, 3)
                if (fit < layout.lineCount) layout = bodyLayout(body, paint, width.toInt(), fit)
            }
            canvas.save()
            canvas.translate(MARGIN.toFloat(), (HEADER_HEIGHT + 2).toFloat())
            layout.draw(canvas)
            canvas.restore()

            val pixels = IntArray(WIDTH * HEIGHT)
            image.getPixels(pixels, 0, WIDTH, 0, 0, WIDTH, HEIGHT)
            image.recycle()
            val packed = ByteArray(WIDTH * HEIGHT / 8)
            for (y in 0 until HEIGHT) {
                for (x in 0 until WIDTH) {
                    val pixel = pixels[y * WIDTH + x]
                    val luma = (Color.red(pixel) * 3 + Color.green(pixel) * 6 + Color.blue(pixel)) / 10
                    if (luma >= 128) {
                        val index = y * (WIDTH / 8) + x / 8
                        packed[index] = (packed[index].toInt() or (0x80 ushr (x and 7))).toByte()
                    }
                }
            }
            return packed
        }

        private fun bodyLayout(text: String, paint: TextPaint, width: Int, maxLines: Int) =
            StaticLayout.Builder.obtain(text, 0, text.length, paint, width)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setIncludePad(false)
                .setEllipsize(TextUtils.TruncateAt.END)
                .setMaxLines(maxLines)
                .build()
    }
}
