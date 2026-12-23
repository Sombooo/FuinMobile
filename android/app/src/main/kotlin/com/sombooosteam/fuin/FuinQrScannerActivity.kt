package com.sombooosteam.fuin

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 100% offline CameraX + ZXing QR Scanner Activity with FLAG_SECURE screen protection
 * and Fuin Warm Dark HUD. No Google Play Services or MLKit telemetry is used.
 */
class FuinQrScannerActivity : AppCompatActivity() {

    companion object {
        const val EXTRA_QR_DATA = "qr_data"
        const val EXTRA_TITLE = "scanner_title"
        const val EXTRA_HINT = "scanner_hint"
        private const val REQ_CAMERA = 4102
    }

    private lateinit var previewView: PreviewView
    private lateinit var statusLabel: TextView
    private lateinit var analysisExecutor: ExecutorService
    private val handled = AtomicBoolean(false)

    private val qrReader = QRCodeReader()
    private val decodeHints = mapOf(
        DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
        DecodeHintType.TRY_HARDER to java.lang.Boolean.TRUE,
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            window.setHideOverlayWindows(true)
        }

        analysisExecutor = Executors.newSingleThreadExecutor()

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.parseColor("#1A1816"))
        }

        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        }
        root.addView(previewView)

        val density = resources.displayMetrics.density
        val frameSize = (240 * density).toInt()
        val viewfinder = View(this).apply {
            layoutParams = FrameLayout.LayoutParams(frameSize, frameSize, Gravity.CENTER)
            background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke((2.5f * density).toInt(), Color.parseColor("#5A9A6E"))
                cornerRadius = 16 * density
            }
        }
        root.addView(viewfinder)

        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#CC1A1816"))
            val hPad = (16 * density).toInt()
            val vPad = (14 * density).toInt()
            setPadding(hPad, vPad + statusBarHeight(), hPad, vPad)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            )
        }

        val titleView = TextView(this).apply {
            text = intent.getStringExtra(EXTRA_TITLE) ?: "QR Kod Tara"
            setTextColor(Color.parseColor("#E8E2D8"))
            textSize = 16f
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }

        val closeBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setColorFilter(Color.parseColor("#E8E2D8"))
            setBackgroundColor(Color.TRANSPARENT)
            contentDescription = "Close"
            setOnClickListener {
                setResult(Activity.RESULT_CANCELED)
                finish()
            }
        }
        topBar.addView(titleView)
        topBar.addView(closeBtn)
        root.addView(topBar)

        statusLabel = TextView(this).apply {
            text = intent.getStringExtra(EXTRA_HINT)
                ?: "Masaüstündeki Fuin QR kodunu çerçeveye hizalayın"
            setTextColor(Color.parseColor("#E8E2D8"))
            setBackgroundColor(Color.parseColor("#CC222019"))
            textSize = 13f
            gravity = Gravity.CENTER
            val hPad = (16 * density).toInt()
            val vPad = (12 * density).toInt()
            setPadding(hPad, vPad, hPad, vPad + (24 * density).toInt())
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
        }
        root.addView(statusLabel)

        setContentView(root)

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            startCamera()
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.CAMERA),
                REQ_CAMERA,
            )
        }
    }

    private fun statusBarHeight(): Int {
        val resId = resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (resId > 0) resources.getDimensionPixelSize(resId) else 0
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CAMERA) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                startCamera()
            } else {
                setResult(Activity.RESULT_CANCELED)
                finish()
            }
        }
    }

    private fun startCamera() {
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener(
            {
                try {
                    val cameraProvider = providerFuture.get()
                    val preview = Preview.Builder().build().also {
                        it.surfaceProvider = previewView.surfaceProvider
                    }
                    val analysis = ImageAnalysis.Builder()
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build()
                        .also { imageAnalysis ->
                            imageAnalysis.setAnalyzer(analysisExecutor) { proxy ->
                                analyzeImage(proxy)
                            }
                        }
                    cameraProvider.unbindAll()
                    cameraProvider.bindToLifecycle(
                        this,
                        CameraSelector.DEFAULT_BACK_CAMERA,
                        preview,
                        analysis,
                    )
                } catch (_: Exception) {
                    runOnUiThread {
                        statusLabel.text = "Kamera başlatılamadı"
                    }
                }
            },
            ContextCompat.getMainExecutor(this),
        )
    }

    private fun analyzeImage(image: ImageProxy) {
        try {
            if (handled.get()) return
            val yPlane = image.planes.firstOrNull() ?: return
            val buffer = yPlane.buffer
            val data = ByteArray(buffer.remaining())
            buffer.get(data)

            val width = image.width
            val height = image.height
            val source = PlanarYUVLuminanceSource(
                data,
                yPlane.rowStride,
                height,
                0,
                0,
                width,
                height,
                false,
            )
            val bitmap = BinaryBitmap(HybridBinarizer(source))
            val result = qrReader.decode(bitmap, decodeHints)
            val decodedText = result.text?.trim()
            if (!decodedText.isNullOrEmpty() && handled.compareAndSet(false, true)) {
                runOnUiThread {
                    setResult(
                        Activity.RESULT_OK,
                        Intent().putExtra(EXTRA_QR_DATA, decodedText),
                    )
                    finish()
                }
            }
        } catch (_: ReaderException) {
            // Normal on frames without QR code
        } catch (_: Throwable) {
            // Ignore malformed frame
        } finally {
            try {
                qrReader.reset()
            } catch (_: Throwable) {
            }
            image.close()
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        analysisExecutor.shutdownNow()
    }
}
