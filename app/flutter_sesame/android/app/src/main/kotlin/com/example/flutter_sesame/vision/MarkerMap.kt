package com.example.flutter_sesame.vision

import kotlin.math.hypot
import org.opencv.calib3d.Calib3d
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.MatOfDouble
import org.opencv.core.MatOfPoint2f
import org.opencv.core.MatOfPoint3f
import org.opencv.core.Point
import org.opencv.core.Point3

/** One detected ArUco marker: its four corners in image pixels (x, y pairs). */
internal class MarkerSighting(val id: Int, val corners: FloatArray) {
    /** Mean edge length in pixels. */
    val side: Double
        get() {
            var sum = 0.0
            for (i in 0 until 4) {
                val j = (i + 1) % 4
                sum += hypot(
                    (corners[j * 2] - corners[i * 2]).toDouble(),
                    (corners[j * 2 + 1] - corners[i * 2 + 1]).toDouble(),
                )
            }
            return sum / 4
        }
}

/**
 * World map of ArUco markers and the camera pose derived from them.
 *
 * The first marker seen defines the world: its centre is the origin, +X
 * points to its right, +Y to its top edge and +Z out of the paper, so with the
 * marker lying on a table z = 0 is the table and +Z is up. Markers seen next
 * to already mapped ones are added once several sightings agree, which lets
 * the camera roam over a larger area.
 */
internal class MarkerMap(markerSize: Double) {
    var markerSize = markerSize
        private set

    /** Marker id -> world-from-marker pose. */
    val poses = HashMap<Int, DoubleArray>()

    /** Bumped whenever [poses] changes. */
    var version = 0
        private set

    /** Markers that never join the map, e.g. the one on the robot's back. */
    var excluded: Set<Int> = emptySet()
        set(value) {
            field = value
            if (poses.keys.removeAll(value)) version++
            candidates.keys.removeAll(value)
        }

    private val candidates = HashMap<Int, ArrayDeque<DoubleArray>>()
    // Lazy: OpenCV's native library loads in VisionChannel.open(), after construction.
    private val distortion by lazy { MatOfDouble() }

    fun reset(size: Double = markerSize) {
        markerSize = size
        poses.clear()
        candidates.clear()
        version++
    }

    /**
     * Camera pose (world-from-camera) from the markers in view, or null when no
     * mapped marker is seen well enough. Grows the map as a side effect.
     */
    fun track(sightings: List<MarkerSighting>, k: Intrinsics, previous: DoubleArray?): DoubleArray? {
        val usable = sightings.filter { it.side >= MIN_SIDE_PX && it.id !in excluded }
        if (poses.isEmpty()) {
            val origin = usable.minByOrNull { it.id } ?: return null
            poses[origin.id] = Rigid.identity()
            version++
        }
        val known = usable.filter { it.id in poses }
        if (known.isEmpty()) return null
        val cameraMatrix = k.cameraMatrix()
        val pose = if (known.size == 1) {
            single(known[0], cameraMatrix, previous)
        } else {
            multiple(known, cameraMatrix)
        } ?: return null
        for (sighting in usable) {
            if (sighting.id !in poses && sighting.side >= MIN_MAPPING_SIDE_PX) {
                learn(sighting, cameraMatrix, pose)
            }
        }
        return pose
    }

    /** Pose from one mapped marker; IPPE's two solutions are disambiguated by the previous pose. */
    private fun single(sighting: MarkerSighting, cameraMatrix: Mat, previous: DoubleArray?): DoubleArray? {
        val solutions = cameraFromMarker(sighting, cameraMatrix)
        if (solutions.isEmpty() || solutions[0].second > MAX_ERROR_PX) return null
        val world = poses.getValue(sighting.id)
        val candidates = solutions
            .filter { it.second <= solutions[0].second * AMBIGUITY_RATIO }
            .map { Rigid.mul(world, Rigid.inverse(it.first)) }
        return if (previous == null || candidates.size == 1) {
            candidates[0]
        } else {
            candidates.minBy { Rigid.distance(it, previous) + 0.1 * Rigid.angle(it, previous) }
        }
    }

