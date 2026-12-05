package com.ainova.ai_reminder_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var liteRtLmPlugin: LiteRtLmPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        liteRtLmPlugin = LiteRtLmPlugin(
            context = applicationContext,
            messenger = flutterEngine.dartExecutor.binaryMessenger
        )
    }

    override fun onDestroy() {
        liteRtLmPlugin?.dispose()
        liteRtLmPlugin = null
        super.onDestroy()
    }
}
