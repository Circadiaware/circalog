package org.circalog.circalog

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var light: AmbientLight? = null
    private var files: ExchangeFiles? = null
    private var pairingCamera: PairingCamera? = null
    private var pairingKeystore: PairingKeystore? = null
    private var haptics: Haptics? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        light = AmbientLight(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        files = ExchangeFiles(this, flutterEngine.dartExecutor.binaryMessenger)
        haptics = Haptics(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        pairingCamera = PairingCamera(this, flutterEngine.dartExecutor.binaryMessenger)
        pairingKeystore = PairingKeystore(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    @Deprecated("Activity result forwarding for the Flutter host")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (pairingCamera?.result(requestCode, resultCode, data) == true) return
        if (files?.result(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (pairingCamera?.permissionsResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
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
        pairingCamera?.close()
        pairingCamera = null
        pairingKeystore?.close()
        pairingKeystore = null
        haptics?.close()
        haptics = null
        light?.close()
        light = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
