package com.example.flutter_sesame

import android.content.Context
import android.graphics.Bitmap
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.example.flutter_sesame.vision.DepthFusion
import com.example.flutter_sesame.vision.DetectedBox
import com.example.flutter_sesame.vision.Intrinsics
import com.example.flutter_sesame.vision.MarkerMap
import com.example.flutter_sesame.vision.MarkerSighting
import com.example.flutter_sesame.vision.ObjectTracker
import com.example.flutter_sesame.vision.Rigid
import com.example.flutter_sesame.vision.RobotRig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.tan
import org.opencv.android.OpenCVLoader
import org.opencv.android.Utils
import org.opencv.core.Core
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.MatOfByte
import org.opencv.core.MatOfInt
import org.opencv.core.Size
import org.opencv.imgcodecs.Imgcodecs
import org.opencv.imgproc.Imgproc
import org.opencv.objdetect.ArucoDetector
import org.opencv.objdetect.DetectorParameters
import org.opencv.objdetect.Objdetect

/**
 * Robot-vision pipeline behind the `sesame/vision` method channel: from
 * camera frames it tracks the camera pose against ArUco markers on the table
 * (MarkerMap), builds a coloured point cloud from Depth Anything V2 depth
 * (DepthFusion) and places detected objects in the world (ObjectTracker).
 *
 * Frames arrive as NV21 from the phone's camera (`camera` plugin, sensor
 * orientation) or as JPEG, e.g. from the robot's camera stream; both are
 * rotated upright first, so every result is in the upright frame. Tracking
 * runs on one thread and replies per frame; depth runs on a second thread on
 * selected key frames, and its points come back with later frames.
 *
 * Each frame has a role. A `camera` frame finds its own pose from the
 * markers in view. With a [RobotRig] set, an overhead phone sends `tracker`
 * frames that only locate the robot by the marker on its back, and the
 * robot's camera sends `robot` frames that take their pose from that and the
 * gimbal angles, so depth and objects come from the robot's own view.
 * A fixed rig skips the overhead phone: the robot stands still at the world
 * origin on the table and only its gimbal turns.
 */
class VisionChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "sesame/vision")
    private val tracking = Executors.newSingleThreadExecutor()
    private val depthThread = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var detector: ArucoDetector? = null
    private var markers = MarkerMap(DEFAULT_MARKER_SIZE_M)
    private var depth: DepthFusion? = null
    private var objects: ObjectTracker? = null
    private val depthBusy = AtomicBoolean(false)
    private val intrinsicsCache = HashMap<String, Intrinsics>()

    private var previousPose: DoubleArray? = null
    private var previousPoseTime = 0L
    private var rejectedJumps = 0
    private var keyframePose: DoubleArray? = null
    private var keyframeTime = 0L
    private var detectTime = 0L
    private var boxes: List<DetectedBox> = emptyList()
    private var sentMapVersion = -1

    private var rig: RobotRig? = null

    /** Role of the last frame that found its own pose ([previousPose]'s camera). */
    private var lastRole = ""
    private var body: DoubleArray? = null
    private var bodyTime = 0L
    private var bodySteady = false

    /** The robot stands still at the origin ([RobotRig] without a marker). */
    private var fixedBody = false
    private var pan = 90.0
    private var tilt = 90.0
    private var gimbalChangedTime = 0L

    /** Intrinsics of the robot's latest frame, for `tracker` results. */
    private var robotK: Intrinsics? = null

    // Reused frame buffers; lazy because OpenCV's native library only loads in open().
    private val yuv by lazy { Mat() }
    private val gray by lazy { Mat() }
    private val rgb by lazy { Mat() }
    private var bitmap: Bitmap? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> run(result) {
                open(
                    call.argument<ByteArray>("depthModel"),
                    call.argument<ByteArray>("detectorModel"),
                    call.argument<Double>("markerSize") ?: DEFAULT_MARKER_SIZE_M,
                )
            }
            "process" -> run(result) { process(call) }
            "reset" -> run(result) {
                reset(call.argument<Double>("markerSize") ?: markers.markerSize)
                null
            }
            "rig" -> run(result) {
                setRig(call)
                null
            }
            "close" -> run(result) { close(); null }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        tracking.execute {
            close()
            depthThread.shutdown()
        }
        tracking.shutdown()
    }

    private fun run(result: MethodChannel.Result, block: () -> Any?) {
        tracking.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Throwable) {
                main.post { result.error("vision", e.message ?: e.toString(), null) }
            }
        }
    }

    /** Loads the models; each one is optional. Returns which features are available. */
    private fun open(depthModel: ByteArray?, detectorModel: ByteArray?, markerSize: Double): Map<String, Any> {
        close()
        if (!OpenCVLoader.initLocal()) throw IllegalStateException("OpenCV failed to load")
        val parameters = DetectorParameters().apply {
            set_cornerRefinementMethod(Objdetect.CORNER_REFINE_SUBPIX)
        }
        detector = ArucoDetector(Objdetect.getPredefinedDictionary(Objdetect.DICT_4X4_50), parameters)
        markers = MarkerMap(markerSize)
        val errors = mutableListOf<String>()
        depth = depthModel?.let {
            try {
                DepthFusion(it)
            } catch (e: Throwable) {
                errors.add("depth: ${e.message}")
                null
            }
        }
        objects = detectorModel?.let {
            try {
                ObjectTracker(context, it)
            } catch (e: Throwable) {
                errors.add("objects: ${e.message}")
                null
            }
        }
        return mapOf("depth" to (depth != null), "objects" to (objects != null), "errors" to errors)
    }

    private fun close() {
        detector = null
        // Closed on the depth thread so a running frame finishes first.
        depth?.let { model ->
            try {
                depthThread.execute { model.close() }
            } catch (_: RejectedExecutionException) {
                model.close()
            }
        }
        depth = null
        objects?.close()
        objects = null
        reset(markers.markerSize)
    }

    private fun reset(markerSize: Double) {
        markers.reset(markerSize)
        depth?.reset()
        objects?.reset()
        previousPose = null
        rejectedJumps = 0
        keyframePose = null
        boxes = emptyList()
        sentMapVersion = -1
        body = if (fixedBody) Rigid.identity() else null
    }

    /**
     * Sets the robot rig from the call's arguments: tracked by its back marker
     * (`markerId`), standing still at the origin (`fixed`, where `height` is
     * the camera's height above the table), or none.
     */
    private fun setRig(call: MethodCall) {
        val fixed = call.argument<Boolean>("fixed") == true
        val id = call.argument<Int>("markerId")
        val forward = call.argument<Double>("forward") ?: 0.0
        val height = call.argument<Double>("height") ?: 0.0
        rig = when {
            fixed -> RobotRig(NO_MARKER, 0.0, forward, height)
            id != null -> RobotRig(
                id,
                call.argument<Double>("markerSize") ?: throw IllegalArgumentException("markerSize missing"),
                forward,
                height,
            )
            else -> null
        }
        fixedBody = fixed
        markers.excluded = if (!fixed && id != null) setOf(id) else emptySet()
        body = if (fixed) Rigid.identity() else null
        bodySteady = fixed
    }

    private fun bodyFresh(now: Long) = fixedBody || now - bodyTime <= BODY_STALE_MS

    /** The robot camera's pose from the latest body pose, while it is fresh. */
    private fun robotCameraPose(now: Long): DoubleArray? {
        val rig = rig ?: return null
        val body = body ?: return null
        if (!bodyFresh(now)) return null
        return rig.cameraPose(body, pan, tilt)
    }

    private fun process(call: MethodCall): Map<String, Any?> {
        val started = SystemClock.elapsedRealtime()
        val detector = detector ?: throw IllegalStateException("vision not initialized")
        val bytes = call.argument<ByteArray>("bytes") ?: throw IllegalArgumentException("frame missing")
        val rotation = call.argument<Int>("rotation") ?: 0
        val role = call.argument<String>("role") ?: ROLE_CAMERA
        if (role != ROLE_ROBOT && role != lastRole) {
            // The previous pose belonged to the other camera.
            lastRole = role
            previousPose = null
            rejectedJumps = 0
        }
        call.argument<List<Int>>("gimbal")?.let { (newPan, newTilt) ->
            // -1: the axis is off and rests near its centre.
            val p = if (newPan < 0) 90.0 else newPan.toDouble()
            val t = if (newTilt < 0) 90.0 else newTilt.toDouble()
            if (p != pan || t != tilt) gimbalChangedTime = SystemClock.elapsedRealtime()
            pan = p
            tilt = t
        }
        val k = when (call.argument<String>("format")) {
            "nv21" -> decodeNv21(call, bytes, rotation)
            "jpeg" -> decodeJpeg(call, bytes, rotation)
            else -> throw IllegalArgumentException("unknown frame format")
        }
        var rgbReady = false
        fun uprightRgb(): Mat {
            if (!rgbReady) {
                colour(rotation)
                rgbReady = true
            }
            return rgb
        }

        // Markers and camera pose. The robot's frames take theirs from the rig.
        val sightings = if (role == ROLE_ROBOT) emptyList() else detect(detector)
        val now = SystemClock.elapsedRealtime()
        val pose: DoubleArray?
        val steady: Boolean
        when (role) {
            ROLE_ROBOT -> {
                robotK = k
                pose = robotCameraPose(now)
                steady = pose != null && bodySteady && now - gimbalChangedTime > GIMBAL_SETTLE_MS
            }
            else -> {
                val own = plausible(markers.track(sightings, k, previousPose), now)
                steady = own != null && isSteady(own, previousPose, now - previousPoseTime)
                if (own != null) {
                    previousPose = own
                    previousPoseTime = now
                }
                if (role == ROLE_TRACKER) {
                    if (own != null) locateRobot(sightings, k, own, now)
                    pose = robotCameraPose(now)
                } else {
                    pose = own
                }
            }
        }

        // Objects, a few times a second; the overhead view only tracks.
        val objectTracker = objects
        val looks = role != ROLE_TRACKER
        // A standing robot sweeping its gimbal mostly sees past the table,
        // where objects assumed to stand on it land in the wrong place.
        val detects = looks && !(role == ROLE_ROBOT && fixedBody)
        if (detects && objectTracker != null && now - detectTime >= DETECT_INTERVAL_MS) {
            detectTime = now
            boxes = objectTracker.detect(detectionBitmap(uprightRgb()))
            if (pose != null) objectTracker.update(boxes, k, pose)
        }

        // Depth on key frames: steady, and moved since the last one.
        val depthModel = depth
        if (looks && depthModel != null && pose != null && steady && isKeyframe(pose, now) &&
            depthBusy.compareAndSet(false, true)
        ) {
            keyframePose = pose
            keyframeTime = now
            val (width, height) = DepthFusion.inputSize(k.width, k.height)
            val small = Mat()
            Imgproc.resize(uprightRgb(), small, Size(width.toDouble(), height.toDouble()), 0.0, 0.0, Imgproc.INTER_AREA)
            val texture = textureMat(uprightRgb())
            val generation = depthModel.generation()
            val stationary = role == ROLE_ROBOT && fixedBody
            val depthK = k.scaled(width, height)
            depthThread.execute {
                try {
                    depthModel.fuse(small, depthK, pose, encodeJpeg(texture), generation, stationary)
                } catch (_: Throwable) {
                    // A failed frame only means fewer points.
                } finally {
                    small.release()
                    texture.release()
                    depthBusy.set(false)
                }
            }
        }

        // A tracker result describes the robot's camera, like a robot one.
        val viewK = if (role == ROLE_TRACKER) {
            robotK ?: fromFov(ROBOT_FRAME_WIDTH, ROBOT_FRAME_HEIGHT, DEFAULT_HFOV_DEG)
        } else {
            k
        }
        val result = HashMap<String, Any?>()
        result["width"] = viewK.width
        result["height"] = viewK.height
        result["intrinsics"] = viewK.toList()
        result["pose"] = pose?.toList()
        result["body"] = if (rig != null && bodyFresh(now)) body?.toList() else null
        result["markers"] = sightings.map { sighting ->
            mapOf(
                "id" to sighting.id,
                "mapped" to (sighting.id in markers.poses),
                "robot" to (sighting.id == rig?.markerId),
                "corners" to sighting.corners.mapIndexed { i, value ->
                    value / (if (i % 2 == 0) k.width else k.height).toDouble()
                },
            )
        }
        if (markers.version != sentMapVersion) {
            sentMapVersion = markers.version
            result["map"] = markers.poses.map { (id, world) -> mapOf("id" to id, "pose" to world.toList()) }
        }
        result["boxes"] = boxes.map {
            mapOf(
                "label" to it.label,
                "score" to it.score.toDouble(),
                "box" to listOf(it.left, it.top, it.right, it.bottom).map(Float::toDouble),
            )
        }
        result["objects"] = objectTracker?.confirmed()?.map {
            mapOf("id" to it.id, "label" to it.label, "position" to it.position.toList(), "size" to it.size.toList())
        } ?: emptyList<Any>()
        val update = depthModel?.drain()
        result["points"] = update?.points ?: ByteArray(0)
        result["replacePoints"] = update?.replace ?: false
        update?.surface?.let {
            result["surface"] = mapOf(
                "pose" to it.pose.toList(),
                "intrinsics" to it.intrinsics,
                "width" to it.width,
                "height" to it.height,
                "step" to it.step,
                "columns" to it.columns,
                "rows" to it.rows,
                "depth" to it.depth,
                "image" to it.image,
            )
        }
        result["stats"] = mapOf(
            "trackMs" to (SystemClock.elapsedRealtime() - started).toInt(),
            "depthMs" to (depthModel?.lastInferenceMs ?: 0L).toInt(),
            "depthStatus" to (depthModel?.lastStatus ?: "off"),
            "points" to (depthModel?.voxelCount ?: 0),
            "mapped" to markers.poses.size,
        )
        return result
    }

    private fun detect(detector: ArucoDetector): List<MarkerSighting> {
        val corners = ArrayList<Mat>()
        val ids = Mat()
        detector.detectMarkers(gray, corners, ids)
        return corners.indices.map { i ->
            val values = FloatArray(8)
            corners[i].get(0, 0, values)
            MarkerSighting(ids.get(i, 0)[0].toInt(), values)
        }
    }

    /** Whether the camera moved slowly enough since [previous] for a sharp key frame. */
    private fun isSteady(pose: DoubleArray, previous: DoubleArray?, elapsedMs: Long): Boolean {
        previous ?: return false
        val seconds = max(1L, elapsedMs) / 1000.0
        return Rigid.distance(pose, previous) / seconds < MAX_KEYFRAME_SPEED_M_S &&
            Rigid.angle(pose, previous) / seconds < MAX_KEYFRAME_TURN_RAD_S
    }

    /** Updates the robot's body pose from its marker in an overhead frame. */
    private fun locateRobot(sightings: List<MarkerSighting>, k: Intrinsics, worldFromCamera: DoubleArray, now: Long) {
        val rig = rig ?: return
        if (fixedBody) return
        val sighting = sightings.firstOrNull { it.id == rig.markerId } ?: return
        val located = rig.locate(sighting, k.cameraMatrix(), worldFromCamera, markers) ?: return
        val previous = body
        bodySteady = previous != null && now - bodyTime <= BODY_STALE_MS &&
            isSteady(located, previous, now - bodyTime)
        body = located
        bodyTime = now
    }

    /**
     * Drops a pose that jumps far from the last one within a moment, which is
     * almost always the wrong one of a single marker's two IPPE solutions; a
     * jump that persists for several frames is accepted as real.
     */
    private fun plausible(pose: DoubleArray?, now: Long): DoubleArray? {
        val previous = previousPose
        if (pose == null || previous == null || now - previousPoseTime > JUMP_WINDOW_MS) {
            rejectedJumps = 0
            return pose
        }
        val jump = Rigid.distance(pose, previous) > MAX_JUMP_M || Rigid.angle(pose, previous) > MAX_JUMP_RAD
        if (jump && rejectedJumps < MAX_REJECTED_JUMPS) {
            rejectedJumps++
            return null
        }
        rejectedJumps = 0
        return pose
    }

    /** Frame copy for the surface texture, [TEXTURE_WIDTH] wide. */
    private fun textureMat(source: Mat): Mat {
        val scale = TEXTURE_WIDTH.toDouble() / source.cols()
        val texture = Mat()
        Imgproc.resize(source, texture, Size(TEXTURE_WIDTH.toDouble(), source.rows() * scale), 0.0, 0.0, Imgproc.INTER_AREA)
        return texture
    }

    private fun encodeJpeg(rgb: Mat): ByteArray {
        val bgr = Mat()
        Imgproc.cvtColor(rgb, bgr, Imgproc.COLOR_RGB2BGR)
        val bytes = MatOfByte()
        Imgcodecs.imencode(".jpg", bgr, bytes, MatOfInt(Imgcodecs.IMWRITE_JPEG_QUALITY, 80))
        bgr.release()
        return bytes.toArray()
    }

    private fun isKeyframe(pose: DoubleArray, now: Long): Boolean {
        if (now - keyframeTime < KEYFRAME_INTERVAL_MS) return false
        val last = keyframePose ?: return true
        return Rigid.distance(pose, last) > KEYFRAME_MOVE_M || Rigid.angle(pose, last) > KEYFRAME_TURN_RAD
    }

    /** Fills [gray] (upright) from an NV21 frame; returns upright intrinsics. */
    private fun decodeNv21(call: MethodCall, bytes: ByteArray, rotation: Int): Intrinsics {
        val width = call.argument<Int>("width") ?: throw IllegalArgumentException("width missing")
        val height = call.argument<Int>("height") ?: throw IllegalArgumentException("height missing")
        val stride = call.argument<Int>("bytesPerRow") ?: width
        yuv.create(height * 3 / 2, width, CvType.CV_8UC1)
        if (stride == width) {
            yuv.put(0, 0, bytes.copyOf(width * height * 3 / 2))
        } else {
            val row = ByteArray(width)
            for (y in 0 until height * 3 / 2) {
                System.arraycopy(bytes, y * stride, row, 0, width)
                yuv.put(y, 0, row)
            }
        }
        rotate(yuv.submat(0, height, 0, width), gray, rotation)
        val cameraId = call.argument<String>("cameraId")
        val sensor = if (cameraId != null) {
            intrinsicsCache.getOrPut("$cameraId@${width}x$height") { cameraIntrinsics(cameraId, width, height) }
        } else {
            fromFov(width, height, DEFAULT_HFOV_DEG)
        }
        return sensor.rotated(rotation)
    }

    /** Fills [gray] and [rgb] (upright) from a JPEG frame; returns upright intrinsics. */
    private fun decodeJpeg(call: MethodCall, bytes: ByteArray, rotation: Int): Intrinsics {
        val bgr = Imgcodecs.imdecode(MatOfByte(*bytes), Imgcodecs.IMREAD_COLOR)
        if (bgr.empty()) throw IllegalArgumentException("invalid JPEG")
        val colour = Mat()
        Imgproc.cvtColor(bgr, colour, Imgproc.COLOR_BGR2RGB)
        rotate(colour, rgb, rotation)
        Imgproc.cvtColor(rgb, gray, Imgproc.COLOR_RGB2GRAY)
        yuv.release() // Marks that rgb is already decoded.
        val given = call.argument<List<Double>>("intrinsics")
        val sensor = if (given != null && given.size == 4) {
            Intrinsics(given[0], given[1], given[2], given[3], bgr.cols(), bgr.rows())
        } else {
            fromFov(bgr.cols(), bgr.rows(), call.argument<Double>("hfov") ?: DEFAULT_HFOV_DEG)
        }
        return sensor.rotated(rotation)
    }

    /** Fills [rgb] (upright) from the current NV21 frame; JPEG frames already did. */
    private fun colour(rotation: Int) {
        if (yuv.empty()) return
        val colour = Mat()
        Imgproc.cvtColor(yuv, colour, Imgproc.COLOR_YUV2RGB_NV21)
        rotate(colour, rgb, rotation)
        colour.release()
    }

    private fun detectionBitmap(source: Mat): Bitmap {
        val scale = DETECT_SIZE.toDouble() / max(source.cols(), source.rows())
        val small = Mat()
        Imgproc.resize(source, small, Size(source.cols() * scale, source.rows() * scale), 0.0, 0.0, Imgproc.INTER_AREA)
        val rgba = Mat()
        Imgproc.cvtColor(small, rgba, Imgproc.COLOR_RGB2RGBA)
        val current = bitmap
        val target = if (current != null && current.width == rgba.cols() && current.height == rgba.rows()) {
            current
        } else {
            Bitmap.createBitmap(rgba.cols(), rgba.rows(), Bitmap.Config.ARGB_8888).also { bitmap = it }
        }
        Utils.matToBitmap(rgba, target)
        small.release()
        rgba.release()
        return target
    }

    private fun rotate(source: Mat, target: Mat, rotation: Int) {
        when ((rotation % 360 + 360) % 360) {
            90 -> Core.rotate(source, target, Core.ROTATE_90_CLOCKWISE)
            180 -> Core.rotate(source, target, Core.ROTATE_180)
            270 -> Core.rotate(source, target, Core.ROTATE_90_COUNTERCLOCKWISE)
            else -> source.copyTo(target)
        }
    }

    /**
     * Intrinsics of a [width] x [height] stream of camera [cameraId] (sensor
     * orientation), from the lens calibration when it looks sane, otherwise
     * from the focal length and sensor size. The stream is assumed to be a
     * centred crop of the active array scaled to the stream size.
     */
    private fun cameraIntrinsics(cameraId: String, width: Int, height: Int): Intrinsics {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val chars = manager.getCameraCharacteristics(cameraId)
        val active = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
            ?: return fromFov(width, height, DEFAULT_HFOV_DEG)
        val focal = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()
        val physical = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
        val pixels = chars.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
        val fromLens = if (focal != null && physical != null && pixels != null && physical.width > 0) {
            focal / physical.width * pixels.width.toDouble()
        } else {
            null
        }
        val calibration = chars.get(CameraCharacteristics.LENS_INTRINSIC_CALIBRATION)
            ?.takeIf { it.size >= 2 && it[0] > 0 }?.get(0)?.toDouble()
        val fx = when {
            calibration != null && (fromLens == null || abs(calibration / fromLens - 1) < 0.3) -> calibration
            fromLens != null -> fromLens
            else -> return fromFov(width, height, DEFAULT_HFOV_DEG)
        }
        val aspect = width.toDouble() / height
        val cropWidth = if (active.width().toDouble() / active.height() > aspect) {
            active.height() * aspect
        } else {
            active.width().toDouble()
        }
        val f = fx * width / cropWidth
        return Intrinsics(f, f, (width - 1) / 2.0, (height - 1) / 2.0, width, height)
    }

    private fun fromFov(width: Int, height: Int, hfovDeg: Double): Intrinsics {
        val f = width / 2.0 / tan(Math.toRadians(hfovDeg) / 2)
        return Intrinsics(f, f, (width - 1) / 2.0, (height - 1) / 2.0, width, height)
    }

    private companion object {
        const val ROLE_CAMERA = "camera"
        const val ROLE_TRACKER = "tracker"
        const val ROLE_ROBOT = "robot"
        const val NO_MARKER = -1

        /** A body pose older than this is no longer where the robot is. */
        const val BODY_STALE_MS = 500L

        /** Time for the gimbal to come to rest after its angles change. */
        const val GIMBAL_SETTLE_MS = 400L
        const val ROBOT_FRAME_WIDTH = 640
        const val ROBOT_FRAME_HEIGHT = 480
        const val DEFAULT_MARKER_SIZE_M = 0.05
        const val DEFAULT_HFOV_DEG = 62.0
        const val DETECT_INTERVAL_MS = 250L
        const val DETECT_SIZE = 480
        const val KEYFRAME_INTERVAL_MS = 250L
        const val KEYFRAME_MOVE_M = 0.03
        const val KEYFRAME_TURN_RAD = 0.09
        const val MAX_KEYFRAME_SPEED_M_S = 0.25
        const val MAX_KEYFRAME_TURN_RAD_S = 0.6
        const val JUMP_WINDOW_MS = 400L
        const val MAX_JUMP_M = 0.06
        const val MAX_JUMP_RAD = 0.35
        const val MAX_REJECTED_JUMPS = 4
        const val TEXTURE_WIDTH = 540
    }
}
