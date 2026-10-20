package com.example.flutter_sesame.vision

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.os.SystemClock
import java.io.Closeable
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.Random
import kotlin.math.abs
import kotlin.math.floor
import org.opencv.core.Mat

/**
 * Depth Anything V2 (Small) relative depth, made metric against the table
 * plane and fused into a coloured voxel map of the world.
 *
 * The model's output is disparity up to an unknown scale and shift, and both
 * change from frame to frame. The markers lie on the table, so every pixel
 * whose ray hits the plane z = 0 has a known depth *if* it shows the table; a
 * RANSAC line fit of 1/depth against disparity over those pixels ignores the
 * ones showing objects instead and yields the frame's scale and shift. A
 * frame with too little table in view (e.g. a camera looking up) is fitted
 * the same way against the points already in the map that it sees again.
 *
 * [fuse] runs on its own thread; [drain] and [reset] may be called from
 * another one.
 */
internal class DepthFusion(model: ByteArray) : Closeable {
    private val env = OrtEnvironment.getEnvironment()
    private val session: OrtSession = env.createSession(
        model,
        OrtSession.SessionOptions().apply {
            setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            setIntraOpNumThreads(4)
        },
    )
    private val inputName = session.inputNames.first()
    private val random = Random(7)

    private class Voxel(var r: Int, var g: Int, var b: Int, var count: Int)

    /**
     * The latest key frame as a depth grid for a textured surface: [depth] is
     * [columns] x [rows] float32 depths (little-endian, 0 = no depth) sampled
     * every [step] pixels of a [width] x [height] depth image with intrinsics
     * [intrinsics]; [image] is the frame as JPEG and [pose] world-from-camera.
     */
    class Surface(
        val pose: DoubleArray,
        val intrinsics: List<Double>,
        val width: Int,
        val height: Int,
        val step: Int,
        val columns: Int,
        val rows: Int,
        val depth: ByteArray,
        val image: ByteArray,
    )

    private val lock = Any()
    private val voxels = HashMap<Long, Voxel>()
    private val sweepMap = SweepMap()
    private var replacePending = false
    private var pending = ByteBuffer.allocate(64 * 1024).order(ByteOrder.LITTLE_ENDIAN)
    private var emitted = 0
    private var generation = 0
    private var surface: Surface? = null

    /** Milliseconds of the last model run. */
    @Volatile var lastInferenceMs = 0L
        private set

    /** Outcome of the last fusion: `ok`, `no_table` or `full`. */
    @Volatile var lastStatus = "none"
        private set

    val voxelCount: Int get() = synchronized(lock) { emitted }

    /** Frames started before a [reset] are dropped when they finish. */
    fun generation(): Int = synchronized(lock) { generation }

    fun reset() = synchronized(lock) {
        voxels.clear()
        sweepMap.clear()
        replacePending = false
        pending.clear()
        emitted = 0
        surface = null
        generation++
    }

    /** Points and replacement flag must travel atomically, including empty snapshots. */
    class Update(val points: ByteArray, val replace: Boolean, val surface: Surface?)

    fun drain(): Update = synchronized(lock) {
        val bytes = ByteArray(pending.position())
        pending.flip()
        pending.get(bytes)
        pending.clear()
        Update(bytes, replacePending, surface).also {
            replacePending = false
            surface = null
        }
    }

