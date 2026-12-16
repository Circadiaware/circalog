package org.circalog.circalog

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Launches the real Camera2 QR scanner only after the CAMERA permission is granted. */
class PairingCamera(private val host: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.circalog/pairing_scan")
    private var pending: MethodChannel.Result? = null
    private val scanRequest = 8211
    private val permissionRequest = 8212

    init {
        channel.setMethodCallHandler { call, reply ->
            if (call.method != "scan") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            if (pending != null) {
                reply.error("busy", "Finish the current camera scan first.", null)
                return@setMethodCallHandler
            }
            if (host.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                launch(reply)
            } else {
                pending = reply
                try {
                    host.requestPermissions(arrayOf(Manifest.permission.CAMERA), permissionRequest)
                } catch (_: Exception) {
                    pending = null
                    reply.error("unavailable", "Camera permission could not be requested.", null)
                }
            }
        }
    }

    private fun launch(reply: MethodChannel.Result) {
        pending = reply
        try {
            host.startActivityForResult(Intent(host, PairingScanActivity::class.java), scanRequest)
        } catch (_: Exception) {
            pending = null
            reply.error("unavailable", "Camera preview is unavailable.", null)
        }
    }

    fun permissionsResult(code: Int, grantResults: IntArray): Boolean {
        if (code != permissionRequest) return false
        val reply = pending
        pending = null
        if (reply == null) return true
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            launch(reply)
        } else {
            reply.error("denied", "Camera permission is required to scan the pairing code.", null)
        }
        return true
    }

    fun result(code: Int, resultCode: Int, intent: Intent?): Boolean {
        if (code != scanRequest) return false
        val reply = pending
        pending = null
        if (reply == null) return true
        if (resultCode != Activity.RESULT_OK) {
            reply.success(null)
            return true
        }
        val error = intent?.getStringExtra(PairingScanActivity.EXTRA_ERROR)
        if (error != null) {
            reply.error(error, "Camera scan did not produce a pairing code.", null)
            return true
        }
        val bytes = intent?.getByteArrayExtra(PairingScanActivity.EXTRA_BYTES)
        if (bytes == null || bytes.size != 32) {
            reply.error("invalid", "The scanned code is not a valid pairing code.", null)
            return true
        }
        reply.success(bytes)
        return true
    }

    fun close() {
        channel.setMethodCallHandler(null)
        val reply = pending
        pending = null
        reply?.error("cancelled", "Pairing camera closed.", null)
    }
}
