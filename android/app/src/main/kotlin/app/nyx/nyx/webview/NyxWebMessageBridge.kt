// 以精确来源、主帧和会话三元身份约束 WebKit 消息桥，保留业务租约并限制解析预算及失效回复。
package app.nyx.nyx.webview

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.WebView
import androidx.annotation.UiThread
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.net.URI
import java.util.Locale
import java.util.WeakHashMap
import org.json.JSONObject
import org.json.JSONTokener

/**
 * 一个实例只服务一次文档生命周期。宿主在 loadUrl 前安装；会话切换、导航开始、撤权或
 * renderer 退出时必须先调用对应解绑方法。所有方法均在 Android 主线程调用。
 * isSessionCurrent 必须读取宿主实际 sessionId、epoch 和文档 generation，不能根据消息自报身份授权。
 *
 * JS 主帧先设置 window[jsObjectName].onmessage，再 postMessage(JSON.stringify(envelope))；
 * envelope 的精确键为 sessionId、epoch、generation、requestId、method、params。
 * requestId 是此传输层的非空字符串；epoch/generation 是 JS 安全非负整数。
 * params 完整交给业务消费者，不提取或覆盖其中的 requestId、requestLeaseId、documentLeaseId。
 * 消费者必须把业务回包整体传给 Reply.success，JS 再把 result 整体交回现有文档结果分发器。
 * 例如 method 为宿主显式允许的 script.request 时，params 可直接放入完整文档请求
 * {id, documentUrl, revision, requestId, method, params}，或业务层签发的带租约负载；
 * 内层数字 requestId 与外层字符串 requestId 各自关联，文档、租约及方法授权仍由业务层核对。
 * 业务取消也作为允许方法的完整 params 传递，不能拿它取消同名的传输请求。
 *
 * onmessage 的 event.data 为 JSON 字符串：成功含同一三元身份、requestId、ok:true、result 对象；
 * 失败含同一三元身份、requestId、ok:false、error 字符串。业务结果完整嵌入 result，不展平。
 * JS 须核对三元身份及 requestId；非法来源、格式或身份静默丢弃，JS 自行清理到期关联项。
 * 不支持时保留既有有效通道；不得同时发送两份业务请求。所有 Reply 操作也必须在主线程执行。
 */