    /** Pose from all mapped markers in view at once. */
    private fun multiple(sightings: List<MarkerSighting>, cameraMatrix: Mat): DoubleArray? {
        val objectPoints = ArrayList<Point3>()
        val imagePoints = ArrayList<Point>()
        for (sighting in sightings) {
            val world = poses.getValue(sighting.id)
            for ((i, corner) in markerCorners().withIndex()) {
                val p = Rigid.point(world, corner.x, corner.y, 0.0)
                objectPoints.add(Point3(p[0], p[1], p[2]))
                imagePoints.add(
                    Point(sighting.corners[i * 2].toDouble(), sighting.corners[i * 2 + 1].toDouble()),
                )
            }
        }
        val objects = MatOfPoint3f(*objectPoints.toTypedArray())
        val images = MatOfPoint2f(*imagePoints.toTypedArray())
        val rvec = Mat()
        val tvec = Mat()
        if (!Calib3d.solvePnP(objects, images, cameraMatrix, distortion, rvec, tvec, false, Calib3d.SOLVEPNP_SQPNP)) {
            return null
        }
        val projected = MatOfPoint2f()
        Calib3d.projectPoints(objects, rvec, tvec, cameraMatrix, distortion, projected)
        val predicted = projected.toArray()
        val error = imagePoints.indices.sumOf {
            hypot(predicted[it].x - imagePoints[it].x, predicted[it].y - imagePoints[it].y)
        } / imagePoints.size
        if (error > MAX_ERROR_PX) return null
        return Rigid.inverse(transform(rvec, tvec))
    }

    /** Adds [sighting]'s marker to the map once enough consistent sightings pile up. */
    private fun learn(sighting: MarkerSighting, cameraMatrix: Mat, worldFromCamera: DoubleArray) {
        val best = cameraFromMarker(sighting, cameraMatrix).firstOrNull() ?: return
        if (best.second > MAX_ERROR_PX) return
        val list = candidates.getOrPut(sighting.id) { ArrayDeque() }
        list.addLast(Rigid.mul(worldFromCamera, best.first))
        if (list.size > MAX_CANDIDATES) list.removeFirst()
        if (list.size < MIN_CANDIDATES) return
        // Keep the sightings close to the median position.
        val median = DoubleArray(3) { axis -> list.map { it[axis * 4 + 3] }.sorted()[list.size / 2] }
        val inliers = list.filter {
            hypot(hypot(it[3] - median[0], it[7] - median[1]), it[11] - median[2]) < MAPPING_TOLERANCE_M
        }
        if (inliers.size < MIN_CANDIDATES - 1) return
        poses[sighting.id] = Rigid.average(inliers)
        candidates.remove(sighting.id)
        version++
    }

    /**
     * IPPE solutions (camera-from-marker, reprojection error) for a marker of
     * side [size], best first.
     */
    fun cameraFromMarker(
        sighting: MarkerSighting,
        cameraMatrix: Mat,
        size: Double = markerSize,
    ): List<Pair<DoubleArray, Double>> {
        val objects = MatOfPoint3f(*markerCorners(size).map { Point3(it.x, it.y, 0.0) }.toTypedArray())
        val images = MatOfPoint2f(
            *(0 until 4).map {
                Point(sighting.corners[it * 2].toDouble(), sighting.corners[it * 2 + 1].toDouble())
            }.toTypedArray(),
        )
        val rvecs = ArrayList<Mat>()
        val tvecs = ArrayList<Mat>()
        val errors = Mat()
        val count = Calib3d.solvePnPGeneric(
            objects, images, cameraMatrix, distortion, rvecs, tvecs, false,
            Calib3d.SOLVEPNP_IPPE_SQUARE, Mat(), Mat(), errors,
        )
        val errorValues = Mat().also { errors.convertTo(it, CvType.CV_64F) }
        return (0 until count)
            .map { transform(rvecs[it], tvecs[it]) to errorValues.get(it, 0)[0] }
            .sortedBy { it.second }
    }

    /** Corners in marker coordinates, in ArUco's order: TL, TR, BR, BL. */
    private fun markerCorners(size: Double = markerSize): List<Point> {
        val h = size / 2
        return listOf(Point(-h, h), Point(h, h), Point(h, -h), Point(-h, -h))
    }

    private fun transform(rvec: Mat, tvec: Mat): DoubleArray {
        val rotation = Mat()
        Calib3d.Rodrigues(rvec, rotation)
        val r = DoubleArray(9)
        rotation.get(0, 0, r)
        val t = DoubleArray(3)
        Mat().also { tvec.convertTo(it, CvType.CV_64F) }.get(0, 0, t)
        return Rigid.of(r, t)
    }

    private companion object {
        const val MIN_SIDE_PX = 24.0
        const val MIN_MAPPING_SIDE_PX = 40.0
        const val MAX_ERROR_PX = 4.0
        const val AMBIGUITY_RATIO = 1.8
        const val MIN_CANDIDATES = 6
        const val MAX_CANDIDATES = 15
        const val MAPPING_TOLERANCE_M = 0.02
    }
}
