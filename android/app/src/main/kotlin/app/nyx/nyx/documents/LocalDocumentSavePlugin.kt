// 通过 Android 文档创建器保存用户主动导出的内容，不向 Dart 暴露目标路径。
package app.nyx.nyx.documents

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.concurrent.Executors

class LocalDocumentSavePlugin : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var binding: ActivityPluginBinding? = null
    private var pending: PendingSave? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "app.nyx/local_documents")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "saveDocument") {
            result.notImplemented()
            return
        }
        if (pending != null) {
            result.error("busy", "A document save is already in progress", null)
            return
        }
        val activity = binding?.activity
        if (activity == null) {
            result.error("unavailable", "Document saving is unavailable", null)
            return
        }
        val name = call.argument<String>("suggestedName")
        val mimeType = call.argument<String>("mimeType")
        val bytes = call.argument<ByteArray>("bytes")
        val allowedExtension = when (mimeType) {
            "application/json" -> name?.endsWith(".json") == true || name?.endsWith(".jsonl") == true
            "text/plain" -> name?.endsWith(".txt") == true
            "text/markdown" -> name?.endsWith(".md") == true
            else -> false
        }
        if (name.isNullOrBlank() || name.length > 240 ||
            name.any { it == '/' || it == '\\' || it.code < 32 } ||
            !allowedExtension ||
            bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES
        ) {
            result.error("failed", "Invalid document", null)
            return
        }
        val request = PendingSave(bytes, result)
        pending = request
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, name)
        }
        try {
            activity.startActivityForResult(intent, REQUEST_CODE)
        } catch (_: ActivityNotFoundException) {
            fail(request, "unavailable")
        } catch (_: Exception) {
            fail(request, "failed")
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val request = pending ?: return true
        if (request.writing) return true
        if (resultCode == Activity.RESULT_CANCELED) {
            pending = null
            request.result.success("cancelled")
            return true
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            fail(request, "failed")
            return true
        }
        request.writing = true
        worker.execute {
            val saved = try {
                val output = context.contentResolver.openOutputStream(uri, "wt")
                    ?: throw IllegalStateException("Document is not writable")
                output.use {
                    it.write(request.bytes)
                    it.flush()
                }
                true
            } catch (_: Exception) {
                false
            }
            main.post {
                if (pending === request) {
                    if (saved) {
                        pending = null
                        request.result.success("saved")
                    } else {
                        fail(request, "failed")
                    }
                }
            }
        }
        return true
    }

    private fun fail(request: PendingSave, code: String) {
        if (pending !== request) return
        pending = null
        request.result.error(code, "Document could not be saved", null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onDetachedFromActivity() {
        detachActivity()
        pending?.let { fail(it, "unavailable") }
    }

    private fun detachActivity() {
        binding?.removeActivityResultListener(this)
        binding = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity()
        pending?.let { fail(it, "unavailable") }
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private class PendingSave(val bytes: ByteArray, val result: MethodChannel.Result) {
        var writing = false
    }

    private companion object {
        const val REQUEST_CODE = 0x4e59
        const val MAX_BYTES = 8 * 1024 * 1024
    }
}
