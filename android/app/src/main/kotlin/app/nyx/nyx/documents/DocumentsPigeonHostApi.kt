// 将 Pigeon 文档请求和作用域接入既有 SAF 流程，并把终态转换为受限类型化结果。
package app.nyx.nyx.documents

import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal class DocumentsPigeonHostApi(
    private val dispatch: (MethodCall, MethodChannel.Result) -> Unit,
) : NyxLocalDocumentsHostApi {
    private val operationIds = mutableSetOf<String>()
    private var attached = true

    fun detach() {
        attached = false
        operationIds.clear()
    }

    override fun saveDocument(
        request: LocalDocumentSaveRequest,
        callback: (Result<LocalDocumentSaveOutcome>) -> Unit,
    ) {
        if (!attached) {
            callback(Result.failure(LocalDocumentsPigeonError(
                "unavailable", "Document operations are unavailable",
            )))
            return
        }
        val result = DocumentsPigeonReply<LocalDocumentSaveOutcome>(callback, { value ->
            when (value) {
                "saved" -> LocalDocumentSaveOutcome.SAVED
                "cancelled" -> LocalDocumentSaveOutcome.CANCELLED
                else -> throw LocalDocumentsPigeonError("failed", "Document operation failed")
            }
        })
        try {
            dispatch(MethodCall("saveDocument", saveArguments(request)), result)
        } catch (_: Exception) {
            result.error("failed", null, null)
        }
    }

    override fun pickDocument(
        scope: LocalDocumentRequestScope,
        request: LocalDocumentPickRequest,
        callback: (Result<LocalDocumentTransferResult>) -> Unit,
    ) = transfer(scope, "pickDocument", mapOf(
        "mimeTypes" to request.mimeTypes,
        "maxBytes" to request.maxBytes,
    ), callback, pickingDocument = true)

    override fun exportDocument(
        scope: LocalDocumentRequestScope,
        request: LocalDocumentSaveRequest,
        callback: (Result<LocalDocumentTransferResult>) -> Unit,
    ) = transfer(scope, "saveDocument", saveArguments(request), callback)

    override fun exportPrivateDocument(
        scope: LocalDocumentRequestScope,
        request: LocalDocumentPrivateExportRequest,
        callback: (Result<LocalDocumentTransferResult>) -> Unit,
    ) = transfer(scope, "savePrivateFile", mapOf(
        "sourcePath" to request.sourcePath,
        "suggestedName" to request.suggestedName,
        "mimeType" to request.mimeType,
    ), callback)

    override fun importBackup(
        scope: LocalDocumentRequestScope,
        request: LocalDocumentBackupImportRequest,
        callback: (Result<LocalDocumentTransferResult>) -> Unit,
    ) = transfer(scope, "pickBackupFile", mapOf(
        "destinationPath" to request.destinationPath,
    ), callback)

    private fun transfer(
        scope: LocalDocumentRequestScope,
        method: String,
        arguments: Map<String, Any?>,
        callback: (Result<LocalDocumentTransferResult>) -> Unit,
        pickingDocument: Boolean = false,
    ) {
        var reserved = false
        val result = DocumentsPigeonTransferReply(scope, pickingDocument, callback) {
            if (reserved) operationIds.remove(scope.operationId)
        }
        if (!attached) {
            result.error("unavailable", null, mapOf("interrupted" to true))
            return
        }
        val applicationScope = scope.sessionId == null && scope.epoch == null &&
            scope.generation == null
        val sessionScope = !scope.sessionId.isNullOrBlank() && scope.epoch != null &&
            scope.generation != null && scope.epoch >= 0 && scope.generation >= 0
        if (scope.operationId.isBlank() || (!applicationScope && !sessionScope) ||
            operationIds.contains(scope.operationId)) {
            result.error("invalid_input", null, null)
            return
        }
        // 同一结果适配器随 PendingSave 跨越选择器、后台 IO 与恢复标记收尾。
        operationIds.add(scope.operationId)
        reserved = true
        try {
            dispatch(MethodCall(method, arguments), result)
        } catch (_: Exception) {
            result.error("failed", null, null)
        }
    }

    private fun saveArguments(request: LocalDocumentSaveRequest): Map<String, Any?> = mapOf(
        "suggestedName" to request.suggestedName,
        "mimeType" to request.mimeType,
        "bytes" to request.bytes,
    )
}

