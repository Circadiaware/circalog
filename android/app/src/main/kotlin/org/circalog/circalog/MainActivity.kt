package org.circalog.circalog

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var light: AmbientLight? = null
    private var files: ExchangeFiles? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        light = AmbientLight(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        files = ExchangeFiles(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    @Deprecated("Activity result forwarding for the Flutter host")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (files?.result(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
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
        files?.close()
        files = null
        light?.close()
        light = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
