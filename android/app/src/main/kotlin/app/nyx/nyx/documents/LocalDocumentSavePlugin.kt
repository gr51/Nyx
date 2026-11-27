// 通过 Android 文档选择器保存字节或流式传输私有缓存备份，共享单次占用保护。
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
import java.io.File
import java.io.IOException

class LocalDocumentSavePlugin : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var binding: ActivityPluginBinding? = null
    private var pending: PendingSave? = null
    private var worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        if (worker.isShutdown) {
            worker = Executors.newSingleThreadExecutor()
        }
        channel = MethodChannel(binding.binaryMessenger, "app.nyx/local_documents")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "saveDocument" && call.method != "savePrivateFile" &&
            call.method != "pickBackupFile") {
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
        if (call.method != "saveDocument") {
            startBackup(call, result, activity)
            return
        }
        val name = call.argument<String>("suggestedName")
        val mimeType = call.argument<String>("mimeType")
        val bytes = call.argument<ByteArray>("bytes")
        val allowedExtension = when (mimeType) {
            "application/json" -> name?.endsWith(".json") == true || name?.endsWith(".jsonl") == true
            "text/plain" -> name?.endsWith(".txt") == true
            "text/markdown" -> name?.endsWith(".md") == true
            "image/png" -> name?.endsWith(".png") == true
            "application/octet-stream" -> name?.endsWith(".charx") == true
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

    private fun startBackup(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        val picking = call.method == "pickBackupFile"
        val path = call.argument<String>(if (picking) "destinationPath" else "sourcePath")
        val name = call.argument<String>("suggestedName")
        val file = try {
            checkedCacheFile(path, picking)
        } catch (_: Exception) {
            result.error("failed", "Invalid private backup file", null)
            return
        }
        if (!picking && (name.isNullOrBlank() || name.length > 240 || !name.endsWith(".zip") ||
                name.any { it == '/' || it == '\\' || it.code < 32 } ||
                call.argument<String>("mimeType") != "application/zip")) {
            result.error("failed", "Invalid backup document", null)
            return
        }
        val request = PendingSave(null, result, file, picking)
        pending = request
        val intent = Intent(if (picking) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (picking) "*/*" else "application/zip"
            if (!picking) {
                putExtra(Intent.EXTRA_TITLE, name)
            }
        }
        try {
            activity.startActivityForResult(intent, REQUEST_CODE)
        } catch (_: ActivityNotFoundException) {
            fail(request, "unavailable")
        } catch (_: Exception) {
            fail(request, "failed")
        }
    }

    private fun checkedCacheFile(path: String?, picking: Boolean): File {
        if (path.isNullOrEmpty() || path.length > 4096) {
            throw IOException("Invalid cache path")
        }
        val root = context.cacheDir.canonicalFile
        val supplied = File(path).absoluteFile
        val file = supplied.canonicalFile
        if (!file.path.startsWith(root.path + File.separator) || supplied.path != file.path ||
            file.parentFile?.isDirectory != true || (picking && file.exists()) ||
            (!picking && (!file.isFile || file.length() <= 0 || file.length() > MAX_BACKUP_BYTES))) {
            throw IOException("Invalid cache file")
        }
        return file
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) {
            return false
        }
        val request = pending ?: return true
        if (request.writing) {
            return true
        }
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
            var issue = "failed"
            val saved = try {
                if (request.picking) {
                    val file = checkedCacheFile(request.file?.path, true)
                    if (!file.createNewFile()) {
                        throw IOException("Cache slot is occupied")
                    }
                    request.created = true
                    val input = context.contentResolver.openInputStream(uri)
                        ?: throw IOException("Document is not readable")
                    input.use { source ->
                        file.outputStream().use { destination ->
                            copyBounded(source, destination)
                        }
                    }
                } else {
                    val sourceFile = request.file?.let { checkedCacheFile(it.path, false) }
                    val output = context.contentResolver.openOutputStream(uri, "wt")
                        ?: throw IOException("Document is not writable")
                    output.use { destination ->
                        if (sourceFile != null) {
                            sourceFile.inputStream().use { source -> copyBounded(source, destination) }
                        } else {
                            destination.write(request.bytes ?: throw IOException("Missing document"))
                        }
                        destination.flush()
                    }
                }
                true
            } catch (_: BackupTooLarge) {
                issue = "too_large"
                false
            } catch (_: Exception) {
                false
            }
            if (!saved && request.created) {
                request.file?.delete()
            }
            main.post {
                if (pending === request) {
                    request.writing = false
                    if (request.abandoned) {
                        pending = null
                        if (request.created) {
                            request.file?.delete()
                        }
                    } else if (saved) {
                        pending = null
                        request.result.success(if (request.picking) "picked" else "saved")
                    } else {
                        fail(request, issue)
                    }
                } else if (request.created) {
                    request.file?.delete()
                }
            }
        }
        return true
    }

    private fun fail(request: PendingSave, code: String) {
        if (pending !== request || request.abandoned) {
            return
        }
        // An active worker retains the slot until its IO has stopped.
        if (request.writing) {
            request.abandoned = true
        } else {
            pending = null
        }
        request.result.error(code, "Document could not be saved", null)
    }

    private fun copyBounded(source: java.io.InputStream, destination: java.io.OutputStream) {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val count = source.read(buffer)
            if (count < 0) {
                break
            }
            total += count
            if (total > MAX_BACKUP_BYTES) {
                throw BackupTooLarge()
            }
            destination.write(buffer, 0, count)
        }
        if (total == 0L) {
            throw IOException("Empty backup")
        }
        destination.flush()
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

    private class PendingSave(val bytes: ByteArray?, val result: MethodChannel.Result,
                              val file: File? = null, val picking: Boolean = false) {
        var writing = false
        var created = false
        var abandoned = false
    }

    private class BackupTooLarge : IOException()

    private companion object {
        const val REQUEST_CODE = 0x4e59
        const val MAX_BYTES = 8 * 1024 * 1024
        const val MAX_BACKUP_BYTES = 1024L * 1024 * 1024
    }
}
