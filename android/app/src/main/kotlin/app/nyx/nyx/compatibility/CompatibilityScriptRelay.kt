// 校验受信任宿主的脚本请求，签发原生租约并通过原请求通道回传结果。
package app.nyx.nyx.compatibility

import android.os.Handler
import android.os.SystemClock
import android.webkit.WebView
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.json.JSONTokener

internal class CompatibilityScriptRelay(
    private val main: Handler,
    private val channel: MethodChannel,
    private val current: CompatibilityResources,
    private val view: WebView,
    enabledMethods: Set<String> = CompatibilityScriptProtocol.methods,
    private val live: () -> Boolean,
) {
    // 参数只来自原生宿主；在 Resources 接线前，Dart 再做每表面的精确放行。
    private val enabledMethods = CompatibilityScriptProtocol.enabledMethods(enabledMethods)
    private class Request(
        val lease: CompatibilityScriptRequestLeases.Lease,
        val deadline: Runnable,
        val expiresAt: Long,
        val reply: (String) -> Unit,
    ) {
        val id get() = lease.frameId
        val requestId get() = lease.requestId
        val revision get() = lease.revision
        val url get() = lease.documentUrl
        val token get() = lease.token
    }
    private val leases = CompatibilityScriptRequestLeases(CompatibilityScriptProtocol.MAX_PENDING)
    private val pending = mutableMapOf<Long, Request>()
    private var windowStart = 0L
    private var windowCount = 0
    private var cancelCount = 0
    private var closed = false

    fun accept(url: String, message: String): Boolean {
        if (!hostLive() || url != current.page || view.url != current.page) return false
        return acceptHostMessage(message, ::replyToPrompt)
    }

    private fun hostLive() = !closed && current.scriptsEnabled && live()

    // 传输层先验证当前宿主；消息体中的帧 ID 和 URL 只用于核对原生票据。
    private fun acceptHostMessage(message: String, reply: (String) -> Unit): Boolean {
        if (!message.startsWith(current.promptPrefix)) return false
        return try {
            val now = SystemClock.elapsedRealtime()
            if (now - windowStart >= 1000) { windowStart = now; windowCount = 0; cancelCount = 0 }
            val prefixLength = current.promptPrefix.length
            rejectUnless(message.length - prefixLength <= CompatibilityScriptProtocol.MAX_BYTES, "input_too_large")
            val raw = message.substring(prefixLength)
            val rawBytes = raw.toByteArray(Charsets.UTF_8).size
            rejectUnless(rawBytes <= CompatibilityScriptProtocol.MAX_BYTES, "input_too_large")
            var depth = 0; var quoted = false; var escaped = false
            for (char in raw) {
                if (quoted) {
                    if (escaped) escaped = false else if (char == '\\') escaped = true else if (char == '"') quoted = false
                } else when (char) {
                    '"' -> quoted = true
                    '[', '{' -> { depth++; rejectUnless(depth <= 24) }
                    ']', '}' -> depth--
                }
            }
            rejectUnless(depth == 0 && !quoted)
            val tokener = JSONTokener(raw)
            val request = tokener.nextValue() as? JSONObject ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(tokener.nextClean() == '\u0000')
            CompatibilityScriptProtocol.json(request)
            if (request.optString("kind") == "cancel") {
                // Cleanup uses a separate bounded admission lane even when all business slots are full.
                rejectUnless(++cancelCount <= 64 && rawBytes <= 2048, "busy")
                return cancel(request)
            }
            rejectUnless(++windowCount <= 32 && pending.size < CompatibilityScriptProtocol.MAX_PENDING, "busy")
            rejectUnless(request.keys().asSequence().toSet() == setOf("id", "documentUrl", "revision", "requestId", "method", "params"))
            val id = request.get("id") as? String ?: throw CompatibilityRejection("invalid_input")
            val documentUrl = request.get("documentUrl") as? String ?: throw CompatibilityRejection("invalid_input")
            val revision = compatibilityInteger(request.get("revision"), 1)
            val clientRequestId = compatibilityInteger(request.get("requestId"), 1)
            val method = request.get("method") as? String ?: throw CompatibilityRejection("invalid_input")
            val params = request.get("params") as? JSONObject ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(revision == current.revision && method in enabledMethods)
            rejectUnless(current.frameUrl(id) == documentUrl)
            val token = current.frameToken(id) ?: throw CompatibilityRejection("unavailable")
            val document = current.frameDocument(id) ?: throw CompatibilityRejection("unavailable")
            val lease = leases.issue(clientRequestId, id, documentUrl, revision, token)
                ?: throw CompatibilityRejection("busy")
            val requestId = lease.requestId
            val deadline = Runnable { finish(requestId, null, "timeout", "timeout") }
            val expiresAt = now + CompatibilityScriptProtocol.TIMEOUT_MS
            pending[requestId] = Request(lease, deadline, expiresAt, reply)
            main.postDelayed(deadline, (expiresAt - SystemClock.elapsedRealtime()).coerceAtLeast(0L))
            val payload = current.scope + identity(lease) + mapOf(
                "messageIndex" to document.messageIndex, "selection" to document.selection,
                "method" to method, "params" to CompatibilityScriptProtocol.platform(params))
            main.post {
                val accepted = pending[requestId] ?: return@post
                val remaining = accepted.expiresAt - SystemClock.elapsedRealtime()
                if (remaining <= 0L) {
                    finish(requestId, null, "timeout", "timeout"); return@post
                }
                if (!valid(accepted)) { finish(requestId, null, "stale", "stale"); return@post }
                lease.dispatched = true
                try {
                    channel.invokeMethod("scriptRequest", payload + mapOf("remainingTimeoutMs" to remaining), object : MethodChannel.Result {
                        override fun success(result: Any?) = finish(requestId, result, null)
                        override fun error(code: String, message: String?, details: Any?) {
                            val mapped = CompatibilityScriptProtocol.errorCode(code)
                            android.util.Log.w("NyxCompatRelay", "method=$method error=$code mapped=$mapped")
                            finish(requestId, null, mapped)
                        }
                        override fun notImplemented() = finish(requestId, null, "unavailable")
                    })
                } catch (_: Exception) { finish(requestId, null, "host_failure", "unavailable") }
            }
            true
        } catch (err: Exception) {
            val reason = if (err is CompatibilityRejection) err.code else err.javaClass.simpleName
            android.util.Log.w("NyxCompatRelay", "accept rejected: $reason")
            false
        }
    }

    private fun identity(lease: CompatibilityScriptRequestLeases.Lease) = mapOf(
        "id" to lease.frameId, "documentUrl" to lease.documentUrl, "revision" to lease.revision,
        "requestId" to lease.requestId, "requestLeaseId" to lease.requestLeaseId,
        "documentLeaseId" to lease.documentLeaseId)

    private fun cancel(input: JSONObject): Boolean {
        rejectUnless(input.keys().asSequence().toSet() == setOf("kind", "id", "documentUrl", "revision", "requestId", "reason"))
        val id = input.get("id") as? String ?: return false
        val url = input.get("documentUrl") as? String ?: return false
        val revision = compatibilityInteger(input.get("revision"), 1)
        val clientId = compatibilityInteger(input.get("requestId"), 1)
        val reason = input.get("reason") as? String ?: return false
        rejectUnless(reason in CompatibilityScriptProtocol.revocationReasons)
        val token = current.frameToken(id) ?: return true
        val lease = leases.findClient(clientId, id, url, revision, token) ?: return true
        finish(lease.requestId, null, reason, reason)
        return true
    }

    private fun valid(request: Request?) = request != null && !closed && live() &&
        view.url == current.page && current.revision == request.revision &&
        current.frameToken(request.id) === request.token && current.frameUrl(request.id) == request.url

    private fun finish(requestId: Long, value: Any?, error: String?, revoked: String? = null) {
        // Take before callbacks: late completion, repeat cancellation and reentrancy cannot resolve twice.
        val request = pending.remove(requestId) ?: return
        leases.take(requestId)
        main.removeCallbacks(request.deadline)
        val active = valid(request)
        val reason = revoked ?: when {
            SystemClock.elapsedRealtime() >= request.expiresAt -> "timeout"
            !active -> "stale"
            else -> null
        }
        if (reason != null && request.lease.dispatched) {
            val payload = current.scope + identity(request.lease) + mapOf(
                "reason" to CompatibilityScriptProtocol.revocationReason(reason))
            // Must notify Dart even when the frame/WebView is already gone. No author body is included.
            try { channel.invokeMethod(CompatibilityScriptProtocol.REVOKED_EVENT, payload) } catch (_: Exception) {}
        }
        if (!active) return
        var failure = reason ?: error
        val safeValue = try {
            CompatibilityScriptProtocol.json(if (failure == null) value else null)
        } catch (rejection: CompatibilityRejection) {
            failure = if (rejection.code == "input_too_large") rejection.code else "host_failure"
            JSONObject.NULL
        } catch (_: Exception) {
            failure = "host_failure"; JSONObject.NULL
        }
        // JS routing retains its original private correlation id, never the native lease id.
        val result = JSONObject().put("id", request.id).put("requestId", request.lease.clientRequestId)
            .put("revision", request.revision).put("documentUrl", request.url)
            .put("ok", failure == null).put("value", safeValue)
            .put("error", failure ?: JSONObject.NULL)
        try {
            request.reply(CompatibilityScriptProtocol.encode(result))
        } catch (_: Exception) { /* 撤销已通知 Dart；只尝试向仍有效的宿主回传。 */ }
    }

    private fun replyToPrompt(encoded: String) {
        view.evaluateJavascript("window.__nyxCompatibility.dispatch('scriptResult',JSON.parse(" +
            compatibilityQuote(encoded) + "))", null)
    }

    fun revoke(code: String = "unavailable", frameId: String? = null) {
        pending.values.filter { frameId == null || it.id == frameId }.map { it.requestId }.forEach {
            finish(it, null, code, CompatibilityScriptProtocol.revocationReason(code))
        }
    }

    fun close() {
        if (closed) return
        // Mark closed before external callbacks: no reentrant request can enter a retiring relay.
        closed = true
        revoke("closed")
    }
}
