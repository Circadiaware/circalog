package org.circalog.circalog

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var light: AmbientLight? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        light = AmbientLight(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onResume() {
        super.onResume()
        light?.resume()
    }

    override fun onPause() {
        light?.pause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        light?.close()
        light = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
