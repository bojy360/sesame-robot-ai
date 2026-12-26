package com.example.flutter_sesame

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var notice: NoticeChannel? = null
    private var backup: BackupChannel? = null
    private var head: HeadChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notice = NoticeChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        backup = BackupChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        head = HeadChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        notice?.dispose()
        notice = null
        backup?.dispose()
        backup = null
        head?.dispose()
        head = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