    /**
     * Estimates depth for [rgb] (CV_8UC3, sides multiples of 14) seen with
     * intrinsics [k] from [worldFromCamera] and adds it to the map; [texture]
     * (JPEG of the same frame) becomes the latest surface.
     */
    fun fuse(rgb: Mat, k: Intrinsics, worldFromCamera: DoubleArray, texture: ByteArray, frameGeneration: Int, stationary: Boolean = false) {
        val width = rgb.cols()
        val height = rgb.rows()
        val pixels = ByteArray(width * height * 3)
        rgb.get(0, 0, pixels)
        val started = SystemClock.elapsedRealtime()
        val disparity = infer(pixels, width, height)
        lastInferenceMs = SystemClock.elapsedRealtime() - started

        // In a sweep, overlap is the same scene seen from the same origin.
        // Anchor to it first, rather than independently rescaling every stop.
        val fit = if (stationary) {
            fitMap(disparity, width, height, k, worldFromCamera)
                ?: fitTable(disparity, width, height, k, worldFromCamera)
        } else {
            fitTable(disparity, width, height, k, worldFromCamera)
                ?: fitMap(disparity, width, height, k, worldFromCamera)
        }
        if (fit == null) {
            lastStatus = "no_table"
            return
        }
        val (a, b) = fit
        // Far beyond the fitted depths the scale is a guess; there the model
        // squeezed a distant room into a fake wall a metre or two away.
        val maxDepth = minOf(MAX_DEPTH_M, fit.farthest * EXTRAPOLATION)
        val depth = FloatArray(width * height) {
            val inverse = a * disparity[it] + b
            if (inverse > 1 / maxDepth) (1 / inverse).toFloat() else 0f
        }
        val points = ArrayList<FloatArray>()
        for (v in EDGE_SPAN until height - EDGE_SPAN step STEP) {
            for (u in EDGE_SPAN until width - EDGE_SPAN step STEP) {
                val z = depth[v * width + u]
                if (z < MIN_DEPTH_M || !smooth(depth, width, u, v, z)) continue
                val ray = k.ray(u.toDouble(), v.toDouble())
                val p = Rigid.point(worldFromCamera, ray[0] * z, ray[1] * z, z.toDouble())
                if (p[2] < -0.015) continue // Below the table: noise.
                val i = (v * width + u) * 3
                points.add(
                    floatArrayOf(
                        p[0].toFloat(), p[1].toFloat(), p[2].toFloat(),
                        (pixels[i].toInt() and 0xff).toFloat(),
                        (pixels[i + 1].toInt() and 0xff).toFloat(),
                        (pixels[i + 2].toInt() and 0xff).toFloat(),
                        (1 / kotlin.math.sqrt(1 + ray[0] * ray[0] + ray[1] * ray[1])).toFloat(),
                    ),
                )
            }
        }
        // Independent overlapping meshes would reintroduce the discarded layers.
        val next = if (stationary) null else surface(depth, width, height, k, worldFromCamera, texture)
        synchronized(lock) {
            if (frameGeneration != generation) return
            surface = next
            if (stationary) {
                val origin = Rigid.translation(worldFromCamera)
                for (point in points) sweepMap.add(point, origin, point[6].toDouble())
                // Rebuild the voxels used by fitMap too: superseded depths
                // must not keep teaching the next frame the old ghost layers.
                voxels.clear()
                pending.clear()
                emitted = 0
                for (point in sweepMap.points()) add(point)
                replacePending = true
            } else {
                for (point in points) add(point)
            }
            lastStatus = if (emitted >= MAX_POINTS) "full" else "ok"
        }
    }

