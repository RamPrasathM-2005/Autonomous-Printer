package com.autonomous.printer.frontend

import android.app.Activity
import android.content.Intent
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val scanRequest = 6170
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "achuppori/document_scanner")
            .setMethodCallHandler { call, result ->
                when {
                    call.method != "scan" -> result.notImplemented()
                    pending != null -> result.error("busy", "A scan is already open.", null)
                    else -> startScan(result)
                }
            }
    }

    private fun startScan(result: MethodChannel.Result) {
        pending = result
        val options = GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setPageLimit(12)
            .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_PDF)
            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_BASE)
            .build()
        GmsDocumentScanning.getClient(options).getStartScanIntent(this)
            .addOnSuccessListener { sender ->
                if (pending !== result) return@addOnSuccessListener
                try {
                    startIntentSenderForResult(sender, scanRequest, null, 0, 0, 0)
                } catch (e: android.content.IntentSender.SendIntentException) {
                    failScan()
                }
            }
            .addOnFailureListener { failScan() }
    }

    private class ScanTooLarge : Exception()

    private fun failScan() {
        pending?.error("scan_failed", "The document scanner is unavailable.", null)
        pending = null
    }

    @Deprecated("FlutterActivity forwards activity results to plugins")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != scanRequest) return
        val result = pending ?: return
        if (resultCode == Activity.RESULT_CANCELED) {
            pending = null
            result.success(null)
            return
        }
        val pdf = GmsDocumentScanningResult.fromActivityResultIntent(data)?.pdf
        if (resultCode != Activity.RESULT_OK || pdf == null) {
            failScan()
            return
        }
        Thread {
            try {
                val bytes = contentResolver.openInputStream(pdf.uri)!!.use { input ->
                    val buffer = ByteArray(8192)
                    val output = java.io.ByteArrayOutputStream()
                    while (true) {
                        val count = input.read(buffer)
                        if (count == -1) break
                        if (output.size() + count > 15 * 1024 * 1024) throw ScanTooLarge()
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                require(bytes.isNotEmpty() && pdf.pageCount in 1..12)
                runOnUiThread {
                    if (pending === result) {
                        pending = null
                        result.success(mapOf("bytes" to bytes, "pages" to pdf.pageCount))
                    }
                }
            } catch (_: ScanTooLarge) {
                runOnUiThread {
                    if (pending === result) {
                        pending = null
                        result.error("scan_size", "Scan exceeds 15 MB.", null)
                    }
                }
            } catch (e: Exception) {
                runOnUiThread { if (pending === result) failScan() }
            }
        }.start()
    }
}
