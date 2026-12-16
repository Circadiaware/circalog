package org.circalog.circalog

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.widget.FrameLayout
import android.widget.TextView

/** Camera2 preview and YUV analysis. It returns only a canonical 32-byte QR value. */
class PairingScanActivity : Activity(), TextureView.SurfaceTextureListener {
    companion object {
        const val EXTRA_BYTES = "bytes"
        const val EXTRA_ERROR = "error"
    }

    private var texture: TextureView? = null
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var reader: ImageReader? = null
    private var previewSurface: Surface? = null
    private var workerThread: HandlerThread? = null
    private var worker: Handler? = null
    private var finished = false
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = FrameLayout(this)
        texture = TextureView(this).also {
            it.surfaceTextureListener = this
            root.addView(it, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ))
        }
        root.addView(TextView(this).also {
            it.text = "Scan the pairing code shown on the other device"
            it.setTextColor(Color.WHITE)
            it.setBackgroundColor(0x99000000.toInt())
            it.gravity = Gravity.CENTER
            it.setPadding(24, 24, 24, 24)
        }, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM,
        ))
        setContentView(root)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onBackPressed() {
        if (!finished) {
            finished = true
            setResult(RESULT_CANCELED)
            closeCamera()
            finish()
        }
    }

    override fun onResume() {
        super.onResume()
        if (texture?.isAvailable == true) openCamera()
    }

    override fun onPause() {
        closeCamera()
        if (!finished && !isFinishing) {
            finished = true
            setResult(RESULT_CANCELED)
            finish()
        }
        super.onPause()
    }

    override fun onDestroy() {
        closeCamera()
        super.onDestroy()
    }

    override fun onSurfaceTextureAvailable(surface: android.graphics.SurfaceTexture, width: Int, height: Int) {
        if (!finished) openCamera()
    }

    override fun onSurfaceTextureSizeChanged(surface: android.graphics.SurfaceTexture, width: Int, height: Int) {}

    override fun onSurfaceTextureDestroyed(surface: android.graphics.SurfaceTexture): Boolean = true

    override fun onSurfaceTextureUpdated(surface: android.graphics.SurfaceTexture) {}

    private fun openCamera() {
        if (camera != null || finished) return
        val manager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        if (manager == null) {
            finishError("unavailable")
            return
        }
        try {
            val ids = manager.cameraIdList
            if (ids.isEmpty()) {
                finishError("unavailable")
                return
            }
            val id = ids.firstOrNull {
                manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) ==
                    CameraCharacteristics.LENS_FACING_BACK
            } ?: ids.first()
            val characteristics = manager.getCameraCharacteristics(id)
            val map = characteristics.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            val sizes = map?.getOutputSizes(android.graphics.ImageFormat.YUV_420_888)?.toList().orEmpty()
            if (sizes.isEmpty()) {
                finishError("unavailable")
                return
            }
            val size = sizes
                .filter { it.width.toLong() * it.height in 640L * 480L..1_500_000L }
                .maxByOrNull { it.width.toLong() * it.height }
                ?: sizes.minByOrNull { it.width.toLong() * it.height }!!
            if (size.width.toLong() * size.height > PairingQrFrame.MAX_FRAME_BYTES) {
                finishError("unavailable")
                return
            }
            val thread = HandlerThread("PairingScan").apply { start() }
            workerThread = thread
            val background = Handler(thread.looper)
            worker = background
            val imageReader = ImageReader.newInstance(size.width, size.height, android.graphics.ImageFormat.YUV_420_888, 2)
            reader = imageReader
            imageReader.setOnImageAvailableListener({ available -> analyze(available) }, background)
            val surfaceTexture = texture?.surfaceTexture ?: return
            surfaceTexture.setDefaultBufferSize(size.width, size.height)
            previewSurface = Surface(surfaceTexture)
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(opened: CameraDevice) {
                    if (finished) {
                        opened.close()
                        return
                    }
                    camera = opened
                    val preview = previewSurface
                    val analysis = reader?.surface
                    if (preview == null || analysis == null) {
                        finishError("unavailable")
                        return
                    }
                    try {
                        opened.createCaptureSession(listOf(preview, analysis), object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(configured: CameraCaptureSession) {
                                if (finished) {
                                    configured.close()
                                    return
                                }
                                session = configured
                                try {
                                    val request = opened.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                                        addTarget(preview)
                                        addTarget(analysis)
                                        set(
                                            CaptureRequest.CONTROL_AF_MODE,
                                            CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE,
                                        )
                                    }
                                    configured.setRepeatingRequest(request.build(), null, main)
                                } catch (_: Exception) {
                                    finishError("error")
                                }
                            }

                            override fun onConfigureFailed(configured: CameraCaptureSession) {
                                finishError("error")
                            }
                        }, main)
                    } catch (_: Exception) {
                        finishError("error")
                    }
                }

                override fun onDisconnected(disconnected: CameraDevice) {
                    finishError("unavailable")
                }

                override fun onError(errorDevice: CameraDevice, code: Int) {
                    finishError("error")
                }
            }, main)
        } catch (_: SecurityException) {
            finishError("denied")
        } catch (_: CameraAccessException) {
            finishError("unavailable")
        } catch (_: Exception) {
            finishError("error")
        }
    }

    private fun analyze(available: ImageReader) {
        if (finished) return
        val image = try {
            available.acquireLatestImage()
        } catch (_: Exception) {
            null
        } ?: return
        try {
            val width = image.width
            val height = image.height
            if (width <= 0 || height <= 0 || width.toLong() * height > PairingQrFrame.MAX_FRAME_BYTES) return
            val plane = image.planes[0]
            if (plane.pixelStride != 1) return
            val buffer = plane.buffer
            val rowStride = plane.rowStride
            if (rowStride < width) return
            val luma = ByteArray(width * height)
            if (rowStride == width) {
                if (buffer.remaining() < luma.size) return
                buffer.rewind()
                buffer.get(luma, 0, luma.size)
            } else {
                val row = ByteArray(rowStride)
                buffer.rewind()
                for (y in 0 until height) {
                    val position = y * rowStride
                    if (position < 0 || position + rowStride > buffer.limit()) return
                    buffer.position(position)
                    buffer.get(row, 0, rowStride)
                    System.arraycopy(row, 0, luma, y * width, width)
                }
            }
            when (val scanned = PairingQrFrame.scan(luma, width, height)) {
                is ByteArray -> main.post { finishWith(scanned) }
                is String -> main.post { finishError("invalid") }
            }
        } catch (_: Exception) {
            // A transient buffer or camera error does not approve anything; keep scanning.
        } finally {
            try {
                image.close()
            } catch (_: Exception) {}
        }
    }

    private fun finishWith(bytes: ByteArray) {
        if (finished) return
        finished = true
        closeCamera()
        setResult(RESULT_OK, Intent().putExtra(EXTRA_BYTES, bytes))
        finish()
    }

    private fun finishError(code: String) {
        if (finished) return
        finished = true
        closeCamera()
        setResult(RESULT_OK, Intent().putExtra(EXTRA_ERROR, code))
        finish()
    }

    private fun closeCamera() {
        try {
            session?.close()
        } catch (_: Exception) {}
        session = null
        try {
            camera?.close()
        } catch (_: Exception) {}
        camera = null
        try {
            reader?.close()
        } catch (_: Exception) {}
        reader = null
        try {
            previewSurface?.release()
        } catch (_: Exception) {}
        previewSurface = null
        worker = null
        val thread = workerThread
        workerThread = null
        try {
            thread?.quitSafely()
        } catch (_: Exception) {}
    }
}
