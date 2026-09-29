package com.example.flutter_sesame

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var gesture: GestureChannel? = null
    private var notice: NoticeChannel? = null
    private var vision: VisionChannel? = null
    private var backup: BackupChannel? = null
    private var eyes: EyesChannel? = null
    private var head: HeadChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        gesture = GestureChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        notice = NoticeChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        vision = VisionChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        backup = BackupChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        eyes = EyesChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        head = HeadChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        gesture?.dispose()
        gesture = null
        notice?.dispose()
        notice = null
        vision?.dispose()
        vision = null
        backup?.dispose()
        backup = null
        eyes?.dispose()
        eyes = null
        head?.dispose()
        head = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
