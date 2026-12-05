package com.aireminder.ai_reminder_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var liteRtLmPlugin: LiteRtLmPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val plugin = LiteRtLmPlugin(applicationContext)
        plugin.registerWith(flutterEngine)
        liteRtLmPlugin = plugin
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        liteRtLmPlugin?.dispose()
        liteRtLmPlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
