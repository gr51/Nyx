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
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger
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
        val arguments = call.arguments as? Map<*, *>
        val name = arguments?.get("suggestedName") as? String
        val mimeType = arguments?.get("mimeType") as? String
        val bytes = arguments?.get("bytes") as? ByteArray
        val allowedExtension = when (mimeType) {
            "application/json" -> name?.endsWith(".json") == true || name?.endsWith(".jsonl") == true
            "text/plain" -> name?.endsWith(".txt") == true
            "text/markdown" -> name?.endsWith(".md") == true
            "image/png" -> name?.endsWith(".png") == true
            "application/octet-stream" -> name?.endsWith(".charx") == true
            else -> false
        }
        if (!validName(name) ||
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
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, name)
        }
        try {
            activity.startActivityForResult(intent, request.requestCode)
        } catch (_: ActivityNotFoundException) {
            fail(request, "unavailable")
        } catch (_: Exception) {
            fail(request, "failed")
        }
    }

    private fun startBackup(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        val picking = call.method == "pickBackupFile"
        val arguments = call.arguments as? Map<*, *>
        val path = arguments?.get(if (picking) "destinationPath" else "sourcePath") as? String
        val name = arguments?.get("suggestedName") as? String
        val file = try {
            checkedCacheFile(path, picking)
        } catch (_: BackupTooLarge) {
            result.error("too_large", "Backup exceeds the size limit", null)
            return
        } catch (_: Exception) {
            result.error("failed", "Invalid private backup file", null)
            return
        }
        if (!picking && (!validName(name) || name?.endsWith(".zip") != true ||
                arguments.get("mimeType") != "application/zip")) {
            result.error("failed", "Invalid backup document", null)
            return
        }
        val request = PendingSave(null, result, file, picking)
        pending = request
        val intent = Intent(if (picking) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            type = if (picking) "*/*" else "application/zip"
            if (!picking) {
                putExtra(Intent.EXTRA_TITLE, name)
            }
        }
        try {
            activity.startActivityForResult(intent, request.requestCode)
        } catch (_: ActivityNotFoundException) {
            fail(request, "unavailable")
        } catch (_: Exception) {
            fail(request, "failed")
        }
    }

    private fun checkedCacheFile(path: String?, picking: Boolean): File {
        if (path.isNullOrEmpty() || path.length > 4096 || !path.startsWith('/') ||
            path.any { invalidCharacter(it) } ||
            path.split('/').drop(1).any { it.isEmpty() || it == "." || it == ".." }) {
            throw IOException("Invalid cache path")
        }
        val root = context.cacheDir.canonicalFile
        val supplied = File(path).absoluteFile
        val file = supplied.canonicalFile
        if (!file.path.startsWith(root.path + File.separator) || supplied.path != file.path ||
            file.parentFile?.isDirectory != true || (picking && file.exists()) ||
            (!picking && (!file.isFile || file.length() <= 0))) {
            throw IOException("Invalid cache file")
        }
        if (!picking && file.length() > MAX_BACKUP_BYTES) throw BackupTooLarge()
        return file
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val request = pending ?: return false
        if (requestCode != request.requestCode) return false
        if (request.writing) {
            return true
        }
        if (resultCode == Activity.RESULT_CANCELED) {
            pending = null
            request.takeResult()?.success("cancelled")
            return true
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            fail(request, "failed")
            return true
        }
        request.writing = true
        // 捕获本次引擎的 resolver；解绑只撤销请求，不让后续重绑改变正在使用的依赖。
        val resolver = context.contentResolver
        try {
            worker.execute {
                var issue = "failed"
                val saved = try {
                    request.checkActive()
                    if (request.picking) {
                        val file = checkedCacheFile(request.file?.path, true)
                        if (!file.createNewFile()) {
                            throw IOException("Cache slot is occupied")
                        }
                        request.created = true
                        val input = resolver.openInputStream(uri)
                            ?: throw IOException("Document is not readable")
                        input.use { source ->
                            file.outputStream().use { destination ->
                                copyBounded(source, destination, request, MAX_BACKUP_BYTES)
                            }
                        }
                    } else {
                        val sourceFile = request.file?.let { checkedCacheFile(it.path, false) }
                        request.checkActive()
                        val output = resolver.openOutputStream(uri, "wt")
                            ?: throw IOException("Document is not writable")
                        output.use { destination ->
                            if (sourceFile != null) {
                                sourceFile.inputStream().use { source ->
                                    copyBounded(source, destination, request, MAX_BACKUP_BYTES)
                                }
                            } else {
                                val bytes = request.bytes ?: throw IOException("Missing document")
                                bytes.inputStream().use { source ->
                                    copyBounded(source, destination, request, MAX_BYTES.toLong())
                                }
                            }
                            destination.flush()
                        }
                    }
                    request.checkActive()
                    true
                } catch (_: BackupTooLarge) {
                    issue = "too_large"
                    false
                } catch (_: Exception) {
                    false
                }
                if (!saved && request.created) {
                    request.file?.delete()
                    request.created = false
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
                            request.takeResult()?.success(if (request.picking) "picked" else "saved")
                        } else {
                            fail(request, issue)
                        }
                    } else if (request.created) {
                        request.file?.delete()
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            request.writing = false
            fail(request, "unavailable")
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
        request.takeResult()?.error(code, "Document operation failed", null)
    }

    private fun copyBounded(source: java.io.InputStream, destination: java.io.OutputStream,
                            request: PendingSave, limit: Long) {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            request.checkActive()
            val count = source.read(buffer)
            if (count < 0) {
                break
            }
            total += count
            if (total > limit) {
                throw BackupTooLarge()
            }
            request.checkActive()
            destination.write(buffer, 0, count)
        }
        if (total == 0L) {
            throw IOException("Empty backup")
        }
        destination.flush()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        detachActivity()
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

    private class PendingSave(val bytes: ByteArray?, private var result: MethodChannel.Result?,
                              val file: File? = null, val picking: Boolean = false) {
        val requestCode = nextRequestCode.getAndUpdate { if (it >= 0x7fff) 0x4e59 else it + 1 }
        var writing = false
        var created = false
        @Volatile var abandoned = false

        fun takeResult(): MethodChannel.Result? = result.also { result = null }

        fun checkActive() {
            if (abandoned) throw IOException("Document operation ended")
        }
    }

    private class BackupTooLarge : IOException()

    private companion object {
        fun invalidCharacter(character: Char) = character.code < 32 ||
            character.code in 127..159 || character in "\\:*?\"<>|"

        fun validName(name: String?) = !name.isNullOrEmpty() && name.length <= 240 &&
            name.trim() == name && !name.endsWith('.') &&
            name.none { it == '/' || invalidCharacter(it) }

        val nextRequestCode = AtomicInteger(0x4e59)
        const val MAX_BYTES = 8 * 1024 * 1024
        const val MAX_BACKUP_BYTES = 1024L * 1024 * 1024
    }
}