    /** Depth grid for the textured surface (the viewer tears the mesh at depth jumps). */
    private fun surface(
        depth: FloatArray,
        width: Int,
        height: Int,
        k: Intrinsics,
        worldFromCamera: DoubleArray,
        texture: ByteArray,
    ): Surface {
        val columns = (width - 1) / SURFACE_STEP + 1
        val rows = (height - 1) / SURFACE_STEP + 1
        val grid = ByteBuffer.allocate(columns * rows * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (row in 0 until rows) {
            for (column in 0 until columns) {
                val z = depth[row * SURFACE_STEP * width + column * SURFACE_STEP]
                grid.putFloat(if (z >= MIN_DEPTH_M) z else 0f)
            }
        }
        return Surface(
            worldFromCamera, k.toList(), width, height, SURFACE_STEP, columns, rows, grid.array(), texture,
        )
    }

    private fun infer(pixels: ByteArray, width: Int, height: Int): FloatArray {
        val plane = width * height
        val input = FloatBuffer.allocate(3 * plane)
        for (c in 0 until 3) {
            for (i in 0 until plane) {
                val value = (pixels[i * 3 + c].toInt() and 0xff) / 255f
                input.put(c * plane + i, (value - MEAN[c]) / STD[c])
            }
        }
        OnnxTensor.createTensor(env, input, longArrayOf(1, 3, height.toLong(), width.toLong())).use { tensor ->
            session.run(mapOf(inputName to tensor)).use { result ->
                val output = (result.get(0) as OnnxTensor).floatBuffer
                return FloatArray(output.remaining()).also { output.get(it) }
            }
        }
    }

    /**
     * Scale and shift (1/depth = a * disparity + b) from the pixels that see
     * the table plane, or null when too little of the table is in view.
     */
    private fun fitTable(
        disparity: FloatArray,
        width: Int,
        height: Int,
        k: Intrinsics,
        worldFromCamera: DoubleArray,
    ): Fit? {
        val origin = Rigid.translation(worldFromCamera)
        val xs = ArrayList<Double>()
        val ys = ArrayList<Double>()
        for (v in 0 until height step FIT_STEP) {
            for (u in 0 until width step FIT_STEP) {
                val ray = k.ray(u.toDouble(), v.toDouble())
                // With the ray's camera z = 1, the ray parameter is the depth.
                val t = hitTable(origin, Rigid.direction(worldFromCamera, ray)) ?: continue
                if (t < MIN_DEPTH_M || t > MAX_FIT_DEPTH_M) continue
                xs.add(disparity[v * width + u].toDouble())
                ys.add(1 / t)
            }
        }
        return fitLine(xs, ys)
    }

    /**
     * Scale and shift from the mapped points in view: each one projected into
     * the frame (the nearest per fit cell, so hidden ones drop out) gives a
     * known depth for its pixel. Null when the frame sees too little of the map.
     */
    private fun fitMap(
        disparity: FloatArray,
        width: Int,
        height: Int,
        k: Intrinsics,
        worldFromCamera: DoubleArray,
    ): Fit? {
        val cameraFromWorld = Rigid.inverse(worldFromCamera)
        val columns = (width + FIT_STEP - 1) / FIT_STEP
        val rows = (height + FIT_STEP - 1) / FIT_STEP
        val nearest = FloatArray(columns * rows) { Float.MAX_VALUE }
        val pixels = IntArray(columns * rows)
        val keys = synchronized(lock) { voxels.keys.toLongArray() }
        for (key in keys) {
            val x = centre((key shr 42) and MASK)
            val y = centre((key shr 21) and MASK)
            val z = centre(key and MASK)
            val p = Rigid.point(cameraFromWorld, x, y, z)
            if (p[2] < MIN_DEPTH_M || p[2] > MAX_DEPTH_M) continue
            val u = k.fx * p[0] / p[2] + k.cx
            val v = k.fy * p[1] / p[2] + k.cy
            if (u < 0 || v < 0 || u >= width || v >= height) continue
            val cell = (v.toInt() / FIT_STEP) * columns + u.toInt() / FIT_STEP
            if (p[2] < nearest[cell]) {
                nearest[cell] = p[2].toFloat()
                // Pair the depth with the actual projected pixel, not the
                // cell centre (which may be a different side of an edge).
                pixels[cell] = v.toInt() * width + u.toInt()
            }
        }
        val xs = ArrayList<Double>()
        val ys = ArrayList<Double>()
        for (row in 0 until rows) {
            for (column in 0 until columns) {
                val z = nearest[row * columns + column]
                if (z == Float.MAX_VALUE) continue
                xs.add(disparity[pixels[row * columns + column]].toDouble())
                ys.add(1.0 / z)
            }
        }
        return fitLine(xs, ys)
    }

    /** Centre of voxel index [index] along one axis, in metres. */
    private fun centre(index: Long) = ((index - OFFSET) + 0.5) * VOXEL_M

    /**
     * RANSAC line 1/depth = a * disparity + b over the samples, refined by
     * least squares on its inliers; null when too few agree or they span too
     * little depth.
     */
    private fun fitLine(xs: List<Double>, ys: List<Double>): Fit? {
        if (xs.size < MIN_FIT_SAMPLES) return null
        var bestA = 0.0
        var bestB = 0.0
        var bestCount = 0
        repeat(RANSAC_ITERATIONS) {
            val i = random.nextInt(xs.size)
            val j = random.nextInt(xs.size)
            val dx = xs[i] - xs[j]
            if (abs(dx) < 1e-6) return@repeat
            val a = (ys[i] - ys[j]) / dx
            if (a <= 0) return@repeat // Nearer (larger disparity) must mean larger 1/depth.
            val b = ys[i] - a * xs[i]
            val count = xs.indices.count { abs(a * xs[it] + b - ys[it]) < INLIER_RATIO * ys[it] }
            if (count > bestCount) {
                bestCount = count
                bestA = a
                bestB = b
            }
        }
        if (bestCount < MIN_FIT_SAMPLES || bestCount < xs.size * MIN_INLIER_SHARE) return null
        // Least squares on the inliers, which must span a useful depth range.
        var n = 0
        var sx = 0.0
        var sy = 0.0
        var sxx = 0.0
        var sxy = 0.0
        var nearest = 0.0
        var farthest = Double.MAX_VALUE
        for (i in xs.indices) {
            if (abs(bestA * xs[i] + bestB - ys[i]) >= INLIER_RATIO * ys[i]) continue
            n++
            sx += xs[i]
            sy += ys[i]
            sxx += xs[i] * xs[i]
            sxy += xs[i] * ys[i]
            nearest = maxOf(nearest, ys[i])
            farthest = minOf(farthest, ys[i])
        }
        if (nearest / farthest < MIN_DEPTH_SPAN) return null
        val denominator = n * sxx - sx * sx
        val far = 1 / farthest
        if (abs(denominator) < 1e-12) return Fit(bestA, bestB, far)
        val a = (n * sxy - sx * sy) / denominator
        return if (a > 0) Fit(a, (sy - a * sx) / n, far) else Fit(bestA, bestB, far)
    }

    /** 1/depth = [a] * disparity + [b], fitted on samples up to [farthest] metres. */
    private data class Fit(val a: Double, val b: Double, val farthest: Double)

    /** False at depth edges, where pixels smear between foreground and background. */
    private fun smooth(depth: FloatArray, width: Int, u: Int, v: Int, z: Float): Boolean {
        for (neighbour in intArrayOf(
            v * width + u - EDGE_SPAN, v * width + u + EDGE_SPAN,
            (v - EDGE_SPAN) * width + u, (v + EDGE_SPAN) * width + u,
        )) {
            val ratio = depth[neighbour] / z
            if (ratio < 1 - EDGE_RATIO || ratio > 1 + EDGE_RATIO) return false
        }
        return true
    }

    /** Accumulates a point; a voxel is emitted the first time it is hit. */
    private fun add(point: FloatArray) {
        if (emitted >= MAX_POINTS) return
        val key = key(point[0], point[1], point[2])
        val voxel = voxels.getOrPut(key) { Voxel(0, 0, 0, 0) }
        voxel.r += point[3].toInt()
        voxel.g += point[4].toInt()
        voxel.b += point[5].toInt()
        voxel.count++
        if (voxel.count != EMIT_AFTER) return
        if (pending.remaining() < 16) {
            pending = ByteBuffer.allocate(pending.capacity() * 2).order(ByteOrder.LITTLE_ENDIAN)
                .put(pending.flip() as ByteBuffer)
        }
        val x = (floor(point[0] / VOXEL_M) + 0.5) * VOXEL_M
        val y = (floor(point[1] / VOXEL_M) + 0.5) * VOXEL_M
        val z = (floor(point[2] / VOXEL_M) + 0.5) * VOXEL_M
        pending.putFloat(x.toFloat()).putFloat(y.toFloat()).putFloat(z.toFloat())
        pending.put((voxel.r / voxel.count).toByte())
        pending.put((voxel.g / voxel.count).toByte())
        pending.put((voxel.b / voxel.count).toByte())
        pending.put(255.toByte())
        emitted++
    }

    private fun key(x: Float, y: Float, z: Float): Long {
        val i = (floor(x / VOXEL_M).toLong() + OFFSET) and MASK
        val j = (floor(y / VOXEL_M).toLong() + OFFSET) and MASK
        val k = (floor(z / VOXEL_M).toLong() + OFFSET) and MASK
        return (i shl 42) or (j shl 21) or k
    }

    override fun close() {
        session.close()
    }

    companion object {
        /**
         * Model input's longer side: the model's native 518, which bounds the
         * tokens (and time) for landscape robot frames and portrait phone
         * frames alike.
         */
        const val INPUT_SIDE = 518

        /** Model input size for a [width] x [height] frame, both multiples of 14. */
        fun inputSize(width: Int, height: Int): Pair<Int, Int> {
            val scale = INPUT_SIDE.toDouble() / maxOf(width, height)
            fun side(length: Int) = maxOf(14, Math.round(length * scale / 14).toInt() * 14)
            return side(width) to side(height)
        }

        private val MEAN = floatArrayOf(0.485f, 0.456f, 0.406f)
        private val STD = floatArrayOf(0.229f, 0.224f, 0.225f)
        /** Every depth pixel becomes a point (the voxels merge duplicates). */
        private const val STEP = 1

        /** Distance to the neighbours compared when looking for depth edges. */
        private const val EDGE_SPAN = 2
        private const val FIT_STEP = 4
        private const val MIN_DEPTH_M = 0.08
        // Beyond the fitted range the scale is extrapolated, so far points
        // are rougher; looking up from the table, little is nearer than this.
        private const val MAX_DEPTH_M = 2.5
        // Only nearby table: a low camera looking ahead (the robot's) sees the
        // plane z = 0 run to the horizon, but the real table ends long before.
        private const val MAX_FIT_DEPTH_M = 1.0
        private const val MIN_FIT_SAMPLES = 150

        /**
         * Share of the samples that must agree. Off a table's edge the plane
         * z = 0 continues where the camera really sees the floor or the room;
         * a frame mostly like that is skipped rather than mis-scaled.
         */
        private const val MIN_INLIER_SHARE = 0.4

        /** Points may reach this many times the farthest fitted depth. */
        private const val EXTRAPOLATION = 1.4
        private const val MIN_DEPTH_SPAN = 1.25
        private const val INLIER_RATIO = 0.06
        private const val RANSAC_ITERATIONS = 150
        private const val EDGE_RATIO = 0.06f
        private const val VOXEL_M = 0.005
        private const val EMIT_AFTER = 1
        private const val MAX_POINTS = 1_500_000

        /** About 130 x 100 vertices per surface, so many surfaces stay light. */
        private const val SURFACE_STEP = 4
        private const val OFFSET = 1L shl 20
        private const val MASK = (1L shl 21) - 1
    }
}
