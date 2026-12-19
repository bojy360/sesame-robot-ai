package com.example.flutter_sesame

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.os.Handler
import android.os.Looper
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.gesturerecognizer.GestureRecognizer
import com.google.mediapipe.tasks.vision.objectdetector.ObjectDetector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.abs

/**
 * `sesame/eyes`: what the robot's camera sees, for the shallow brain.
 * Each JPEG (from the robot's `/capture`) is analysed on one background
 * thread, entirely on the phone: objects and people (EfficientDet-Lite0,
 * COCO labels), the hand gesture (MediaPipe), overall brightness, and how
 * much the picture changed since the previous frame.
 *
 * Separate from `sesame/gesture` so the camera page's wave detection and
 * the brain's eyes never close each other's recognizer.
 */
class EyesChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "sesame/eyes")
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var detector: ObjectDetector? = null
    private var gestures: GestureRecognizer? = null

    /** Previous frame, 32×24 grey, for the change measure. */
    private var previous: FloatArray? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val detectorModel = call.argument<ByteArray>("detectorModel")
                val gestureModel = call.argument<ByteArray>("gestureModel")
                if (detectorModel == null || gestureModel == null) {
                    result.error("bad_args", "models missing", null)
                    return
                }
                run(result) { open(detectorModel, gestureModel); null }
            }
            "analyze" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("bad_args", "frame missing", null)
                    return
                }
                val rotation = call.argument<Int>("rotation") ?: 0
                run(result) { analyze(bytes, rotation) }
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
                main.post { result.error("eyes", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun direct(bytes: ByteArray): ByteBuffer =
        ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { rewind() }

    private fun open(detectorModel: ByteArray, gestureModel: ByteArray) {
        close()
        detector = ObjectDetector.createFromOptions(
            context,
            ObjectDetector.ObjectDetectorOptions.builder()
                .setBaseOptions(BaseOptions.builder().setModelAssetBuffer(direct(detectorModel)).build())
                .setRunningMode(RunningMode.IMAGE)
                .setMaxResults(MAX_OBJECTS)
                .setScoreThreshold(MIN_SCORE)
                .build(),
        )
        gestures = GestureRecognizer.createFromOptions(
            context,
            GestureRecognizer.GestureRecognizerOptions.builder()
                .setBaseOptions(BaseOptions.builder().setModelAssetBuffer(direct(gestureModel)).build())
                .setRunningMode(RunningMode.IMAGE)
                .setNumHands(1)
                .build(),
        )
    }

    private fun close() {
        detector?.close()
        detector = null
        gestures?.close()
        gestures = null
        previous = null
    }

    /**
     * Analyses [jpeg] after turning it [rotation] degrees clockwise upright;
     * a turned frame also comes back as `jpeg`, the upright picture.
     */
    private fun analyze(jpeg: ByteArray, rotation: Int): Map<String, Any?> {
        val detector = detector ?: throw IllegalStateException("eyes not initialized")
        val decoded = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
            ?: throw IllegalArgumentException("invalid JPEG")
        val degrees = (rotation % 360 + 360) % 360
        val bitmap = if (degrees == 0) decoded else Bitmap.createBitmap(
            decoded, 0, 0, decoded.width, decoded.height,
            Matrix().apply { postRotate(degrees.toFloat()) }, true,
        )
        val upright = if (degrees == 0) null else ByteArrayOutputStream().use {
            bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it)
            it.toByteArray()
        }
        val image = BitmapImageBuilder(bitmap).build()
        val width = bitmap.width.toFloat()
        val height = bitmap.height.toFloat()
        val objects = detector.detect(image).detections().mapNotNull { detection ->
            val category = detection.categories().firstOrNull() ?: return@mapNotNull null
            val box = detection.boundingBox()
            mapOf(
                "label" to category.categoryName(),
                "score" to category.score().toDouble(),
                "x" to (box.centerX() / width).toDouble(),
                "y" to (box.centerY() / height).toDouble(),
                "w" to (box.width() / width).toDouble(),
                "h" to (box.height() / height).toDouble(),
            )
        }
        val gesture = gestures?.recognize(image)?.let { result ->
            val top = result.gestures().firstOrNull()?.firstOrNull() ?: return@let null
            val landmarks = result.landmarks().firstOrNull().orEmpty()
            mapOf(
                "category" to top.categoryName(),
                "score" to top.score().toDouble(),
                "x" to if (landmarks.isEmpty()) null else landmarks.sumOf { it.x().toDouble() } / landmarks.size,
                "y" to if (landmarks.isEmpty()) null else landmarks.sumOf { it.y().toDouble() } / landmarks.size,
            )
        }
        val (brightness, motion) = measure(bitmap)
        return mapOf(
            "width" to bitmap.width,
            "height" to bitmap.height,
            "objects" to objects,
            "gesture" to gesture,
            "brightness" to brightness,
            "motion" to motion,
            "jpeg" to upright,
        )
    }

    /** Mean brightness (0..1) and mean change from the previous frame (0..1). */
    private fun measure(bitmap: Bitmap): Pair<Double, Double> {
        val small = Bitmap.createScaledBitmap(bitmap, GRID_W, GRID_H, true)
        val pixels = IntArray(GRID_W * GRID_H)
        small.getPixels(pixels, 0, GRID_W, 0, 0, GRID_W, GRID_H)
        val grey = FloatArray(pixels.size) { i ->
            val p = pixels[i]
            (0.299f * ((p shr 16) and 0xff) + 0.587f * ((p shr 8) and 0xff) + 0.114f * (p and 0xff)) / 255f
        }
        val brightness = grey.average()
        val last = previous
        val motion = if (last == null) 0.0 else grey.indices.sumOf { abs(grey[it] - last[it]).toDouble() } / grey.size
        previous = grey
        return brightness to motion
    }

    companion object {
        const val MAX_OBJECTS = 6
        const val MIN_SCORE = 0.45f
        const val GRID_W = 32
        const val GRID_H = 24
    }
}
