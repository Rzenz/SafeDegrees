package com.example.tempsens_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Bridge for what Flutter can't do alone: the service that keeps the app
 * alive in Recents, the home-screen widget, and Back = leave it running.
 * Dart side: `Native` in lib/main.dart.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safedegrees/background")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> try {
                        MonitorService.start(this, call.argument<String>("text") ?: "")
                        result.success(true)
                    } catch (e: Exception) {
                        // Android 12+ refuses to start it from the background.
                        result.error("start", e.message, null)
                    }
                    "update" -> {
                        MonitorService.update(this, call.argument<String>("text") ?: "")
                        result.success(null)
                    }
                    "stop" -> {
                        MonitorService.stop(this)
                        result.success(null)
                    }
                    "widget" -> {
                        TempWidget.save(
                            this,
                            temp = call.argument<String>("temp") ?: "--°",
                            status = call.argument<String>("status") ?: "",
                            tone = call.argument<String>("tone") ?: "off",
                            detail = call.argument<String>("detail") ?: "",
                        )
                        result.success(null)
                    }
                    "widgetCount" -> result.success(TempWidget.count(this))
                    "canPinWidget" -> result.success(TempWidget.canPin(this))
                    "pinWidget" -> result.success(TempWidget.pin(this))
                    "moveToBack" -> result.success(moveTaskToBack(true))
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        // Leaving for good (swiped from Recents), not a rotation: Flutter stops
        // with this activity, so the alarms stop too. The service says so.
        if (isFinishing && !isChangingConfigurations) MonitorService.closed(this)
        super.onDestroy()
    }
}
