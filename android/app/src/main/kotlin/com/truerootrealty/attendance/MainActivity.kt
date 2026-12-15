package com.truerootrealty.attendance

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var callingCapturePlugin: CallingCapturePlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        callingCapturePlugin?.detach()
        callingCapturePlugin = CallingCapturePlugin(applicationContext).also { plugin ->
            plugin.attach(flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        callingCapturePlugin?.detach()
        callingCapturePlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
