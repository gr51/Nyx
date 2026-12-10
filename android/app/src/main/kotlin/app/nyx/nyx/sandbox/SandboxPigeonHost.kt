// 将类型化宿主命令转交兼容面的内部业务分发器，并按实例转发事件。
package app.nyx.nyx.sandbox

import android.os.Handler
import android.os.Looper
import app.nyx.nyx.webview.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.nio.charset.CharacterCodingException

/** 复用兼容面既有 WebView 业务逻辑，不复制或模拟处理器。 */
internal class SandboxPigeonHost(
    private val messenger: BinaryMessenger,
    private val suffix: String,
    private val dispatchCommand: (String, Map<String, Any?>, MethodChannel.Result) -> Unit,
    cacheDirectory: File,
    private val completeScript: (WebHostScriptReplyMessage) -> Boolean,
    private val cancelScript: (WebHostScriptCancellationRequest) -> Boolean,
) : NyxWebHostControlApi, NyxSandboxInitialDataApi {
    private val initialData = SandboxInitialDataStore(cacheDirectory)
    private val main = Handler(Looper.getMainLooper())
    private var sink: PigeonEventSink<WebHostEventMessage>? = null
    private val deliveredRequests = mutableMapOf<String, WebHostScriptCancellationRequest>()
    private val events = EventsStreamHandler.register(messenger, object : EventsStreamHandler() {
        override fun onListen(p0: Any?, sink: PigeonEventSink<WebHostEventMessage>) {
            this@SandboxPigeonHost.sink = sink
        }
        override fun onCancel(p0: Any?) {
            runOnMain { clearDeliveredRequests() }
        }
    }, suffix)

    fun register() {
        NyxWebHostControlApi.setUp(messenger, this, suffix)
        NyxSandboxInitialDataApi.setUp(messenger, this, suffix)
    }

    fun unregister() {
        initialData.close()
        NyxWebHostControlApi.setUp(messenger, null, suffix)
        NyxSandboxInitialDataApi.setUp(messenger, null, suffix)
        events.setStreamHandler(null)
        runOnMain { clearDeliveredRequests() }
    }

    override fun begin(scope: WebHostScopeMessage, handle: String, totalBytes: Long,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        dataCommand(scope, callback) { initialData.begin(scope, handle, totalBytes) }

    override fun append(scope: WebHostScopeMessage, handle: String, offset: Long, bytes: ByteArray,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        dataCommand(scope, callback) { initialData.append(scope, handle, offset, bytes) }

    override fun commit(scope: WebHostScopeMessage, handle: String,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        dataCommand(scope, callback) { initialData.commit(scope, handle) }

    override fun abort(scope: WebHostScopeMessage, handle: String,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        dataCommand(scope, callback) { initialData.abort(scope, handle) }

    private fun dataCommand(scope: WebHostScopeMessage, callback: (Result<WebHostCommandResult>) -> Unit,
        action: () -> Unit) {
        val result = try {
            action()
            WebHostCommandResult(scope, WebHostCommandOutcome.ACCEPTED)
        } catch (error: Exception) {
            val code = when (error) {
                is SandboxRejection -> failureCode(error.code)
                is CharacterCodingException -> WebHostFailureCode.INVALID_INPUT
                else -> WebHostFailureCode.FAILED
            }
            WebHostCommandResult(scope, WebHostCommandOutcome.FAILED, WebHostFailureMessage(code))
        }
        callback(Result.success(result))
    }

    private fun runOnMain(action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) action() else main.post(action)
    }

    private fun clearDeliveredRequests() {
        sink = null
        val outstanding = deliveredRequests.values.toList()
        deliveredRequests.clear()
        outstanding.forEach { cancelScript(it) }
    }

    fun publish(name: String, arguments: Map<String, Any?>): Boolean {
        val scope = WebHostScopeMessage(
            sessionId = arguments["sessionId"] as? String ?: return false,
            epoch = (arguments["epoch"] as? Number)?.toLong() ?: return false,
            generation = (arguments["generation"] as? Number)?.toLong() ?: return false,
        )
        val kind = when (name) {
            "state" -> WebHostEventKind.STATE
            "diagnostics" -> WebHostEventKind.DIAGNOSTICS
            "cardAction" -> WebHostEventKind.CARD_ACTION
            "scriptRequest" -> WebHostEventKind.SCRIPT_REQUEST
            "scriptRequestRevoked" -> WebHostEventKind.SCRIPT_REQUEST_REVOKED
            "backgroundScriptState" -> WebHostEventKind.BACKGROUND_SCRIPT_STATE
            else -> return false
        }
        val payload = JSONObject()
        val eventFields = when (kind) {
            WebHostEventKind.SCRIPT_REQUEST -> setOf("method", "params", "messageIndex", "selection", "backgroundScriptId", "backgroundMount")
            WebHostEventKind.SCRIPT_REQUEST_REVOKED -> emptySet()
            else -> arguments.keys.filterNot { it in setOf("sessionId", "epoch", "generation") }.toSet()
        }
        eventFields.forEach { key -> arguments[key]?.let { payload.put(key, jsonValue(it)) } }
        if (kind != WebHostEventKind.SCRIPT_REQUEST && kind != WebHostEventKind.SCRIPT_REQUEST_REVOKED) {
            payload.put("sessionId", scope.sessionId).put("epoch", scope.epoch).put("generation", scope.generation)
        }
        val request = if (kind == WebHostEventKind.SCRIPT_REQUEST || kind == WebHostEventKind.SCRIPT_REQUEST_REVOKED) {
            val requestId = (arguments["requestId"] as? Number)?.toLong() ?: return false
            val url = arguments["documentUrl"] as? String ?: return false
            val frameId = arguments["id"] as? String ?: return false
            val document = WebHostDocumentIdentity(
                frameId = frameId,
                documentUrl = url,
                documentLeaseId = arguments["documentLeaseId"] as? String ?: return false,
                revision = (arguments["revision"] as? Number)?.toLong() ?: return false,
                origin = android.net.Uri.parse(url).let { "${it.scheme}://${it.host}" },
                isMainFrame = false,
            )
            WebHostScriptRequestIdentity(document, requestId, arguments["requestLeaseId"] as? String ?: return false)
        } else null
        val timeout = (arguments["remainingTimeoutMs"] as? Number)?.toLong()
        val reason = when (arguments["reason"] as? String) {
            "cancelled" -> WebHostRevocationReason.CANCELLED
            "timeout" -> WebHostRevocationReason.TIMEOUT
            "stale" -> WebHostRevocationReason.STALE
            "closed" -> WebHostRevocationReason.CLOSED
            "unavailable" -> WebHostRevocationReason.UNAVAILABLE
            else -> null
        }
        val eventSink = sink ?: return false
        val message = WebHostEventMessage(scope, kind, payload.toString(), document = null,
            request = request, remainingTimeoutMs = timeout, revocationReason = reason)
        val queued = main.post {
            if (sink === eventSink) {
                when (kind) {
                    WebHostEventKind.SCRIPT_REQUEST_REVOKED -> if (request != null) {
                        deliveredRequests.remove(request.requestLeaseId)
                    }
                    WebHostEventKind.SCRIPT_REQUEST -> if (request != null) {
                        deliveredRequests[request.requestLeaseId] = WebHostScriptCancellationRequest(
                            scope, request, WebHostRevocationReason.UNAVAILABLE)
                    }
                    else -> Unit
                }
                eventSink.success(message)
            } else if (kind == WebHostEventKind.SCRIPT_REQUEST && request != null) {
                cancelScript(WebHostScriptCancellationRequest(scope, request, WebHostRevocationReason.UNAVAILABLE))
            }
        }
        if (!queued && kind == WebHostEventKind.SCRIPT_REQUEST && request != null) {
            cancelScript(WebHostScriptCancellationRequest(scope, request, WebHostRevocationReason.UNAVAILABLE))
        }
        return queued
    }

    override fun getCapabilities(callback: (Result<WebHostCapabilitiesMessage>) -> Unit) {
        val protocol = if (android.os.Build.VERSION.SDK_INT >= 26) 1L else 0L
        callback(Result.success(WebHostCapabilitiesMessage(protocol)))
    }

    override fun start(request: WebHostStartRequest, callback: (Result<WebHostCommandResult>) -> Unit) {
        val args = try { startArguments(request) } catch (error: Exception) {
            request.initialDataHandle?.let { runCatching { initialData.abort(request.scope, it) } }
            failure(request.scope, callback,
                if (error is SandboxRejection) failureCode(error.code) else WebHostFailureCode.INVALID_INPUT)
            return
        }
        // 认领与原生 start 在同一个主线程任务中完成，stop 不能在两者之间撤销后又复活旧数据。
        invoke("start", args, request.scope, { result ->
            if (result.getOrNull()?.outcome != WebHostCommandOutcome.ACCEPTED) {
                request.initialDataHandle?.let { runCatching { initialData.abort(request.scope, it) } }
            }
            callback(result)
        }, beforeDispatch = {
            initialData.take(request.scope, request.initialDataHandle).also { args["initialDataSource"] = it }
        })
    }

    private fun startArguments(request: WebHostStartRequest): MutableMap<String, Any?> {
        val scriptsEnabled = request.bridgeScript != null
        val backgroundScripts = if (request.backgroundScriptProtocol == null) {
            request.backgroundScripts.map { it.content }
        } else {
            request.backgroundScripts.map { script -> mapOf(
                "id" to script.id, "content" to script.content, "module" to script.module,
                "initialData" to try {
                    val parsed = JSONTokener(script.initialDataJson).nextValue()
                    require(parsed is JSONObject)
                    parsed.toMap()
                } catch (_: Exception) {
                    throw SandboxRejection("invalid_input")
                },
            ) }
        }
        rejectUnless(scriptsEnabled || request.initialDataHandle == null)
        val args = linkedMapOf<String, Any?>(
            "sessionId" to request.scope.sessionId, "epoch" to request.scope.epoch,
            "generation" to request.scope.generation,
            "frames" to request.frames.map { frame -> mapOf("id" to frame.id, "document" to frame.document,
                "selection" to frame.selection, "messageIndex" to frame.messageIndex,
                "variables" to frame.variablesJson) },
            "files" to request.assets.associate { it.path to it.bytes }, "aliases" to request.aliases,
            "externalResourcesEnabled" to request.externalResourcesEnabled,
            "scriptsEnabled" to scriptsEnabled,
            "bridgeScript" to request.bridgeScript,
        )
        if (scriptsEnabled) {
            args["enabledMethods"] = request.enabledScriptMethods
            args["backgroundScripts"] = backgroundScripts
        }
        request.forwardStaticClickHandlers?.let { args["forwardStaticClickHandlers"] = it }
        if (scriptsEnabled && request.scriptAssets.isNotEmpty()) {
            args["scriptAssets"] = request.scriptAssets.map { mapOf("name" to it.name, "mime" to it.mime,
                "version" to it.version, "licenseId" to it.licenseId, "sha256" to it.sha256,
                "bytes" to it.bytes, "aliases" to it.aliases) }
        }
        request.backgroundScriptProtocol?.let { args[SandboxBackgroundScripts.PROTOCOL] = it }
        request.backgroundScriptsRevision?.let { args[SandboxBackgroundScripts.REVISION] = it }
        return args
    }

    override fun stop(scope: WebHostScopeMessage, callback: (Result<WebHostCommandResult>) -> Unit) {
        try {
            initialData.stop(scope)
        } catch (error: SandboxRejection) {
            failure(scope, callback, failureCode(error.code))
            return
        }
        invoke("stop", scopeArgs(scope), scope, callback)
    }

    override fun syncProjection(request: WebHostProjectionRequest, callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("syncProjection", scopeArgs(request.scope) + mapOf("revision" to request.revision,
            "frames" to request.frames.map { mapOf("id" to it.id, "document" to it.document,
                "selection" to it.selection, "messageIndex" to it.messageIndex, "variables" to it.variablesJson) },
            "bridgeScript" to request.bridgeScript), request.scope, callback)

    override fun syncScriptState(scope: WebHostScopeMessage, stateJson: String, bridgeScript: String,
        callback: (Result<WebHostCommandResult>) -> Unit) {
        val state = try {
            val parsed = JSONTokener(stateJson).nextValue()
            require(parsed is JSONObject)
            parsed.toMap()
        } catch (_: Exception) {
            callback(Result.success(WebHostCommandResult(scope,
                WebHostCommandOutcome.FAILED,
                WebHostFailureMessage(WebHostFailureCode.INVALID_INPUT))))
            return
        }
        invoke("syncScriptState", scopeArgs(scope) + mapOf("state" to state,
            "bridgeScript" to bridgeScript), scope, callback)
    }

    override fun setBackgroundScriptsActive(scope: WebHostScopeMessage, active: Boolean,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("setBackgroundScriptsActive", scopeArgs(scope) + ("active" to active), scope, callback)

    override fun dispatchScriptEvent(scope: WebHostScopeMessage, event: WebHostScriptDeliveryMessage,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("scriptEvent", scopeArgs(scope) + mapOf("revision" to event.document.revision,
            "frameId" to event.document.frameId, "documentUrl" to event.document.documentUrl,
            "documentLeaseId" to event.document.documentLeaseId, "eventId" to event.eventId,
            "event" to event.event, "listenerId" to event.listenerId,
            "args" to decodeJsonArray(event.argsJson)), scope, callback)

    override fun rebuildFrame(scope: WebHostScopeMessage, frameId: String, callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("rebuildFrame", scopeArgs(scope) + ("id" to frameId), scope, callback)

    override fun destroyFrame(scope: WebHostScopeMessage, frameId: String, callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("destroyFrame", scopeArgs(scope) + ("id" to frameId), scope, callback)

    override fun setViewportHeight(scope: WebHostScopeMessage, height: Double,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("setViewportHeight", scopeArgs(scope) + ("height" to height), scope, callback)

    override fun setVisibleBounds(scope: WebHostScopeMessage, top: Double, height: Double, width: Double,
        callback: (Result<WebHostCommandResult>) -> Unit) =
        invoke("setVisibleBounds", scopeArgs(scope) + mapOf("top" to top, "height" to height, "width" to width), scope, callback)

    override fun measureFrame(scope: WebHostScopeMessage, frameId: String,
        callback: (Result<WebHostFrameMeasurementResult>) -> Unit) {
        dispatchCommand("measureFrame", scopeArgs(scope) + ("id" to frameId), object : MethodChannel.Result {
            override fun success(result: Any?) {
                val value = result as? Map<*, *>
                if (value == null) callback(rejectedMeasurement(scope, WebHostFailureCode.UNAVAILABLE))
                else {
                    val height = (value["height"] as? Number)?.toDouble()
                    val viewport = (value["viewportHeight"] as? Number)?.toDouble()
                    val valid = height?.isFinite() == true && viewport?.isFinite() == true &&
                        height in 1.0..32768.0 && viewport in 1.0..8192.0
                    callback(Result.success(WebHostFrameMeasurementResult(WebHostCommandResult(scope,
                        if (valid) WebHostCommandOutcome.ACCEPTED else WebHostCommandOutcome.FAILED,
                        if (valid) null else WebHostFailureMessage(WebHostFailureCode.FAILED)), height, viewport)))
                }
            }
            override fun error(code: String, message: String?, details: Any?) =
                callback(rejectedMeasurement(scope, failureCode(code)))
            override fun notImplemented() = callback(rejectedMeasurement(scope, WebHostFailureCode.UNAVAILABLE))
        })
    }

    override fun completeScriptRequest(reply: WebHostScriptReplyMessage, callback: (Result<WebHostCommandResult>) -> Unit) {
        main.post {
            val accepted = completeScript(reply)
            if (accepted) deliveredRequests.remove(reply.request.requestLeaseId)
            callback(Result.success(WebHostCommandResult(reply.scope,
                if (accepted) WebHostCommandOutcome.ACCEPTED else WebHostCommandOutcome.REJECTED,
                if (accepted) null else WebHostFailureMessage(WebHostFailureCode.STALE))))
        }
    }

    override fun cancelScriptRequest(request: WebHostScriptCancellationRequest, callback: (Result<WebHostCommandResult>) -> Unit) {
        main.post {
            val accepted = cancelScript(request)
            if (accepted) deliveredRequests.remove(request.request.requestLeaseId)
            callback(Result.success(WebHostCommandResult(request.scope,
                if (accepted) WebHostCommandOutcome.ACCEPTED else WebHostCommandOutcome.REJECTED,
                if (accepted) null else WebHostFailureMessage(WebHostFailureCode.STALE))))
        }
    }

    private fun invoke(method: String, args: Map<String, Any?>, scope: WebHostScopeMessage,
        callback: (Result<WebHostCommandResult>) -> Unit,
        beforeDispatch: (() -> SandboxInitialDataSource)? = null) {
        val once = java.util.concurrent.atomic.AtomicBoolean()
        var candidate: SandboxInitialDataSource? = null
        val result = object : MethodChannel.Result {
            override fun success(value: Any?) {
                if (!once.compareAndSet(false, true)) return
                if (method == "start" && value != true) candidate?.close()
                val outcome = when (value) {
                    true, "applied" -> WebHostCommandOutcome.ACCEPTED
                    "deferred" -> WebHostCommandOutcome.DEFERRED
                    "superseded" -> WebHostCommandOutcome.SUPERSEDED
                    "unavailable" -> WebHostCommandOutcome.FAILED
                    null -> when (method) {
                        "stop" -> WebHostCommandOutcome.ACCEPTED
                        "syncProjection", "syncScriptState" -> WebHostCommandOutcome.CANCELLED
                        else -> WebHostCommandOutcome.REJECTED
                    }
                    false -> WebHostCommandOutcome.REJECTED
                    else -> WebHostCommandOutcome.REJECTED
                }
                callback(Result.success(WebHostCommandResult(scope, outcome,
                    if (outcome == WebHostCommandOutcome.REJECTED) WebHostFailureMessage(WebHostFailureCode.UNAVAILABLE) else null)))
            }
            override fun error(code: String, message: String?, details: Any?) = failOnce(failureCode(code))
            override fun notImplemented() = failOnce(WebHostFailureCode.UNAVAILABLE)

            private fun failOnce(code: WebHostFailureCode) {
                if (once.compareAndSet(false, true)) {
                    candidate?.close()
                    failure(scope, callback, code)
                }
            }
        }
        val queued = main.post {
            try {
                candidate = beforeDispatch?.invoke()
                if (method == "scriptRequest" && !publish("scriptRequest", args)) {
                    result.error("unavailable", null, null)
                    return@post
                }
                dispatchCommand(method, args, result)
            } catch (error: Exception) {
                result.error(if (error is SandboxRejection) error.code else "failed", null, null)
            }
        }
        if (!queued) result.error("unavailable", null, null)
    }

    private fun scopeArgs(scope: WebHostScopeMessage) = mapOf<String, Any?>("sessionId" to scope.sessionId,
        "epoch" to scope.epoch, "generation" to scope.generation)

    private fun failure(scope: WebHostScopeMessage, callback: (Result<WebHostCommandResult>) -> Unit,
        code: WebHostFailureCode) = callback(Result.success(WebHostCommandResult(scope,
        WebHostCommandOutcome.FAILED, WebHostFailureMessage(code))))

    private fun rejectedMeasurement(scope: WebHostScopeMessage, code: WebHostFailureCode) = Result.success(
        WebHostFrameMeasurementResult(WebHostCommandResult(scope, WebHostCommandOutcome.FAILED,
            WebHostFailureMessage(code))))

    private fun failureCode(code: String) = when (code) {
        "busy" -> WebHostFailureCode.BUSY
        "unavailable" -> WebHostFailureCode.UNAVAILABLE
        "stale" -> WebHostFailureCode.STALE
        "invalid_input" -> WebHostFailureCode.INVALID_INPUT
        "input_too_large" -> WebHostFailureCode.INPUT_TOO_LARGE
        "renderer_gone" -> WebHostFailureCode.RENDERER_GONE
        "not_found" -> WebHostFailureCode.NOT_FOUND
        "conflict" -> WebHostFailureCode.CONFLICT
        "save_failed" -> WebHostFailureCode.SAVE_FAILED
        "denied" -> WebHostFailureCode.DENIED
        else -> WebHostFailureCode.FAILED
    }

    private fun decodeJsonArray(raw: String): List<Any?> =
        (JSONTokener(raw).nextValue() as? JSONArray)?.let { array ->
            (0 until array.length()).map { array.get(it).let { value ->
                when (value) { JSONObject.NULL -> null; is JSONObject -> value.toMap(); is JSONArray -> (0 until value.length()).map { value.get(it) }; else -> value }
            } }
        } ?: throw SandboxRejection("invalid_input")

    private fun jsonValue(value: Any?): Any? = when (value) {
        null -> JSONObject.NULL
        is Map<*, *> -> JSONObject().apply { value.forEach { (key, item) -> if (key is String) put(key, jsonValue(item)) } }
        is Iterable<*> -> JSONArray().apply { value.forEach { put(jsonValue(it)) } }
        is ByteArray -> value.toList()
        else -> value
    }

    private fun JSONObject.toMap(): Map<String, Any?> = keys().asSequence().associateWith { key ->
        when (val value = get(key)) {
            JSONObject.NULL -> null
            is JSONObject -> value.toMap()
            is JSONArray -> (0 until value.length()).map { index -> value.get(index) }
            else -> value
        }
    }
}
