package com.solvexo.solvexo_pos

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // "New online orders": a high-importance channel (heads-up + sound) for the till's push. The manifest names it as FCM's default channel.
    private fun createOrdersChannel() {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            val nm = getSystemService(android.app.NotificationManager::class.java)
            val ch = android.app.NotificationChannel("new_online_orders", "New online orders", android.app.NotificationManager.IMPORTANCE_HIGH)
            ch.description = "Alerts this till when a new online order arrives"
            nm.createNotificationChannel(ch)
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        createOrdersChannel()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Business-verification screens ask for FLAG_SECURE: no screenshots, no screen recording, a blank recent-apps thumbnail.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "solvexo/screen_privacy").setMethodCallHandler { call, result ->
            if (call.method == "setSecure") {
                val secure = call.arguments as? Boolean ?: false
                runOnUiThread {
                    if (secure) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }

        // L9: who made this device (a Sunmi / iMin / PAX terminal is told apart from a phone by its manufacturer, brand and model).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "solvexo/device_identity").setMethodCallHandler { call, result ->
            if (call.method == "identity") {
                result.success(mapOf("manufacturer" to android.os.Build.MANUFACTURER, "brand" to android.os.Build.BRAND, "model" to android.os.Build.MODEL))
            } else {
                result.notImplemented()
            }
        }

        // L4: the customer-facing screen of an Android POS with a second display (Presentation + its own Flutter engine; see SecondDisplay.kt).
        val second = SecondDisplay(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "solvexo/second_display").setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(second.available())
                "show" -> { runOnUiThread { second.show() }; result.success(null) }
                "hide" -> { runOnUiThread { second.hide() }; result.success(null) }
                "push" -> { second.push(call.arguments as? String ?: ""); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }
}
