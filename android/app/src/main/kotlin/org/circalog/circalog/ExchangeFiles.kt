package org.circalog.circalog

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

/** One selected document, no broad storage permission or persistent URI grant. */
class ExchangeFiles(private val host: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.circalog/exchange")
    private var pending: MethodChannel.Result? = null
    private var output: ByteArray? = null
    private val request = 8208

    init {
        channel.setMethodCallHandler { call, reply ->
            if (call.method != "save" && call.method != "open") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            if (pending != null) {
                reply.error("busy", "Finish the open document request.", null)
                return@setMethodCallHandler
            }
            val save = call.method == "save"
            val intent = Intent(if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            pending = reply
            try {
                intent.type = "*/*"
                if (save) {
                    val name = requireNotNull(call.argument<String>("name"))
                    output = requireNotNull(call.argument<ByteArray>("bytes"))
                    intent.putExtra(Intent.EXTRA_TITLE, name)
                    intent.type = if (name.endsWith(".csv")) "text/csv" else "application/octet-stream"
                }
                host.startActivityForResult(intent, request)
            } catch (_: Exception) {
                fail()
            }
        }
    }

    fun result(code: Int, resultCode: Int, intent: Intent?): Boolean {
        if (code != request) return false
        val reply = pending ?: return true
        val bytes = output
        output = null
        if (resultCode != Activity.RESULT_OK) {
            pending = null
            reply.success(null)
            return true
        }
        val uri = intent?.data
        if (uri == null || uri.scheme != "content") {
            fail()
            return true
        }
        Thread {
            try {
                // CREATE_DOCUMENT returns a new document rather than overwriting a namesake. Close the stream, then read the selected URI back independently.
                if (bytes != null) {
                    requireNotNull(host.contentResolver.openOutputStream(uri, "w")).use { it.write(bytes) }
                }
                val readBack = read(uri)
                host.runOnUiThread {
                    if (pending === reply) {
                        pending = null
                        reply.success(readBack)
                    }
                }
            } catch (_: Exception) {
                host.runOnUiThread { if (pending === reply) fail() }
            }
        }.start()
        return true
    }

    private fun read(uri: Uri): ByteArray {
        val bytes = ByteArrayOutputStream()
        val buffer = ByteArray(65536)
        requireNotNull(host.contentResolver.openInputStream(uri)).use { input ->
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                require(count > 0 && bytes.size() + count <= 32 * 1024 * 1024)
                bytes.write(buffer, 0, count)
            }
        }
        return bytes.toByteArray()
    }

    private fun fail() {
        val reply = pending
        pending = null
        output = null
        reply?.error("file", "Choose an accessible local document.", null)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        fail()
    }
}
