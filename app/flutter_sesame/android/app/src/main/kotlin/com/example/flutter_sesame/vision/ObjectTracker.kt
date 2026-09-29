package com.example.flutter_sesame.vision

import android.content.Context
import android.graphics.Bitmap
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.objectdetector.ObjectDetector
import java.io.Closeable
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.hypot

/** A detection in the upright frame; box edges are 0..1 of the frame size. */
internal class DetectedBox(
    val label: String,
    val score: Float,
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
)

/** An object placed in the world: resting on the table at [position] (its footprint centre). */
internal class WorldObject(val id: Int, val label: String, val position: DoubleArray, val size: DoubleArray) {
    var hits = 1
    var misses = 0
}

/**
 * MediaPipe object detection (EfficientDet-Lite0, COCO labels) and the
 * objects' places in the world. Objects are assumed to stand on the table:
 * the bottom centre of a box is cast onto the plane z = 0, and the box's
 * width and top edge give the object's size there.
 */
internal class ObjectTracker(context: Context, model: ByteArray) : Closeable {
    private val detector: ObjectDetector
    private val objects = ArrayList<WorldObject>()
    private var nextId = 1

    init {
        val buffer = ByteBuffer.allocateDirect(model.size).order(ByteOrder.nativeOrder())
        buffer.put(model).rewind()
        val options = ObjectDetector.ObjectDetectorOptions.builder()
            .setBaseOptions(BaseOptions.builder().setModelAssetBuffer(buffer).build())
            .setRunningMode(RunningMode.IMAGE)
            .setMaxResults(MAX_RESULTS)
            .setScoreThreshold(MIN_SCORE)
            .build()
        detector = ObjectDetector.createFromOptions(context, options)
    }

    fun detect(bitmap: Bitmap): List<DetectedBox> {
        val result = detector.detect(BitmapImageBuilder(bitmap).build())
        return result.detections().mapNotNull { detection ->
            val category = detection.categories().firstOrNull() ?: return@mapNotNull null
            val box = detection.boundingBox()
            DetectedBox(
                category.categoryName(),
                category.score(),
                (box.left / bitmap.width).coerceIn(0f, 1f),
                (box.top / bitmap.height).coerceIn(0f, 1f),
                (box.right / bitmap.width).coerceIn(0f, 1f),
                (box.bottom / bitmap.height).coerceIn(0f, 1f),
            )
        }
    }

    /** Objects seen often enough to trust. */
    fun confirmed(): List<WorldObject> = objects.filter { it.hits >= MIN_HITS }

    fun reset() {
        objects.clear()
    }

    /**
     * Matches [boxes] (from a frame seen with [k] from [worldFromCamera]) to
     * the tracked objects, adds new ones, and forgets objects that should be
     * in view but keep going unseen.
     */
    fun update(boxes: List<DetectedBox>, k: Intrinsics, worldFromCamera: DoubleArray) {
        val matched = HashSet<WorldObject>()
        for (box in boxes) {
            val placed = place(box, k, worldFromCamera) ?: continue
            val (position, size) = placed
            val match = objects
                .filter { it.label == box.label && it !in matched }
                .minByOrNull { hypot(it.position[0] - position[0], it.position[1] - position[1]) }
                ?.takeIf {
                    hypot(it.position[0] - position[0], it.position[1] - position[1]) <
                        maxOf(MATCH_MIN_M, 0.6 * maxOf(it.size[0], size[0]))
                }
            if (match == null) {
                objects.add(WorldObject(nextId++, box.label, position, size).also { matched.add(it) })
                continue
            }
            for (i in 0 until 3) {
                match.position[i] += SMOOTHING * (position[i] - match.position[i])
                match.size[i] += SMOOTHING * (size[i] - match.size[i])
            }
            match.hits++
            match.misses = 0
            matched.add(match)
        }
        val cameraFromWorld = Rigid.inverse(worldFromCamera)
        objects.removeAll { item ->
            if (item in matched || !inView(item, k, cameraFromWorld)) return@removeAll false
            item.misses++
            item.misses > (if (item.hits >= MIN_HITS) MAX_MISSES else MAX_MISSES_UNCONFIRMED)
        }
    }

    /** Footprint centre and (width, depth, height) in metres, or null when the box is not on the table. */
    private fun place(box: DetectedBox, k: Intrinsics, worldFromCamera: DoubleArray): Pair<DoubleArray, DoubleArray>? {
        val origin = Rigid.translation(worldFromCamera)
        val u = (box.left + box.right) / 2.0 * k.width
        val bottom = Rigid.direction(worldFromCamera, k.ray(u, box.bottom.toDouble() * k.height))
        // Boxes cut off by the frame's bottom edge do not show where the object stands.
        if (box.bottom > 0.98f) return null
        val t = hitTable(origin, bottom) ?: return null
        if (t > MAX_DISTANCE_M) return null
        val foot = DoubleArray(3) { origin[it] + t * bottom[it] }
        // t is the depth of the foot point, since the ray has camera z = 1.
        val width = (box.right - box.left) * k.width * t / k.fx
        val top = Rigid.direction(worldFromCamera, k.ray(u, box.top.toDouble() * k.height))
        val height = heightAbove(foot, origin, top) ?: width
        return foot to doubleArrayOf(width, width, height.coerceIn(0.01, 2.0))
    }

    /** Height above [foot] where the vertical through it passes closest to the ray [origin] + s * [direction]. */
    private fun heightAbove(foot: DoubleArray, origin: DoubleArray, direction: DoubleArray): Double? {
        // Closest points of the lines foot + h * Z and origin + s * d.
        val w = DoubleArray(3) { foot[it] - origin[it] }
        val b = direction[2]
        val c = direction.sumOf { it * it }
        val d = w[2]
        val e = w.indices.sumOf { direction[it] * w[it] }
        val denominator = c - b * b
        if (denominator < 1e-9) return null
        return (b * e - c * d) / denominator
    }

    private fun inView(item: WorldObject, k: Intrinsics, cameraFromWorld: DoubleArray): Boolean {
        val centre = item.position
        val p = Rigid.point(cameraFromWorld, centre[0], centre[1], centre[2] + item.size[2] / 2)
        if (p[2] < 0.1 || p[2] > MAX_DISTANCE_M) return false
        val u = k.fx * p[0] / p[2] + k.cx
        val v = k.fy * p[1] / p[2] + k.cy
        return u > k.width * 0.1 && u < k.width * 0.9 && v > k.height * 0.1 && v < k.height * 0.9
    }

    override fun close() {
        detector.close()
    }

    private companion object {
        const val MAX_RESULTS = 6
        const val MIN_SCORE = 0.45f
        const val MIN_HITS = 3
        const val MAX_MISSES = 10
        const val MAX_MISSES_UNCONFIRMED = 2
        const val MATCH_MIN_M = 0.08
        const val SMOOTHING = 0.3
        const val MAX_DISTANCE_M = 3.0
    }
}