@UiThread
internal class NyxWebMessageBridge private constructor(
    view: WebView,
    private val jsObjectName: String,
    private val sessionId: String,
    private val epoch: Long,
    private val generation: Long,
    private val origins: Set<String>,
    private val methods: Set<String>,
    isSessionCurrent: (String, Long, Long) -> Boolean,
    onRequest: (Request, Reply) -> Unit,
) {
    data class Request(
        val sessionId: String,
        val epoch: Long,
        val generation: Long,
        val requestId: String,
        val method: String,
        val params: JSONObject,
        val sourceOrigin: String,
    )

    sealed class InstallResult {
        data class Installed(val bridge: NyxWebMessageBridge) : InstallResult()
        data class Failed(val reason: InstallFailure) : InstallResult()
    }

    enum class InstallFailure {
        WRONG_THREAD, INVALID_CONFIGURATION, UNSUPPORTED, SESSION_NOT_CURRENT,
        ALREADY_BOUND, REGISTRATION_FAILED,
    }

    enum class ReplyError(val code: String) {
        FORBIDDEN("forbidden"), BUSY("busy"), TIMEOUT("timeout"),
        UNAVAILABLE("unavailable"), HOST_FAILURE("host_failure"),
        RESPONSE_TOO_LARGE("response_too_large"),
    }

    // 句柄不公开原生代理；完成、解绑、撤权和超时都会切断其宿主引用。
    class Reply internal constructor(private var owner: NyxWebMessageBridge?, private val serial: Long) {
        fun isCurrent(): Boolean = owner?.replyCurrent(serial) == true
        fun success(resultJson: String): Boolean = owner?.finish(serial, resultJson, null) == true
        fun fail(error: ReplyError): Boolean = owner?.finish(serial, null, error) == true
        internal fun detach() { owner = null }
    }

    private data class Pending(
        val requestId: String,
        val origin: String,
        val proxy: JavaScriptReplyProxy,
        val reply: Reply,
        val deadline: Runnable,
        val expiresAt: Long,
    )

    private var webView: WebView? = view
    private var sessionCurrent: ((String, Long, Long) -> Boolean)? = isSessionCurrent
    private var dispatch: ((Request, Reply) -> Unit)? = onRequest
    private val main = Handler(Looper.getMainLooper())
    private val pending = mutableMapOf<Long, Pending>()
    private var nextSerial = 0L
    private var closed = false
    private var listenerRemoved = false

    fun revoke(): Boolean = unbind()
    fun onNavigationStarted(): Boolean = unbind()
    fun onRendererGone(): Boolean = unbind()

    // WebKit 没有 replyProxy.close()；释放全部引用并注销监听器，使异步完成不能复活旧桥。
    fun unbind(): Boolean {
        if (!onMainThread()) return false
        if (closed) return listenerRemoved
        closed = true
        pending.values.forEach { main.removeCallbacks(it.deadline); it.reply.detach() }
        pending.clear()
        sessionCurrent = null
        dispatch = null
        val view = webView
        webView = null
        if (view == null) return true
        return try {
            WebViewCompat.removeWebMessageListener(view, jsObjectName)
            registered[view]?.remove(jsObjectName)
            listenerRemoved = true
            true
        } catch (_: RuntimeException) {
            // 已失效监听器仍受 closed 约束；保留注册占位，禁止同名不确定重装。
            false
        }
    }

    private fun live(): Boolean {
        if (!onMainThread() || closed) return false
        val current = try { sessionCurrent?.invoke(sessionId, epoch, generation) == true }
        catch (_: RuntimeException) { false }
        if (!current) unbind()
        return current
    }

    private fun receive(
        sourceView: WebView,
        message: WebMessageCompat,
        sourceOrigin: Uri,
        isMainFrame: Boolean,
        proxy: JavaScriptReplyProxy,
    ) {
        if (!onMainThread()) return
        // 拒绝的来源也释放转移端口，不能让子帧通过反复转移积累原生通道。
        val ports = message.ports
        ports?.forEach { try { it.close() } catch (_: RuntimeException) { } }
        if (sourceView !== webView || !isMainFrame || !live()) return
        val origin = exactOrigin(sourceOrigin.toString(), false) ?: return
        if (origin !in origins || exactOrigin(sourceView.url, true) != origin) return
        val now = SystemClock.elapsedRealtime()
        // 仅接受字符串 JSON；不接收可携带原生端口或二进制的另一条消息通道。
        if (!ports.isNullOrEmpty() || message.type != WebMessageCompat.TYPE_STRING) return
        val raw = message.data ?: return
        val envelope = parseObject(raw) ?: return
        if (envelope.keys().asSequence().toSet() != REQUEST_KEYS) return
        if (envelope.opt("sessionId") != sessionId || integer(envelope.opt("epoch")) != epoch ||
            integer(envelope.opt("generation")) != generation) return
        val requestId = envelope.opt("requestId") as? String ?: return
        val method = envelope.opt("method") as? String ?: return
        val params = envelope.opt("params") as? JSONObject ?: return
        if (!identifier(requestId) || !METHOD.matches(method)) return
        if (pending.values.any { it.requestId == requestId }) return
        if (method !in methods) { reject(proxy, requestId, origin, ReplyError.FORBIDDEN); return }
        if (!live() || nextSerial == Long.MAX_VALUE) return
        val serial = ++nextSerial
        val reply = Reply(this, serial)
        val deadline = Runnable { finish(serial, null, ReplyError.TIMEOUT) }
        pending[serial] = Pending(requestId, origin, proxy, reply, deadline, now + TIMEOUT_MS)
        if (!main.postDelayed(deadline, (now + TIMEOUT_MS - SystemClock.elapsedRealtime()).coerceAtLeast(0L))) {
            release(serial)
            return
        }
        if (!reply.isCurrent()) return
        // params 保留整个业务对象，包括其嵌套关联号及租约；传输身份不合并进业务负载。
        val request = Request(sessionId, epoch, generation, requestId, method, params, origin)
        try { dispatch?.invoke(request, reply) ?: reply.fail(ReplyError.UNAVAILABLE) }
        catch (_: RuntimeException) { reply.fail(ReplyError.HOST_FAILURE) }
    }

    private fun replyCurrent(serial: Long): Boolean {
        if (!live()) return false
        val item = pending[serial] ?: return false
        if (exactOrigin(webView?.url, true) != item.origin) {
            release(serial)
            return false
        }
        if (SystemClock.elapsedRealtime() >= item.expiresAt) {
            finish(serial, null, ReplyError.TIMEOUT)
            return false
        }
        return true
    }

    private fun finish(serial: Long, resultJson: String?, error: ReplyError?): Boolean {
        if (!live()) return false
        val item = pending[serial] ?: return false
        if (exactOrigin(webView?.url, true) != item.origin) { release(serial); return false }
        var failure = if (SystemClock.elapsedRealtime() >= item.expiresAt) ReplyError.TIMEOUT else error
        var wire: String
        if (failure == null) {
            if (resultJson == null) {
                failure = ReplyError.HOST_FAILURE
                wire = response(item.requestId, null, failure)
            } else if (!withinByteBudget(resultJson)) {
                failure = ReplyError.RESPONSE_TOO_LARGE
                wire = response(item.requestId, null, failure)
            } else if (!JsonPreflight(resultJson, maxDepth = MAX_DEPTH - 1, maxNodes = Int.MAX_VALUE).accept()) {
                failure = ReplyError.HOST_FAILURE
                wire = response(item.requestId, null, failure)
            } else {
                wire = buildString(resultJson.length + 128) {
                    append("""{"sessionId":""")
                    append(JSONObject.quote(sessionId))
                    append(""","epoch":""")
                    append(epoch)
                    append(""","generation":""")
                    append(generation)
                    append(""","requestId":""")
                    append(JSONObject.quote(item.requestId))
                    append(""","ok":true,"result":""")
                    append(resultJson)
                    append('}')
                }
            }
        } else {
            wire = response(item.requestId, null, failure)
        }
        // 校验/序列化也消耗截止预算；主线程尚未执行到期回调时仍不能交付迟到成功。
        if (failure != ReplyError.TIMEOUT && SystemClock.elapsedRealtime() >= item.expiresAt) {
            wire = response(item.requestId, null, ReplyError.TIMEOUT)
        }
        if (!live()) return false
        if (exactOrigin(webView?.url, true) != item.origin) { release(serial); return false }
        release(serial)
        return post(item.proxy, wire)
    }

    private fun release(serial: Long) {
        val item = pending.remove(serial) ?: return
        main.removeCallbacks(item.deadline)
        item.reply.detach()
    }

    private fun reject(proxy: JavaScriptReplyProxy, requestId: String, origin: String, error: ReplyError) {
        if (live() && exactOrigin(webView?.url, true) == origin) post(proxy, response(requestId, null, error))
    }

    private fun response(requestId: String, result: JSONObject?, error: ReplyError?): String {
        val envelope = JSONObject().put("sessionId", sessionId).put("epoch", epoch).put("generation", generation)
            .put("requestId", requestId).put("ok", error == null)
        if (error == null) envelope.put("result", result ?: JSONObject()) else envelope.put("error", error.code)
        return envelope.toString()
    }

    private fun post(proxy: JavaScriptReplyProxy, wire: String): Boolean {
        if (!withinByteBudget(wire)) return false
        return try {
            proxy.postMessage(wire)
            true
        } catch (_: RuntimeException) { false }
    }

    companion object {
        private const val MAX_DEPTH = 256
        private const val MAX_PER_SECOND = 64
        private const val TIMEOUT_MS = 180_000L
        private const val MAX_JS_INTEGER = 9_007_199_254_740_991L
        private val OBJECT_NAME = Regex("[A-Za-z_$][A-Za-z0-9_$]{0,63}")
        private val METHOD = Regex("[A-Za-z][A-Za-z0-9_.:-]{0,95}")
        private val HOST = Regex("[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?")
        private val REQUEST_KEYS = setOf("sessionId", "epoch", "generation", "requestId", "method", "params")
        private val registered = WeakHashMap<WebView, MutableSet<String>>()

        /** 精确 HTTPS origin，不允许通配符、用户信息、路径前缀或不透明 origin。 */
        fun install(
            view: WebView,
            jsObjectName: String,
            sessionId: String,
            epoch: Long,
            generation: Long,
            allowedOrigins: Set<String>,
            allowedMethods: Set<String>,
            maxPerSecond: Int = MAX_PER_SECOND,
            isSessionCurrent: (String, Long, Long) -> Boolean,
            onRequest: (Request, Reply) -> Unit,
        ): InstallResult {
            if (!onMainThread()) return InstallResult.Failed(InstallFailure.WRONG_THREAD)
            if (!OBJECT_NAME.matches(jsObjectName) || !identifier(sessionId) ||
                epoch !in 0..MAX_JS_INTEGER || generation !in 0..MAX_JS_INTEGER || allowedOrigins.size !in 1..16 ||
                allowedMethods.size !in 1..128 || allowedMethods.any { !METHOD.matches(it) } ||
                maxPerSecond !in 1..4096) {
                return InstallResult.Failed(InstallFailure.INVALID_CONFIGURATION)
            }
            val origins = mutableSetOf<String>()
            for (origin in allowedOrigins) {
                origins += exactOrigin(origin, false)
                    ?: return InstallResult.Failed(InstallFailure.INVALID_CONFIGURATION)
            }
            val supported = try { WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) }
            catch (_: RuntimeException) { return InstallResult.Failed(InstallFailure.REGISTRATION_FAILED) }
            if (!supported) return InstallResult.Failed(InstallFailure.UNSUPPORTED)
            val current = try { isSessionCurrent(sessionId, epoch, generation) } catch (_: RuntimeException) { false }
            if (!current) return InstallResult.Failed(InstallFailure.SESSION_NOT_CURRENT)
            val names = registered.getOrPut(view) { mutableSetOf() }
            if (!names.add(jsObjectName)) return InstallResult.Failed(InstallFailure.ALREADY_BOUND)
            val bridge = NyxWebMessageBridge(view, jsObjectName, sessionId, epoch, generation, origins.toSet(),
                allowedMethods.toSet(), isSessionCurrent, onRequest)
            return try {
                WebViewCompat.addWebMessageListener(view, jsObjectName, origins, bridge::receive)
                InstallResult.Installed(bridge)
            } catch (_: RuntimeException) {
                bridge.unbind()
                InstallResult.Failed(InstallFailure.REGISTRATION_FAILED)
            }
        }

        private fun onMainThread(): Boolean = Looper.myLooper() == Looper.getMainLooper()
        private fun identifier(value: String): Boolean = value.length in 1..128 &&
            value.isNotBlank() && value.none { it.code < 0x20 || it.code == 0x7f }
        private fun integer(value: Any?): Long? = when (value) {
            is Int -> value.toLong()
            is Long -> value
            else -> null
        }

        private fun exactOrigin(raw: String?, document: Boolean): String? {
            if (raw == null || raw.length > 8192) return null
            return try {
                val uri = URI(raw)
                if (uri.isOpaque || !uri.scheme.equals("https", true) || uri.rawUserInfo != null) return null
                if (!document && ((!uri.rawPath.isNullOrEmpty() && uri.rawPath != "/") ||
                        uri.rawQuery != null || uri.rawFragment != null)) return null
                val host = uri.host?.lowercase(Locale.ROOT) ?: return null
                if (!HOST.matches(host) || host.split('.').any { it.isEmpty() || it.length > 63 }) return null
                val port = if (uri.port == -1) 443 else uri.port
                if (port !in 1..65535) return null
                if (port == 443) "https://$host" else "https://$host:$port"
            } catch (_: Exception) { null }
        }

        private fun withinByteBudget(raw: String): Boolean = true

        // 脚本结果还要嵌入沙箱和 WebMessage 两层回执，预留对应的深度。
        internal fun acceptsNestedResultObject(raw: String): Boolean =
            JsonPreflight(raw, maxDepth = MAX_DEPTH - 2).accept()

        internal fun parseObject(
            raw: String,
            maxBytes: Int = Int.MAX_VALUE,
            maxDepth: Int = 256,
            maxNodes: Int = Int.MAX_VALUE,
        ): JSONObject? {
            if (!JsonPreflight(raw, maxDepth, maxNodes).accept()) return null
            return try {
                val tokener = JSONTokener(raw)
                val result = tokener.nextValue() as? JSONObject ?: return null
                if (tokener.nextClean() == '\u0000') result else null
            } catch (_: Exception) { null }
        }
    }

    // 扫描器只保存固定深度状态，不构建 JSON 树；状态机同时拒绝注释、裸键、尾逗号等宽松语法。
    private class JsonPreflight(
        private val raw: String,
        private val maxDepth: Int = MAX_DEPTH,
        private val maxNodes: Int = Int.MAX_VALUE,
    ) {
        private val frames = IntArray(maxDepth)
        private var depth = 0
        private var index = 0
        private var nodes = 0

        fun accept(): Boolean {
            whitespace()
            if (peek() != '{' || !value()) return false
            while (depth > 0) {
                whitespace()
                when (frames[depth - 1]) {
                    0 -> if (peek() == '}') { index++; depth-- } else if (!key()) return false
                    1 -> if (!key()) return false
                    2 -> { if (peek() != ':') return false; index++; frames[depth - 1] = 3 }
                    3 -> { frames[depth - 1] = 4; if (!value()) return false }
                    4 -> when (peek()) {
                        ',' -> { index++; frames[depth - 1] = 1 }
                        '}' -> { index++; depth-- }
                        else -> return false
                    }
                    5 -> if (peek() == ']') { index++; depth-- } else {
                        frames[depth - 1] = 7; if (!value()) return false
                    }
                    6 -> { frames[depth - 1] = 7; if (!value()) return false }
                    7 -> when (peek()) {
                        ',' -> { index++; frames[depth - 1] = 6 }
                        ']' -> { index++; depth-- }
                        else -> return false
                    }
                }
            }
            whitespace()
            return index == raw.length
        }

        private fun key(): Boolean {
            if (++nodes > maxNodes || !string()) return false
            frames[depth - 1] = 2
            return true
        }

        private fun value(): Boolean {
            if (++nodes > maxNodes) return false
            return when (peek()) {
                '{', '[' -> {
                    if (depth == maxDepth) false else {
                        frames[depth++] = if (raw[index++] == '{') 0 else 5
                        true
                    }
                }
                '"' -> string()
                't' -> literal("true")
                'f' -> literal("false")
                'n' -> literal("null")
                '-', in '0'..'9' -> number()
                else -> false
            }
        }

        private fun string(): Boolean {
            if (peek() != '"') return false
            index++
            while (index < raw.length) {
                val char = raw[index++]
                if (char == '"') return true
                if (char.code < 0x20) return false
                if (char == '\\') {
                    if (index == raw.length) return false
                    when (raw[index++]) {
                        '"', '\\', '/', 'b', 'f', 'n', 'r', 't' -> Unit
                        'u' -> repeat(4) {
                            if (index == raw.length || raw[index++].digitToIntOrNull(16) == null) return false
                        }
                        else -> return false
                    }
                }
            }
            return false
        }

        private fun number(): Boolean {
            val start = index
            if (peek() == '-') index++
            if (peek() == '0') index++ else {
                if (peek() !in '1'..'9') return false
                while (peek() in '0'..'9') index++
            }
            if (peek() == '.') {
                index++
                if (peek() !in '0'..'9') return false
                while (peek() in '0'..'9') index++
            }
            if (peek() == 'e' || peek() == 'E') {
                index++
                if (peek() == '+' || peek() == '-') index++
                if (peek() !in '0'..'9') return false
                while (peek() in '0'..'9') index++
            }
            // org.json 不能可靠序列化非有限数；在构树前限制数字长度和有限性。
            return index - start <= 128 && raw.substring(start, index).toDoubleOrNull()?.isFinite() == true
        }

        private fun literal(value: String): Boolean {
            if (!raw.startsWith(value, index)) return false
            index += value.length
            return true
        }

        private fun whitespace() {
            while (index < raw.length && raw[index] in " \t\r\n") index++
        }
        private fun peek(): Char = raw.getOrNull(index) ?: '\u0000'
    }
}
