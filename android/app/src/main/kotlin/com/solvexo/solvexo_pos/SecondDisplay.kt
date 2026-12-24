package com.solvexo.solvexo_pos

import android.app.Presentation
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.view.Display
import android.view.ViewGroup
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * L4 — the customer-facing screen of an Android POS that has a second display (Sunmi / iMin desk models, or any HDMI screen).
 * A [Presentation] on that display hosts a FlutterView backed by its OWN FlutterEngine that runs the Dart entrypoint `secondDisplayEntry`
 * (lib/main.dart), which draws the same customer-display canvas. The till sends it each display state as a JSON string through [push].
 * Nothing here touches the sale; when there is no second display every call is a no-op.
 */
class SecondDisplay(private val context: Context) {
    private var engine: FlutterEngine? = null
    private var presentation: Presentation? = null
    private var channel: MethodChannel? = null
    private var last: String? = null

    private fun target(): Display? {
        val dm = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        return dm.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()
    }

    fun available(): Boolean = target() != null

    fun show() {
        if (presentation != null) return
        val display = target() ?: return
        val e = FlutterEngine(context)
        e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(io.flutter.FlutterInjector.instance().flutterLoader().findAppBundlePath(), "secondDisplayEntry"))
        val ch = MethodChannel(e.dartExecutor.binaryMessenger, "solvexo/second_display_state")
        engine = e
        channel = ch
        val p = object : Presentation(context, display) {
            override fun onCreate(savedInstanceState: Bundle?) {
                super.onCreate(savedInstanceState)
                val view = FlutterView(context)
                view.attachToFlutterEngine(e)
                setContentView(view, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            }
        }
        presentation = p
        try {
            p.show()
        } catch (ex: Exception) { // the display went away between the check and now
            hide()
            return
        }
        last?.let { ch.invokeMethod("state", it) }
    }

    fun push(json: String) {
        last = json
        channel?.invokeMethod("state", json)
    }

    fun hide() {
        try { presentation?.dismiss() } catch (_: Exception) {}
        presentation = null
        channel = null
        engine?.destroy()
        engine = null
    }
}
