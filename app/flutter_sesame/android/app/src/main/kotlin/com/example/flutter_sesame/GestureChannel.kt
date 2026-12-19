package com.example.flutter_sesame

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.ImageProcessingOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.gesturerecognizer.GestureRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

/**
 * MediaPipe gesture recognizer behind the `sesame/gesture` method channel.
 * Frames arrive as NV21 from the `camera` plugin (`recognize`) or as JPEG
 * from the robot's camera stream (`recognizeJpeg`); recognition runs on one
 * background thread in VIDEO mode and replies on the main thread.
 */
class GestureChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "sesame/gesture")
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var recognizer: GestureRecognizer? = null
    private var lastTimestamp = 0L
    private var pixels = IntArray(0)
    private var bitmap: Bitmap? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val model = call.argument<ByteArray>("model")
                if (model == null) {
                    result.error("bad_args", "model missing", null)
                    return
                }
                run(result) { open(model); null }
            }
            "recognize" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val width = call.argument<Int>("width")
                val height = call.argument<Int>("height")
                val stride = call.argument<Int>("bytesPerRow")
                val rotation = call.argument<Int>("rotation") ?: 0
                if (bytes == null || width == null || height == null || stride == null) {
                    result.error("bad_args", "frame missing", null)
                    return
                }
                run(result) { recognize(bytes, width, height, stride, rotation) }
            }
            "recognizeJpeg" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("bad_args", "frame missing", null)
                    return
                }
                val rotation = call.argument<Int>("rotation") ?: 0
                run(result) { recognizeJpeg(bytes, rotation) }
            }
            "close" -> run(result) { close(); null }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.execute { close() }
        executor.shutdown()
    }

    private fun run(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Throwable) {
                // Includes initializer errors from MediaPipe, which would otherwise
                // kill the app from this background thread.
                main.post { result.error("gesture", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun open(model: ByteArray) {
        close()
        val buffer = ByteBuffer.allocateDirect(model.size).order(ByteOrder.nativeOrder())
        buffer.put(model).rewind()
        val options = GestureRecognizer.GestureRecognizerOptions.builder()
            .setBaseOptions(BaseOptions.builder().setModelAssetBuffer(buffer).build())
            .setRunningMode(RunningMode.VIDEO)
            .setNumHands(1)
            .build()
        recognizer = GestureRecognizer.createFromOptions(context, options)
    }

    private fun close() {
        recognizer?.close()
        recognizer = null
    }

    /** Returns the top gesture of the first hand, or null when no hand is seen. */
    private fun recognize(
        nv21: ByteArray,
        width: Int,
        height: Int,
        stride: Int,
        rotation: Int,
    ): Map<String, Any>? {
        return recognizeBitmap(toBitmap(nv21, width, height, stride), rotation)
    }

    private fun recognizeJpeg(jpeg: ByteArray, rotation: Int): Map<String, Any>? {
        val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
            ?: throw IllegalArgumentException("invalid JPEG")
        return recognizeBitmap(bitmap, rotation)
    }

    /**
     * Top gesture of the first hand plus the hand's centre (mean of its
     * landmarks, 0..1 of the upright image), or null when no hand is seen.
     */
    private fun recognizeBitmap(bitmap: Bitmap, rotation: Int): Map<String, Any>? {
        val recognizer = recognizer ?: throw IllegalStateException("recognizer not initialized")
        val image = BitmapImageBuilder(bitmap).build()
        val options = ImageProcessingOptions.builder().setRotationDegrees(rotation).build()
        // VIDEO mode requires strictly increasing timestamps.
        val timestamp = maxOf(SystemClock.uptimeMillis(), lastTimestamp + 1)
        lastTimestamp = timestamp
        val result = recognizer.recognizeForVideo(image, options, timestamp)
        val gesture = result.gestures().firstOrNull()?.firstOrNull() ?: return null
        val landmarks = result.landmarks().firstOrNull().orEmpty()
        val values = mutableMapOf<String, Any>(
            "category" to gesture.categoryName(),
            "score" to gesture.score().toDouble(),
        )
        if (landmarks.isNotEmpty()) {
            values["x"] = landmarks.sumOf { it.x().toDouble() } / landmarks.size
            values["y"] = landmarks.sumOf { it.y().toDouble() } / landmarks.size
        }
        return values
    }

    /** NV21 (Y plane, then interleaved VU at half resolution) to ARGB. */
    private fun toBitmap(nv21: ByteArray, width: Int, height: Int, stride: Int): Bitmap {
        if (pixels.size != width * height) pixels = IntArray(width * height)
        val uvStart = stride * height
        for (row in 0 until height) {
            val yRow = row * stride
            val uvRow = uvStart + (row shr 1) * stride
            for (col in 0 until width) {
                val y = ((nv21[yRow + col].toInt() and 0xff) - 16).coerceAtLeast(0)
                val uv = uvRow + (col and 1.inv())
                val v = (nv21[uv].toInt() and 0xff) - 128
                val u = (nv21[uv + 1].toInt() and 0xff) - 128
                val y1192 = 1192 * y
                val r = (y1192 + 1634 * v).coerceIn(0, 262143)
                val g = (y1192 - 833 * v - 400 * u).coerceIn(0, 262143)
                val b = (y1192 + 2066 * u).coerceIn(0, 262143)
                pixels[row * width + col] = -0x1000000 or
                    ((r shl 6) and 0xff0000) or ((g shr 2) and 0xff00) or ((b shr 10) and 0xff)
            }
        }
        val current = bitmap
        val target = if (current != null && current.width == width && current.height == height) {
            current
        } else {
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap = it }
        }
        target.setPixels(pixels, 0, width, 0, 0, width, height)
        return target
    }
}
