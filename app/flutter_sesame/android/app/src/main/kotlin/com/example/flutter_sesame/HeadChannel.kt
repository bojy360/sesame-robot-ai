package com.example.flutter_sesame

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * Head tracking for the VR view: while Dart listens on `sesame/head/events`,
 * streams the phone's orientation as a quaternion `[w, x, y, z]` (device to
 * world frame, world Z up) at game rate and keeps the screen on.
 *
 * Uses the game rotation vector (gyroscope + accelerometer), which does not
 * jump when the compass is disturbed; its heading drifts slowly, which the
 * VR view absorbs by recentering.
 */
class HeadChannel(private val activity: Activity, messenger: BinaryMessenger) :
    EventChannel.StreamHandler, SensorEventListener {
    private val events = EventChannel(messenger, "sesame/head/events")
    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var sink: EventChannel.EventSink? = null
    private val quaternion = FloatArray(4)

    init {
        events.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        if (sensor == null) {
            sink.error("no_sensor", "此手机没有陀螺仪姿态传感器", null)
            return
        }
        this.sink = sink
        sensors.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onCancel(arguments: Any?) = stop()

    override fun onSensorChanged(event: SensorEvent) {
        SensorManager.getQuaternionFromVector(quaternion, event.values)
        sink?.success(
            doubleArrayOf(
                quaternion[0].toDouble(), quaternion[1].toDouble(),
                quaternion[2].toDouble(), quaternion[3].toDouble(),
            )
        )
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}

    private fun stop() {
        sensors.unregisterListener(this)
        sink = null
        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    fun dispose() {
        stop()
        events.setStreamHandler(null)
    }
}
