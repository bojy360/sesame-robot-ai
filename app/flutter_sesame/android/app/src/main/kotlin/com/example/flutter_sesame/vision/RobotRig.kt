package com.example.flutter_sesame.vision

import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import org.opencv.core.Mat

/**
 * The robot as seen by an overhead camera: an ArUco marker lies flat on its
 * back with the marker's top edge toward the robot's front, and its own
 * camera sits on a pan/tilt gimbal [forward] metres ahead of and [height]
 * metres above the marker's centre (negative when below).
 *
 * Body frame: origin at the marker's centre, +X to the robot's right, +Y
 * forward, +Z up. The robot stands level on the table, so only its position
 * and heading are taken from the marker.
 */
internal class RobotRig(
    val markerId: Int,
    val markerSize: Double,
    val forward: Double,
    val height: Double,
) {
    /**
     * World-from-body pose from the robot marker seen by a camera at
     * [worldFromCamera], or null when the marker is unclear or not lying
     * roughly flat.
     */
    fun locate(sighting: MarkerSighting, cameraMatrix: Mat, worldFromCamera: DoubleArray, map: MarkerMap): DoubleArray? {
        // Of IPPE's two solutions, the right one has the marker facing up.
        val marker = map.cameraFromMarker(sighting, cameraMatrix, markerSize)
            .filter { it.second <= MAX_ERROR_PX }
            .map { Rigid.mul(worldFromCamera, it.first) }
            .maxByOrNull { it[10] } ?: return null
        if (marker[10] < MIN_UP) return null
        // Heading: the marker's +Y axis on the table.
        val fx = marker[1]
        val fy = marker[5]
        val length = hypot(fx, fy)
        if (length < 1e-6) return null
        val c = fx / length
        val s = fy / length
        return Rigid.of(
            doubleArrayOf(
                s, c, 0.0,
                -c, s, 0.0,
                0.0, 0.0, 1.0,
            ),
            doubleArrayOf(marker[3], marker[7], marker[11]),
        )
    }

    /**
     * World-from-camera of the robot's camera with the gimbal at [pan] and
     * [tilt] degrees (90 = centred; larger turns left and looks up).
     */
    fun cameraPose(worldFromBody: DoubleArray, pan: Double, tilt: Double): DoubleArray {
        val yaw = Math.toRadians(pan - 90)
        val pitch = Math.toRadians(tilt - 90)
        val cy = cos(yaw)
        val sy = sin(yaw)
        val cp = cos(pitch)
        val sp = sin(pitch)
        // Camera axes (OpenCV: +X right, +Y down, +Z forward) in the body
        // frame at the centred gimbal: right = +X, down = -Z, forward = +Y.
        val level = doubleArrayOf(
            1.0, 0.0, 0.0,
            0.0, 0.0, 1.0,
            0.0, -1.0, 0.0,
        )
        val panR = doubleArrayOf(
            cy, -sy, 0.0,
            sy, cy, 0.0,
            0.0, 0.0, 1.0,
        )
        // Pitching up turns the camera's +Z toward its -Y.
        val tiltR = doubleArrayOf(
            1.0, 0.0, 0.0,
            0.0, cp, -sp,
            0.0, sp, cp,
        )
        val bodyFromCamera = Rigid.mul(
            Rigid.of(panR, doubleArrayOf(0.0, forward, height)),
            Rigid.mul(Rigid.of(level, ZERO), Rigid.of(tiltR, ZERO)),
        )
        return Rigid.mul(worldFromBody, bodyFromCamera)
    }

    private companion object {
        const val MAX_ERROR_PX = 4.0

        /** The marker's normal must be within about 35 degrees of up. */
        const val MIN_UP = 0.82
        val ZERO = doubleArrayOf(0.0, 0.0, 0.0)
    }
}
