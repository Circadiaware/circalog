package org.circalog.circalog

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Sensor discovery and registration may block on the system service. Keep both off the platform UI thread and serialize events, cancellation and timeout on the same looper. */
internal class AmbientLight(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.circalog/light")
    private val thread = HandlerThread("AmbientLight").apply { start() }
    private val worker = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private val manager by lazy { context.getSystemService(SensorManager::class.java) }
    private val requests = mutableMapOf<String, Request>()
    @Volatile private var active = false
    @Volatile private var closed = false

    init {
        channel.setMethodCallHandler { call, result ->
            val start = SystemClock.elapsedRealtimeNanos()
            worker.post { handle(call, result, start) }
        }
    }

    fun resume() { active = true }

    fun pause() {
        active = false
        worker.post { requests.values.toList().forEach { it.finish("error") } }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        closed = true
        pause()
        thread.quitSafely()
    }

    private fun reply(result: MethodChannel.Result, value: Any?) {
        main.post { if (!closed) result.success(value) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result, start: Long) {
        val id = call.argument<String>("id")
        val capability = call.method == "capability"
        fun status(value: String) {
            reply(result, if (capability) value else mapOf("status" to value))
        }
        if (call.method == "cancel") {
            requests[id]?.finish("error")
            return reply(result, null)
        }
        if (!capability && call.method != "readOnce") {
            main.post { if (!closed) result.notImplemented() }
            return
        }
        try {
            val sensor = manager?.getDefaultSensor(Sensor.TYPE_LIGHT) ?: return status("unavailable")
            if (capability) return status("available")
            if (!active || id == null || id in requests) return status("error")
            val timeout = (call.argument<Int>("timeoutMs") ?: 0).coerceIn(1, 2000)
            val request = Request(id, result, start)
            requests[id] = request
            request.listen(sensor, timeout)
        } catch (_: SecurityException) {
            status("denied")
        } catch (_: RuntimeException) {
            status("error")
        }
    }

    private inner class Request(
        private val id: String,
        private val result: MethodChannel.Result,
        private val start: Long,
    ) : SensorEventListener {
        private var cachedSampleUs: Long? = null
        private var cachedReceiptUs: Long? = null
        private val expiry = Runnable {
            if (cachedSampleUs != null) finish("stale", cachedSampleUs, cachedReceiptUs)
            else finish("error")
        }

        fun listen(sensor: Sensor, timeoutMs: Int) {
            // Reserve a small part of the caller's deadline to deliver a stale-only result across the channel.
            val remaining = timeoutMs - 100 - (SystemClock.elapsedRealtimeNanos() - start) / 1_000_000
            if (remaining <= 0) return finish("error")
            worker.postDelayed(expiry, remaining)
            try {
                if (manager?.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL, worker) != true) {
                    finish("unavailable")
                }
            } catch (_: SecurityException) {
                finish("denied")
            } catch (_: RuntimeException) {
                finish("error")
            }
        }

        override fun onSensorChanged(event: SensorEvent) {
            if (requests[id] !== this || !active) return
            // SensorEvent.timestamp and elapsedRealtimeNanos share the boot clock, including deep sleep. Map their difference to UTC at receipt, without substituting receipt for sample.
            val nowNs = SystemClock.elapsedRealtimeNanos()
            val receivedUs = System.currentTimeMillis() * 1000
            val sampleNs = event.timestamp
            if (sampleNs <= 0 || sampleNs > nowNs) return finish("error")
            val sampleUs = receivedUs - (nowNs - sampleNs) / 1000
            if (sampleNs < start) {
                cachedSampleUs = sampleUs
                cachedReceiptUs = receivedUs
                return
            }
            val value = event.values.firstOrNull()
            if (value == null || !value.isFinite() || value < 0) return finish("error")
            // Preserve the shortest decimal that round-trips to the sensor's float rather than displaying widening artifacts.
            finish("ok", sampleUs, receivedUs, value.toString().toDouble())
        }

        override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit

        fun finish(status: String, sampleUs: Long? = null, receivedUs: Long? = null, lux: Double? = null) {
            if (requests[id] !== this) return
            requests.remove(id)
            worker.removeCallbacks(expiry)
            try {
                manager?.unregisterListener(this)
            } catch (_: RuntimeException) {
                // A disconnected service must not take down the diary or produce a second response.
                return reply(result, mapOf("status" to "error"))
            }
            reply(result, mapOf("status" to status, "sampledUs" to sampleUs, "receivedUs" to receivedUs, "lux" to lux))
        }
    }
}
