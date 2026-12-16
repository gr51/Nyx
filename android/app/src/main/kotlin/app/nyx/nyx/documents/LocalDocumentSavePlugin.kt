// 通过 Android 本地文档选择器限量读写文档，导出中断后提示核对目标并保护已有文件。
package app.nyx.nyx.documents

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import app.nyx.nyx.webview.NyxWebSystemUi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger

class LocalDocumentSavePlugin : FlutterPlugin, ActivityAware,
    PluginRegistry.ActivityResultListener {
    private var documentsApi: DocumentsPigeonHostApi? = null
    private lateinit var context: Context
    private lateinit var recovery: LocalDocumentExportRecovery
    private var binding: ActivityPluginBinding? = null
    private var pending: PendingSave? = null
    @Volatile private var engineAttached = false
    private var worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        recovery = LocalDocumentExportRecovery(context)
        engineAttached = true
        if (worker.isShutdown) worker = Executors.newSingleThreadExecutor()
        documentsApi = DocumentsPigeonHostApi(::dispatchOperation).also {
            NyxLocalDocumentsHostApi.setUp(binding.binaryMessenger, it)
        }
    }

    private fun dispatchOperation(call: MethodCall, result: MethodChannel.Result) {
        if (!engineAttached) {
            result.error("unavailable", "Document operations are unavailable", mapOf("interrupted" to false))
            return
        }
        if (call.method != "saveDocument" && call.method != "savePrivateFile" &&
            call.method != "pickBackupFile" && call.method != "pickDocument") {
            result.notImplemented()
            return
        }
        if (pending != null) {
            result.error("busy", "A document operation is already in progress", mapOf("interrupted" to false))
            return
        }
        val activity = binding?.activity
        if (activity == null) {
            result.error("unavailable", "Document operations are unavailable", mapOf("interrupted" to false))
            return
        }
        if (call.method == "pickDocument") {
            startDocumentPick(call, result, activity)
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
            "application/json" -> name?.endsWith(".json") == true ||
                name?.endsWith(".jsonl") == true || name?.endsWith(".nyxcard") == true
            "text/plain" -> name?.endsWith(".txt") == true
            "text/markdown" -> name?.endsWith(".md") == true
            "image/png" -> name?.endsWith(".png") == true
            "application/octet-stream" -> name?.endsWith(".charx") == true
            "application/zip" -> name?.endsWith(".nyxcard") == true
            else -> false
        }
        if (!validName(name) || !allowedExtension ||
            bytes == null || bytes.isEmpty()) {
            result.error("invalid_input", "Invalid document", mapOf("interrupted" to false))
            return
        }
        val request = PendingSave(bytes, result, scope = (result as? DocumentsPigeonTransferReply)?.scope)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, name)
        }
        launchPicker(request, activity, intent)
    }

    private fun startDocumentPick(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        val arguments = call.arguments as? Map<*, *>
        val scope = (result as? DocumentsPigeonTransferReply)?.scope
        val rawLimit = arguments?.get("maxBytes")
        val limit = when (rawLimit) {
            null -> null
            is Int -> rawLimit.toLong()
            is Long -> rawLimit
            else -> -1L
        }
        val rawTypes = arguments?.get("mimeTypes") as? List<*>
        if ((limit != null && limit <= 0) || rawTypes.isNullOrEmpty() ||
            rawTypes.any { it !is String || it !in PICK_MIME_TYPES }) {
            result.error("invalid_input", "Invalid document limits or MIME types", mapOf("interrupted" to false))
            return
        }
        val types = rawTypes.filterIsInstance<String>().distinct()
        val request = PendingSave(null, result, documentPicking = true, documentLimit = limit, scope = scope)
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            type = if (types.size == 1) types.single() else "*/*"
            if (types.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
        }
        launchPicker(request, activity, intent)
    }

    private fun readDocument(resolver: ContentResolver, uri: Uri, request: PendingSave): Map<String, Any> {
        request.checkActive()
        var name: String? = null
        val projection = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        runCatching {
            resolver.query(uri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIndex >= 0 && !cursor.isNull(nameIndex)) name = cursor.getString(nameIndex)
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex) &&
                        cursor.getLong(sizeIndex) > minOf(request.documentLimit ?: Int.MAX_VALUE.toLong(),
                            Int.MAX_VALUE.toLong())) throw BackupTooLarge()
                }
            }
        }.onFailure { error ->
            if (error is BackupTooLarge) throw error
        }
        if (name.isNullOrBlank()) {
            name = uri.lastPathSegment?.substringAfterLast('/')?.substringAfterLast(':')
        }
        val documentName = name
        if (documentName == null || !validName(documentName)) throw IOException("Invalid document name")
        request.checkActive()
        val input = resolver.openInputStream(uri) ?: throw IOException("Document is not readable")
        request.track(input)
        val bytes = try {
            ByteArrayOutputStream().use { output ->
                input.use { source ->
                    // ByteArray/通道容量是平台约束；不按提供方元数据预分配内存。
                    copyBounded(source, output, request,
                        minOf(request.documentLimit ?: Int.MAX_VALUE.toLong(), Int.MAX_VALUE.toLong()),
                        allowEmpty = true)
                }
                output.toByteArray()
            }
        } finally {
            request.clearTracked(input)
        }
        return mapOf("name" to documentName, "bytes" to bytes)
    }

    private fun startBackup(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        val picking = call.method == "pickBackupFile"
        val arguments = call.arguments as? Map<*, *>
        val scope = (result as? DocumentsPigeonTransferReply)?.scope
        val path = arguments?.get(if (picking) "destinationPath" else "sourcePath") as? String
        val name = arguments?.get("suggestedName") as? String
        val mimeType = arguments?.get("mimeType") as? String
        val limit = if (picking) MAX_BACKUP_BYTES else when {
            validName(name) && mimeType == "application/zip" &&
                name?.endsWith(".zip") == true -> MAX_BACKUP_BYTES
            validName(name) && mimeType == "application/json" &&
                name?.endsWith(".json") == true -> MAX_PRIVATE_JSON_BYTES
            else -> {
                result.error("invalid_input", "Invalid private document", mapOf("interrupted" to false))
                return
            }
        }
        val file = try {
            checkedCacheFile(path, picking, limit)
        } catch (_: BackupTooLarge) {
            result.error("too_large", "Backup exceeds the size limit", mapOf("interrupted" to false))
            return
        } catch (_: Exception) {
            result.error("failed", "Invalid private backup file", mapOf("interrupted" to false))
            return
        }
        val request = PendingSave(null, result, file, picking, fileLimit = limit, scope = scope)
        val intent = Intent(if (picking) Intent.ACTION_GET_CONTENT else Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            type = if (picking) "*/*" else mimeType
            if (!picking) putExtra(Intent.EXTRA_TITLE, name)
        }
        launchPicker(request, activity, intent)
    }

    private fun launchPicker(request: PendingSave, activity: Activity, intent: Intent) {
        pending = request
        if (!request.exporting) {
            openPicker(request, activity, intent)
            return
        }
        request.preparing = true
        request.recovery.prepare(request.operationId) { status ->
            request.preparing = false
            request.markerReady = status == DocumentExportStart.READY
            if (request.abandoned) {
                fail(request, request.failureCode ?: "unavailable")
            } else if (status != DocumentExportStart.READY) {
                request.reviewPreviousExport = status == DocumentExportStart.RECOVERY_REQUIRED
                fail(request, when (status) {
                    DocumentExportStart.BUSY -> "busy"
                    DocumentExportStart.RECOVERY_REQUIRED, DocumentExportStart.FAILED -> "failed"
                    DocumentExportStart.READY -> "failed"
                })
            } else {
                val host = binding?.activity
                if (host == null) {
                    request.waitingIntent = intent
                } else {
                    openPicker(request, host, intent)
                }
            }
        }
    }

    private fun openPicker(request: PendingSave, activity: Activity, intent: Intent) {
        if (pending !== request || request.abandoned) return
        try {
            request.endSystemUi = NyxWebSystemUi.begin(activity)
            activity.startActivityForResult(intent, request.requestCode)
            request.pickerLaunched = true
        } catch (_: ActivityNotFoundException) {
            fail(request, "unavailable")
        } catch (_: Exception) {
            fail(request, "failed")
        }
    }

    private fun checkedCacheFile(path: String?, picking: Boolean,
                                 limit: Long = MAX_BACKUP_BYTES): File {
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
        if (!picking && file.length() > limit) throw BackupTooLarge()
        return file
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val request = pending ?: return false
        if (requestCode != request.requestCode) return false
        if (request.writing || request.preparing || request.finishing) return true
        val uri = data?.data
        request.destinationSelected = request.exporting && uri != null
        if (resultCode == Activity.RESULT_CANCELED && !request.destinationSelected) {
            finish(request, if (request.scope != null) "cancelled" else "cancelled")
            return true
        }
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            fail(request, "failed")
            return true
        }
        request.writing = true
        // 捕获本次引擎的依赖，解绑后仍由同一 worker 关闭流并完成清理。
        val resolver = context.contentResolver
        try {
            worker.execute {
                var issue = "failed"
                var document: Map<String, Any>? = null
                val saved = try {
                    request.checkActive()
                    if (request.documentPicking) {
                        document = readDocument(resolver, uri, request)
                    } else if (request.picking) {
                        val file = checkedCacheFile(request.file?.path, true)
                        if (!file.createNewFile()) throw IOException("Cache slot is occupied")
                        request.created = true
                        val input = resolver.openInputStream(uri)
                            ?: throw IOException("Document is not readable")
                        request.track(input)
                        try {
                            input.use { source ->
                                file.outputStream().use { destination ->
                                    copyBounded(source, destination, request, MAX_BACKUP_BYTES)
                                }
                            }
                        } finally {
                            request.clearTracked(input)
                        }
                    } else {
                        val sourceFile = request.file?.let {
                            checkedCacheFile(it.path, false, request.fileLimit)
                        }
                        // 在打开可能截断目标的输出流之前先取得源句柄。
                        val input = sourceFile?.inputStream() ?: request.bytes?.inputStream()
                            ?: throw IOException("Missing document")
                        request.track(input)
                        try {
                            input.use { source ->
                                request.checkActive()
                                val signal = CancellationSignal()
                                request.outputCancellation = signal
                                val descriptor = resolver.openFileDescriptor(uri, "wt", signal)
                                    ?: throw IOException("Document is not writable")
                                request.track(descriptor)
                                try {
                                    val output = java.io.FileOutputStream(descriptor.fileDescriptor)
                                    request.track(output)
                                    try {
                                        copyBounded(
                                            source,
                                            output,
                                            request,
                                            if (sourceFile != null) request.fileLimit else (request.bytes?.size?.toLong() ?: Long.MAX_VALUE),
                                        )
                                        request.checkActive()
                                    } finally {
                                        request.clearTracked(output)
                                        output.close()
                                    }
                                    descriptor.checkError()
                                } finally {
                                    request.clearTracked(descriptor)
                                    descriptor.close()
                                }
                            }
                        } finally {
                            request.clearTracked(input)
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
                if (!saved || request.abandoned) deleteCreatedCache(request)
                main.post {
                    request.writing = false
                    if (pending === request) {
                        if (request.abandoned) {
                            // 主线程可能在 worker 最后一次检查之后才收到解绑。
                            deleteCreatedCache(request)
                            fail(request, request.failureCode ?: "unavailable")
                        } else if (saved) {
                            finish(request, document ?: if (request.picking) "picked" else "saved")
                        } else {
                            fail(request, issue)
                        }
                    } else {
                        deleteCreatedCache(request)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            request.writing = false
            fail(request, "unavailable")
        }
        return true
    }

    private fun deleteCreatedCache(request: PendingSave) {
        if (!request.created || request.exporting) return
        try {
            if (request.file?.delete() == true) request.created = false
        } catch (_: Exception) {
            // 只尝试清理 createNewFile 成功的私有 staging；仓储仍持有其工作区。
        }
    }

    private fun fail(request: PendingSave, code: String) {
        if (pending !== request || request.finishing) return
        if (request.failureCode == null) request.failureCode = code
        if (request.preparing || request.writing) {
            // 先停止 IO，再返回错误，避免 Dart 清理仍被 worker 使用的备份源。
            request.abandoned = true
            return
        }
        finish(request, errorCode = request.failureCode)
    }

    private fun finish(request: PendingSave, value: Any? = null, errorCode: String? = null) {
        if (pending !== request || request.finishing) return
        request.finishing = true
        val reviewDestination = request.reviewPreviousExport ||
            (errorCode != null && request.exporting &&
                (request.destinationSelected || request.pickerLaunched))
        val deliver: (Boolean) -> Unit = { markerCommitted ->
            if (pending === request) pending = null
            request.endSystemUi?.invoke()
            request.endSystemUi = null
            val result = request.takeResult()
            val pigeonReply = result as? DocumentsPigeonTransferReply
            val finalErrorCode = errorCode ?: if (markerCommitted) null else "failed"
            val needsInspection = reviewDestination || !markerCommitted
            if (finalErrorCode == null) {
                // 原样交回终态，由回复适配器区分保存、选择和取消。
                result?.success(value)
            } else if (pigeonReply != null) {
                pigeonReply.error(finalErrorCode, null, mapOf(
                    "interrupted" to request.interrupted,
                    "recovery" to if (needsInspection) "review_destination" else "none",
                ))
            } else {
                val details = mutableMapOf<String, Any>("interrupted" to request.interrupted)
                if (needsInspection) details["recovery"] = "review_destination"
                result?.error(finalErrorCode, if (needsInspection) {
                    "Review the selected destination, remove only a confirmed incomplete export, and retry"
                } else {
                    "Document operation failed"
                }, details)
            }
        }
        if (request.markerReady) {
            request.recovery.finish(request.operationId, reviewDestination, deliver)
        } else {
            deliver(true)
        }
    }

    private fun copyBounded(source: java.io.InputStream, destination: java.io.OutputStream,
                            request: PendingSave, limit: Long, allowEmpty: Boolean = false) {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            request.checkActive()
            val count = source.read(buffer)
            if (count < 0) break
            total += count
            if (total > limit) throw BackupTooLarge()
            request.checkActive()
            destination.write(buffer, 0, count)
        }
        if (total == 0L && !allowEmpty) throw IOException("Empty backup")
        request.checkActive()
        destination.flush()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        detachActivity()
        this.binding = binding
        binding.addActivityResultListener(this)
        recovery.attach(binding.activity)
        val request = pending
        val intent = request?.waitingIntent
        if (request != null && intent != null && !request.abandoned) {
            request.waitingIntent = null
            openPicker(request, binding.activity, intent)
        }
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        // 旋转重建保留请求，新的 Activity 接回同一个选择器结果。
        detachActivity()
    }

    override fun onDetachedFromActivity() {
        interruptPending()
        detachActivity()
    }

    private fun interruptPending() {
        pending?.let { request ->
            if (!request.finishing) {
                request.interrupted = true
                request.abandoned = true
                request.closeActiveStreams()
                request.outputCancellation?.cancel()
                fail(request, "unavailable")
            }
        }
    }

    private fun detachActivity() {
        binding?.let {
            recovery.detach(it.activity)
            it.removeActivityResultListener(this)
        }
        binding = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        engineAttached = false
        interruptPending()
        detachActivity()
        documentsApi?.detach()
        documentsApi = null
        NyxLocalDocumentsHostApi.setUp(binding.binaryMessenger, null)
        worker.shutdown()
    }

    private inner class PendingSave(val bytes: ByteArray?, private var result: MethodChannel.Result?,
                                    val file: File? = null, val picking: Boolean = false,
                                    val documentPicking: Boolean = false,
                                    val documentLimit: Long? = null,
                                    val fileLimit: Long = MAX_BACKUP_BYTES,
                                    val scope: LocalDocumentRequestScope? =
                                        (result as? DocumentsPigeonTransferReply)?.scope) {
        val requestCode = nextRequestCode.getAndUpdate { if (it >= 0x7fff) 0x4e59 else it + 1 }
        val exporting = !picking && !documentPicking
        val operationId = scope?.operationId ?: UUID.randomUUID().toString()
        val recovery = this@LocalDocumentSavePlugin.recovery
        var preparing = false
        var markerReady = false
        var pickerLaunched = false
        var endSystemUi: (() -> Unit)? = null
        var waitingIntent: Intent? = null
        var writing = false
        var finishing = false
        var created = false
        var destinationSelected = false
        var outputCancellation: CancellationSignal? = null
        var reviewPreviousExport = false
        var failureCode: String? = null
        var interrupted = false
        private val activeStreams = mutableSetOf<Closeable>()
        @Volatile var abandoned = false

        @Synchronized fun track(stream: Closeable) {
            if (abandoned || !engineAttached) {
                stream.close()
                throw IOException("Document operation ended")
            }
            activeStreams.add(stream)
        }

        @Synchronized fun clearTracked(stream: Closeable) {
            activeStreams.remove(stream)
        }

        @Synchronized fun closeActiveStreams() {
            activeStreams.toList().forEach { stream ->
                try {
                    stream.close()
                } catch (_: Exception) {
                    // Worker завершает тот же поток и отдаёт ошибку обычным путём.
                }
            }
            activeStreams.clear()
        }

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

        val PICK_MIME_TYPES = setOf(
            "application/json", "application/octet-stream", "application/zip",
            "application/x-zip-compressed", "image/png", "image/jpeg", "image/webp", "image/gif"
        )
        val nextRequestCode = AtomicInteger(0x4e59)
        const val MAX_BYTES = 8 * 1024 * 1024
        const val MAX_PRIVATE_JSON_BYTES = 64L * 1024 * 1024
        const val MAX_BACKUP_BYTES = 1024L * 1024 * 1024
    }
}