internal class DocumentsPigeonTransferReply(
    val scope: LocalDocumentRequestScope,
    private val pickingDocument: Boolean,
    private val callback: (Result<LocalDocumentTransferResult>) -> Unit,
    private val onComplete: () -> Unit,
) : MethodChannel.Result {
    private var completed = false

    override fun success(result: Any?) {
        if (completed) return
        if (pickingDocument && result == "picked") {
            complete(failed(LocalDocumentFailureCode.FAILED))
            return
        }
        val response = when {
            result == "cancelled" -> LocalDocumentTransferResult(
                scope, LocalDocumentTransferOutcome.CANCELLED,
            )
            pickingDocument && result is Map<*, *> -> {
                val name = result["name"] as? String
                val bytes = result["bytes"] as? ByteArray
                if (name == null || bytes == null) failed(LocalDocumentFailureCode.FAILED)
                else LocalDocumentTransferResult(
                    scope, LocalDocumentTransferOutcome.COMPLETED,
                    file = LocalDocumentPickedFile(name, bytes),
                )
            }
            !pickingDocument && (result == "saved" || result == "picked") ->
                LocalDocumentTransferResult(scope, LocalDocumentTransferOutcome.COMPLETED)
            else -> failed(LocalDocumentFailureCode.FAILED)
        }
        complete(response)
    }

    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
        if (completed) return
        val details = errorDetails as? Map<*, *>
        complete(failed(
            when (errorCode) {
                "unavailable" -> LocalDocumentFailureCode.UNAVAILABLE
                "busy" -> LocalDocumentFailureCode.BUSY
                "invalid_input" -> LocalDocumentFailureCode.INVALID_INPUT
                "too_large" -> LocalDocumentFailureCode.TOO_LARGE
                else -> LocalDocumentFailureCode.FAILED
            },
            interrupted = details?.get("interrupted") == true,
            recovery = if (details?.get("recovery") == "review_destination")
                LocalDocumentRecoveryAction.REVIEW_DESTINATION else null,
        ))
    }

    override fun notImplemented() = error("unavailable", null, null)

    private fun failed(
        code: LocalDocumentFailureCode,
        interrupted: Boolean = false,
        recovery: LocalDocumentRecoveryAction? = null,
    ) = LocalDocumentTransferResult(
        scope, LocalDocumentTransferOutcome.FAILED,
        failure = LocalDocumentFailure(code, interrupted, recovery),
    )

    private fun complete(result: LocalDocumentTransferResult) {
        if (completed) return
        completed = true
        onComplete()
        callback(Result.success(result))
    }
}

private class DocumentsPigeonReply<T>(
    private val callback: (Result<T>) -> Unit,
    private val convert: (Any?) -> T,
) : MethodChannel.Result {
    private var completed = false

    override fun success(result: Any?) {
        if (completed) return
        val response = try {
            Result.success(convert(result))
        } catch (_: Exception) {
            Result.failure(LocalDocumentsPigeonError("failed", "Document operation failed"))
        }
        complete(response)
    }

    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
        if (completed) return
        val details = errorDetails as? Map<*, *>
        val safeDetails = mutableMapOf<String, Any>(
            "interrupted" to (details?.get("interrupted") == true),
        )
        if (details?.get("recovery") == "review_destination") {
            safeDetails["recovery"] = "review_destination"
        }
        complete(Result.failure(LocalDocumentsPigeonError(
            when (errorCode) {
                "unavailable", "busy" -> errorCode
                else -> "failed"
            },
            "Document operation failed",
            safeDetails,
        )))
    }

    override fun notImplemented() = error("unavailable", null, null)

    private fun complete(result: Result<T>) {
        if (completed) return
        completed = true
        callback(result)
    }
}
