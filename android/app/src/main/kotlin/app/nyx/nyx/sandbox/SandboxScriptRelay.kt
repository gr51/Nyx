// 校验受信任主帧的完整脚本身份，经统一请求租约向 Dart 转交并在原传输结算。
package app.nyx.nyx.sandbox

import android.os.Handler
import android.os.SystemClock
import android.webkit.WebView
import app.nyx.nyx.webview.NyxWebMessageBridge
import org.json.JSONObject
import org.json.JSONTokener

internal class SandboxScriptRelay(
    private val main: Handler,
    private val current: SandboxResources,
    private val view: WebView,
    private val publishEvent: (String, Map<String, Any?>) -> Boolean,
    private val live: () -> Boolean,
) {
    private val enabledMethods = current.enabledMethods
    private class Request(
        val lease: SandboxScriptRequestLeases.Lease,
        val deadline: Runnable,
        val expiresAt: Long,
        val reply: (String) -> Unit,
        val bridgeReply: NyxWebMessageBridge.Reply?,
    ) {
        val id get() = lease.frameId
        val requestId get() = lease.requestId
        val revision get() = lease.revision
        val url get() = lease.documentUrl
        val token get() = lease.token
    }
    private val leases = SandboxScriptRequestLeases(SandboxScriptProtocol.MAX_PENDING)
    private val pending = mutableMapOf<Long, Request>()
    private val documents = mutableMapOf<String, SandboxScriptRequestLeases.Lease>()
    private var windowStart = 0L
    private var cancelCount = 0
    private var closed = false

    fun accept(url: String, message: String): Boolean {
        if (!hostLive() || url != current.page || !message.startsWith(current.promptPrefix)) return false
        return try {
            val raw = message.substring(current.promptPrefix.length)
            // 先做有界深度扫描，避免 org.json 构树前出现深递归。
            var depth = 0; var quoted = false; var escaped = false
            for (char in raw) {
                if (quoted) {
                    if (escaped) escaped = false else if (char == '\\') escaped = true else if (char == '"') quoted = false
                } else when (char) {
                    '"' -> quoted = true
                    '[', '{' -> { depth++; rejectUnless(depth <= 256) }
                    ']', '}' -> { depth--; rejectUnless(depth >= 0) }
                }
            }
            rejectUnless(depth == 0 && !quoted)
            val tokener = JSONTokener(raw)
            val body = tokener.nextValue() as? JSONObject ?: throw SandboxRejection("invalid_input")
            rejectUnless(tokener.nextClean() == '\u0000')
            acceptBody(body, body.optString("kind") == "cancel", ::replyToPrompt, null)
        } catch (_: Exception) { false }
    }

    // 传输层已验证主帧和精确 origin；完整业务负载仍须通过同一套文档、mount 及方法校验。
    fun acceptBridge(request: NyxWebMessageBridge.Request, reply: NyxWebMessageBridge.Reply): Boolean {
        if (!hostLive() || request.sessionId != current.sessionId || request.epoch != current.epoch ||
            request.generation != current.generation || request.sourceOrigin != current.origin || !reply.isCurrent()) return false
        val cancel = request.method == SandboxScriptProtocol.BRIDGE_CANCEL
        if (!cancel && request.method != SandboxScriptProtocol.BRIDGE_REQUEST) return false
        return try {
            val accepted = acceptBody(request.params, cancel, { encoded -> reply.success(encoded) }, reply)
            if (accepted && cancel) reply.success("{}")
            accepted
        } catch (error: Exception) {
            val code = (error as? SandboxRejection)?.code
            reply.fail(when (code) {
                "busy" -> NyxWebMessageBridge.ReplyError.BUSY
                "timeout" -> NyxWebMessageBridge.ReplyError.TIMEOUT
                "input_too_large" -> NyxWebMessageBridge.ReplyError.RESPONSE_TOO_LARGE
                "stale", "cancelled", "closed", "unavailable" -> NyxWebMessageBridge.ReplyError.UNAVAILABLE
                else -> NyxWebMessageBridge.ReplyError.FORBIDDEN
            })
            true
        }
    }

    private fun hostLive() = !closed && current.scriptsEnabled && live() && view.url == current.page

    private fun acceptBody(body: JSONObject, cancel: Boolean, reply: (String) -> Unit,
                           bridgeReply: NyxWebMessageBridge.Reply?): Boolean {
        rejectUnless(hostLive(), "stale")
        val now = SystemClock.elapsedRealtime()
        if (now - windowStart >= 1000) { windowStart = now; cancelCount = 0 }
        SandboxScriptProtocol.json(body)
        val identityKeys = setOf("sessionId", "epoch", "generation", "id", "documentUrl", "revision", "mount", "requestId")
        rejectUnless(body.keys().asSequence().toSet() == identityKeys +
            if (cancel) setOf("kind", "reason") else setOf("method", "params"))
        rejectUnless(body.get("sessionId") == current.sessionId &&
            compatibilityInteger(body.get("epoch"), 0) == current.epoch &&
            compatibilityInteger(body.get("generation"), 1) == current.generation, "stale")
        val id = body.get("id") as? String ?: throw SandboxRejection("invalid_input")
        val url = body.get("documentUrl") as? String ?: throw SandboxRejection("invalid_input")
        val revision = compatibilityInteger(body.get("revision"), 1)
        val mount = compatibilityInteger(body.get("mount"), 1)
        val clientId = compatibilityInteger(body.get("requestId"), 1)
        if (cancel) {
            // 撤销保留独立配额；旧文档撤销不能换绑当前 mount 或影响新请求。
            rejectUnless(body.get("kind") == "cancel" && ++cancelCount <= 64 &&
                SandboxScriptProtocol.encode(body).toByteArray(Charsets.UTF_8).size <= 2048, "busy")
            val reason = body.get("reason") as? String ?: throw SandboxRejection("invalid_input")
            rejectUnless(reason in SandboxScriptProtocol.revocationReasons)
            val token = current.scriptToken(id, url, revision) ?: return true
            val lease = leases.findClient(clientId, id, url, revision, mount, token) ?: return true
            finish(lease.requestId, null, reason, reason)
            return true
        }
        val method = body.get("method") as? String ?: throw SandboxRejection("invalid_input")
        val params = body.get("params") as? JSONObject ?: throw SandboxRejection("invalid_input")
        rejectUnless(method in enabledMethods, "unavailable")
        val token = current.scriptToken(id, url, revision) ?: throw SandboxRejection("stale")
        val background = current.backgroundDocument(id, url, revision)
        val document = if (background == null) current.frameDocument(id) else null
        rejectUnless(background != null || document != null, "unavailable")
        if (background != null) rejectUnless(background.mount == mount, "stale")
        rejectUnless(leases.bindMount(token, mount), "stale")
        // 同文档重新挂载会更换 documentLease；旧 mount 的在途工作立即通知 Dart 撤销。
        pending.values.filter { it.token === token && !leases.isCurrent(it.lease) }.map { it.requestId }.forEach {
            finish(it, null, "stale", "stale")
        }
        val lease = leases.issue(clientId, id, url, revision, mount, token) ?: throw SandboxRejection("busy")
        val requestId = lease.requestId
        documents[id] = lease
        val deadline = Runnable { finish(requestId, null, "timeout", "timeout") }
        val expiresAt = now + SandboxScriptProtocol.TIMEOUT_MS
        pending[requestId] = Request(lease, deadline, expiresAt, reply, bridgeReply)
        if (!main.postDelayed(deadline, (expiresAt - SystemClock.elapsedRealtime()).coerceAtLeast(0L))) {
            finish(requestId, null, "unavailable", "unavailable")
            return true
        }
        val payload = current.scope + identity(lease) + mapOf(
            "messageIndex" to document?.messageIndex, "selection" to document?.selection,
            "method" to method, "params" to SandboxScriptProtocol.platform(params)) +
            (background?.let { mapOf("backgroundScriptId" to it.id, "backgroundMount" to it.mount) } ?: emptyMap())
        if (!main.post {
            val accepted = pending[requestId] ?: return@post
            val remaining = accepted.expiresAt - SystemClock.elapsedRealtime()
            if (remaining <= 0L) { finish(requestId, null, "timeout", "timeout"); return@post }
            if (!valid(accepted)) { finish(requestId, null, "stale", "stale"); return@post }
            lease.dispatched = true
            try {
                if (!publishEvent("scriptRequest", payload + mapOf("remainingTimeoutMs" to remaining))) {
                    finish(requestId, null, "unavailable", "unavailable")
                }
            } catch (_: Exception) { finish(requestId, null, "host_failure", "unavailable") }
        }) finish(requestId, null, "unavailable", "unavailable")
        return true
    }

    private fun identity(lease: SandboxScriptRequestLeases.Lease) = mapOf(
        "sessionId" to current.sessionId, "epoch" to current.epoch, "generation" to current.generation,
        "id" to lease.frameId, "documentUrl" to lease.documentUrl, "revision" to lease.revision,
        "mount" to lease.mount,
        "requestId" to lease.requestId, "requestLeaseId" to lease.requestLeaseId,
        "documentLeaseId" to lease.documentLeaseId)

    private fun valid(request: Request) = hostLive() &&
        current.scriptDocumentCurrent(request.id, request.url, request.revision, request.token) &&
        leases.isCurrent(request.lease) && (request.bridgeReply == null || request.bridgeReply.isCurrent())

    private class EncodedObject(val json: String)

    private fun finish(requestId: Long, value: Any?, error: String?, revoked: String? = null) {
        // 先取走再回调；迟到完成、重复撤销和重入只能结算一次。
        val request = pending.remove(requestId) ?: return
        leases.take(requestId)
        main.removeCallbacks(request.deadline)
        val active = valid(request)
        val reason = when {
            SystemClock.elapsedRealtime() >= request.expiresAt -> "timeout"
            revoked != null -> revoked
            !active -> "stale"
            else -> null
        }
        if (reason != null && request.lease.dispatched) {
            val payload = current.scope + identity(request.lease) + mapOf(
                "reason" to SandboxScriptProtocol.revocationReason(reason))
            publishEvent(SandboxScriptProtocol.REVOKED_EVENT, payload)
        }
        if (!active) {
            request.bridgeReply?.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
            return
        }
        var failure = reason ?: error
        val encoded = if (failure == null) value as? EncodedObject else null
        val safeValue = try {
            SandboxScriptProtocol.json(if (failure == null && encoded == null) value else null)
        } catch (rejection: SandboxRejection) {
            failure = if (rejection.code == "input_too_large") rejection.code else "host_failure"
            JSONObject.NULL
        } catch (_: Exception) {
            failure = "host_failure"; JSONObject.NULL
        }
        val result = JSONObject().put("sessionId", current.sessionId).put("epoch", current.epoch)
            .put("generation", current.generation).put("mount", request.lease.mount)
            .put("requestLeaseId", request.lease.requestLeaseId).put("documentLeaseId", request.lease.documentLeaseId)
            .put("id", request.id).put("requestId", request.lease.clientRequestId)
            .put("revision", request.revision).put("documentUrl", request.url)
            .put("ok", failure == null).put("error", failure ?: JSONObject.NULL)
        try {
            if (encoded != null) {
                // Dart 已编码且通过完整对象校验，直接嵌入，避免主线程重建大字符串和 JSON 树。
                val header = SandboxScriptProtocol.encode(result)
                request.reply(buildString(header.length + encoded.json.length + 10) {
                    append(header, 0, header.length - 1)
                    append(",\"value\":")
                    append(encoded.json)
                    append('}')
                })
            } else {
                request.reply(SandboxScriptProtocol.encode(result.put("value", safeValue)))
            }
        } catch (_: Exception) { request.bridgeReply?.fail(NyxWebMessageBridge.ReplyError.HOST_FAILURE) }
    }

    private fun replyToPrompt(encoded: String) {
        view.evaluateJavascript("window.__nyxSandbox.dispatch('scriptResult',JSON.parse(" +
            sandboxQuote(encoded) + "))", null)
    }

    fun documentMount(id: String, url: String, revision: Long, documentLeaseId: String): Long? {
        val lease = documents[id] ?: return null
        if (!hostLive() || lease.revision != revision ||
            lease.documentUrl != url || lease.documentLeaseId != documentLeaseId ||
            !current.scriptDocumentCurrent(id, url, revision, lease.token) || !leases.isCurrent(lease)) return null
        return lease.mount
    }

    fun revoke(code: String = "unavailable", frameId: String? = null, messagesOnly: Boolean = false) {
        fun matches(id: String) = (frameId == null || id == frameId) &&
            (!messagesOnly || documents[id]?.token !is SandboxBackgroundScripts.Document)
        val ids = documents.keys.filter(::matches).toSet()
        ids.forEach(documents::remove)
        pending.values.filter { it.id in ids || (!messagesOnly && frameId == null) }.map { it.requestId }.forEach {
            finish(it, null, code, SandboxScriptProtocol.revocationReason(code))
        }
    }

    fun completeFromPigeon(reply: app.nyx.nyx.webview.WebHostScriptReplyMessage): Boolean {
        if (!hostLive() || reply.scope.sessionId != current.sessionId || reply.scope.epoch != current.epoch ||
            reply.scope.generation != current.generation) return false
        val identity = reply.request
        val lease = leases.get(identity.requestId) ?: return false
        if (lease.requestLeaseId != identity.requestLeaseId || lease.documentLeaseId != identity.document.documentLeaseId ||
            lease.frameId != identity.document.frameId || lease.documentUrl != identity.document.documentUrl ||
            lease.revision != identity.document.revision || !leases.isCurrent(lease)) return false
        val result = when (reply.outcome) {
            app.nyx.nyx.webview.WebHostReplyOutcome.COMPLETED -> {
                val raw = reply.resultJson ?: return false
                if (raw.length >= 64 * 1024 && pending[identity.requestId]?.bridgeReply != null &&
                    NyxWebMessageBridge.acceptsNestedResultObject(raw)) {
                    EncodedObject(raw)
                } else {
                    runCatching { JSONTokener(raw).nextValue() }.getOrNull() ?: return false
                }
            }
            else -> null
        }
        val error = when (reply.outcome) {
            app.nyx.nyx.webview.WebHostReplyOutcome.COMPLETED -> null
            app.nyx.nyx.webview.WebHostReplyOutcome.CANCELLED -> "cancelled"
            app.nyx.nyx.webview.WebHostReplyOutcome.FAILED ->
                reply.failure?.code?.let(::failureCodeName) ?: "host_failure"
        }
        finish(identity.requestId, result, error, if (reply.outcome == app.nyx.nyx.webview.WebHostReplyOutcome.CANCELLED) "cancelled" else null)
        return true
    }

    fun cancelFromPigeon(request: app.nyx.nyx.webview.WebHostScriptCancellationRequest): Boolean {
        if (!hostLive() || request.scope.sessionId != current.sessionId || request.scope.epoch != current.epoch ||
            request.scope.generation != current.generation) return false
        val identity = request.request
        val lease = leases.get(identity.requestId) ?: return false
        if (lease.requestLeaseId != identity.requestLeaseId || lease.documentLeaseId != identity.document.documentLeaseId ||
            lease.frameId != identity.document.frameId || lease.documentUrl != identity.document.documentUrl ||
            lease.revision != identity.document.revision || !leases.isCurrent(lease)) return false
        val reason = when (request.reason) {
            app.nyx.nyx.webview.WebHostRevocationReason.CANCELLED -> "cancelled"
            app.nyx.nyx.webview.WebHostRevocationReason.TIMEOUT -> "timeout"
            app.nyx.nyx.webview.WebHostRevocationReason.STALE -> "stale"
            app.nyx.nyx.webview.WebHostRevocationReason.UNAVAILABLE -> "unavailable"
            app.nyx.nyx.webview.WebHostRevocationReason.CLOSED -> "closed"
        }
        finish(identity.requestId, null, reason, reason)
        return true
    }

    fun close() {
        if (closed) return
        closed = true
        revoke("closed")
    }

    // Pigeon 枚举名是 camelCase，直接 lowerCase 会得到 invalidinput 一类协议外错误码。
    private fun failureCodeName(code: app.nyx.nyx.webview.WebHostFailureCode): String = when (code) {
        app.nyx.nyx.webview.WebHostFailureCode.UNAVAILABLE -> "unavailable"
        app.nyx.nyx.webview.WebHostFailureCode.BUSY -> "busy"
        app.nyx.nyx.webview.WebHostFailureCode.STALE -> "stale"
        app.nyx.nyx.webview.WebHostFailureCode.INVALID_INPUT -> "invalid_input"
        app.nyx.nyx.webview.WebHostFailureCode.INPUT_TOO_LARGE -> "input_too_large"
        app.nyx.nyx.webview.WebHostFailureCode.FORBIDDEN -> "forbidden"
        app.nyx.nyx.webview.WebHostFailureCode.LIMIT -> "limit"
        app.nyx.nyx.webview.WebHostFailureCode.TIMEOUT -> "timeout"
        app.nyx.nyx.webview.WebHostFailureCode.CLOSED -> "closed"
        app.nyx.nyx.webview.WebHostFailureCode.FAILED -> "failed"
        app.nyx.nyx.webview.WebHostFailureCode.RENDERER_GONE -> "renderer_gone"
        app.nyx.nyx.webview.WebHostFailureCode.NOT_FOUND -> "not_found"
        app.nyx.nyx.webview.WebHostFailureCode.CONFLICT -> "conflict"
        app.nyx.nyx.webview.WebHostFailureCode.SAVE_FAILED -> "save_failed"
        app.nyx.nyx.webview.WebHostFailureCode.DENIED -> "denied"
    }
}
