package org.circalog.circalog

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Optional post-save confirmation haptic. Capability is the device vibrator itself, never a build flag. */
internal class Haptics(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.circalog/haptics")
    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        context.applicationContext.getSystemService(VibratorManager::class.java)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.applicationContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "capability" -> result.success(vibrator?.hasVibrator() == true)
                "confirmSave" -> {
                    val device = vibrator
                    if (device != null && device.hasVibrator()) {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                device.vibrate(
                                    VibrationEffect.createOneShot(35L, VibrationEffect.DEFAULT_AMPLITUDE),
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                device.vibrate(35L)
                            }
                        } catch (_: RuntimeException) {
                            // A unavailable or protected vibrator must stay silent; the save is already durable.
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }
}
