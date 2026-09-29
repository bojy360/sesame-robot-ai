package com.example.flutter_sesame.vision

import kotlin.math.acos
import kotlin.math.sqrt
import org.opencv.core.CvType
import org.opencv.core.Mat

/**
 * Pinhole camera intrinsics in pixels for a [width] x [height] image, in
 * OpenCV's camera convention (+X right, +Y down, +Z forward).
 */
internal data class Intrinsics(
    val fx: Double,
    val fy: Double,
    val cx: Double,
    val cy: Double,
    val width: Int,
    val height: Int,
) {
    /** Intrinsics of the same image after rotating it [degrees] clockwise. */
    fun rotated(degrees: Int): Intrinsics = when ((degrees % 360 + 360) % 360) {
        90 -> Intrinsics(fy, fx, height - 1 - cy, cx, height, width)
        180 -> Intrinsics(fx, fy, width - 1 - cx, height - 1 - cy, width, height)
        270 -> Intrinsics(fy, fx, cy, width - 1 - cx, height, width)
        else -> this
    }

    /** Intrinsics of the same image resized to [newWidth] x [newHeight]. */
    fun scaled(newWidth: Int, newHeight: Int): Intrinsics {
        val sx = newWidth.toDouble() / width
        val sy = newHeight.toDouble() / height
        return Intrinsics(
            fx * sx, fy * sy, (cx + 0.5) * sx - 0.5, (cy + 0.5) * sy - 0.5, newWidth, newHeight,
        )
    }

    fun cameraMatrix(): Mat = Mat(3, 3, CvType.CV_64F).apply {
        put(0, 0, fx, 0.0, cx, 0.0, fy, cy, 0.0, 0.0, 1.0)
    }

    /** Direction (z = 1) of the ray through pixel ([u], [v]) in camera coordinates. */
    fun ray(u: Double, v: Double) = doubleArrayOf((u - cx) / fx, (v - cy) / fy, 1.0)

    fun toList() = listOf(fx, fy, cx, cy)
}

/** Row-major 4x4 rigid transforms stored in DoubleArrays of 16. */
internal object Rigid {
    fun identity() = doubleArrayOf(
        1.0, 0.0, 0.0, 0.0,
        0.0, 1.0, 0.0, 0.0,
        0.0, 0.0, 1.0, 0.0,
        0.0, 0.0, 0.0, 1.0,
    )

    /** From a row-major 3x3 rotation and a translation. */
    fun of(r: DoubleArray, t: DoubleArray) = doubleArrayOf(
        r[0], r[1], r[2], t[0],
        r[3], r[4], r[5], t[1],
        r[6], r[7], r[8], t[2],
        0.0, 0.0, 0.0, 1.0,
    )

    fun mul(a: DoubleArray, b: DoubleArray): DoubleArray {
        val out = DoubleArray(16)
        for (i in 0 until 4) for (j in 0 until 4) {
            var sum = 0.0
            for (k in 0 until 4) sum += a[i * 4 + k] * b[k * 4 + j]
            out[i * 4 + j] = sum
        }
        return out
    }

    fun inverse(m: DoubleArray): DoubleArray {
        val r = doubleArrayOf(m[0], m[4], m[8], m[1], m[5], m[9], m[2], m[6], m[10])
        val t = doubleArrayOf(
            -(r[0] * m[3] + r[1] * m[7] + r[2] * m[11]),
            -(r[3] * m[3] + r[4] * m[7] + r[5] * m[11]),
            -(r[6] * m[3] + r[7] * m[7] + r[8] * m[11]),
        )
        return of(r, t)
    }

    fun point(m: DoubleArray, x: Double, y: Double, z: Double) = doubleArrayOf(
        m[0] * x + m[1] * y + m[2] * z + m[3],
        m[4] * x + m[5] * y + m[6] * z + m[7],
        m[8] * x + m[9] * y + m[10] * z + m[11],
    )

    fun direction(m: DoubleArray, v: DoubleArray) = doubleArrayOf(
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[4] * v[0] + m[5] * v[1] + m[6] * v[2],
        m[8] * v[0] + m[9] * v[1] + m[10] * v[2],
    )

    fun translation(m: DoubleArray) = doubleArrayOf(m[3], m[7], m[11])

    fun distance(a: DoubleArray, b: DoubleArray): Double {
        val dx = a[3] - b[3]
        val dy = a[7] - b[7]
        val dz = a[11] - b[11]
        return sqrt(dx * dx + dy * dy + dz * dz)
    }

    /** Rotation angle between two poses, in radians. */
    fun angle(a: DoubleArray, b: DoubleArray): Double {
        // trace(Ra^T Rb)
        var trace = 0.0
        for (i in 0 until 3) for (k in 0 until 3) trace += a[k * 4 + i] * b[k * 4 + i]
        return acos(((trace - 1) / 2).coerceIn(-1.0, 1.0))
    }

    /** Average of nearby poses: mean translation, normalized quaternion sum. */
    fun average(poses: List<DoubleArray>): DoubleArray {
        val t = DoubleArray(3)
        val q = DoubleArray(4)
        val reference = quaternion(poses.first())
        for (pose in poses) {
            for (i in 0 until 3) t[i] += pose[i * 4 + 3] / poses.size
            val p = quaternion(pose)
            val sign = if (p[0] * reference[0] + p[1] * reference[1] +
                p[2] * reference[2] + p[3] * reference[3] < 0) -1.0 else 1.0
            for (i in 0 until 4) q[i] += sign * p[i]
        }
        val norm = sqrt(q.sumOf { it * it })
        for (i in 0 until 4) q[i] /= norm
        return of(rotation(q), t)
    }

    /** (w, x, y, z) of the rotation part. */
    private fun quaternion(m: DoubleArray): DoubleArray {
        val trace = m[0] + m[5] + m[10]
        return if (trace > 0) {
            val s = sqrt(trace + 1) * 2
            doubleArrayOf(s / 4, (m[9] - m[6]) / s, (m[2] - m[8]) / s, (m[4] - m[1]) / s)
        } else if (m[0] > m[5] && m[0] > m[10]) {
            val s = sqrt(1 + m[0] - m[5] - m[10]) * 2
            doubleArrayOf((m[9] - m[6]) / s, s / 4, (m[1] + m[4]) / s, (m[2] + m[8]) / s)
        } else if (m[5] > m[10]) {
            val s = sqrt(1 + m[5] - m[0] - m[10]) * 2
            doubleArrayOf((m[2] - m[8]) / s, (m[1] + m[4]) / s, s / 4, (m[6] + m[9]) / s)
        } else {
            val s = sqrt(1 + m[10] - m[0] - m[5]) * 2
            doubleArrayOf((m[4] - m[1]) / s, (m[2] + m[8]) / s, (m[6] + m[9]) / s, s / 4)
        }
    }

    private fun rotation(q: DoubleArray): DoubleArray {
        val (w, x, y, z) = q
        return doubleArrayOf(
            1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w),
            2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w),
            2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y),
        )
    }
}

/**
 * Where the ray from [origin] along [direction] (world coordinates) meets the
 * table plane z = 0, as the ray parameter; null when it points away from it.
 */
internal fun hitTable(origin: DoubleArray, direction: DoubleArray): Double? {
    if (origin[2] <= 0 || direction[2] >= -1e-6) return null
    return -origin[2] / direction[2]
}
