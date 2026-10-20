package com.example.flutter_sesame.vision

import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.floor
import kotlin.math.hypot

/**
 * A stationary camera's 2.5D panorama. A ray owns one coloured point, even
 * when successive monocular predictions put that point at different depths.
 * Prefer the most central observation; averaging incompatible depths would
 * invent a surface between foreground and background. Not for moving cameras.
 * The caller serializes access with the depth-fusion lock.
 */
internal class SweepMap {
    private data class Sample(val point: FloatArray, val quality: Double)
    private val rays = HashMap<Int, Sample>()

    fun clear() = rays.clear()

    fun add(point: FloatArray, origin: DoubleArray, quality: Double) {
        val x = point[0] - origin[0]
        val y = point[1] - origin[1]
        val z = point[2] - origin[2]
        if (!x.isFinite() || !y.isFinite() || !z.isFinite() || !quality.isFinite()) return
        if (hypot(hypot(x, y), z) < 1e-6) return
        val yaw = atan2(y, x)
        val pitch = atan2(z, hypot(x, y))
        val column = floor((yaw + PI) / (2 * PI) * COLUMNS).toInt().coerceIn(0, COLUMNS - 1)
        val row = floor((pitch + PI / 2) / PI * ROWS).toInt().coerceIn(0, ROWS - 1)
        val key = row * COLUMNS + column
        val previous = rays[key]
        if (previous == null || quality > previous.quality) rays[key] = Sample(point, quality)
    }

    fun points(): Sequence<FloatArray> = rays.values.asSequence().map { it.point }

    private companion object {
        // 0.3 degrees: bounded at 720,000 rays, independent of sweep count.
        const val COLUMNS = 1200
        const val ROWS = 600
    }
}
