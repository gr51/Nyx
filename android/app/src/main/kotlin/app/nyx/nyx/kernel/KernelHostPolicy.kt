// 约束可信内核的会话作用域、唯一运行租约、异步槽和精确本地资产路由。
package app.nyx.nyx.kernel

import java.net.URI
import java.io.ByteArrayOutputStream
import java.io.InputStream

// 先完成有界读取再创建响应，避免 WebView 持有未关闭的资产流或读取超限文件。
internal fun readKernelAsset(stream: InputStream): ByteArray {
    val output = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        val count = stream.read(buffer, 0, minOf(buffer.size, MAX_KERNEL_ASSET_BYTES - output.size() + 1))
        if (count < 0) return output.toByteArray()
        if (count == 0 || output.size() + count > MAX_KERNEL_ASSET_BYTES) throw KernelHostRejection("limit")
        output.write(buffer, 0, count)
    }
}

internal const val MAX_KERNEL_ASSET_BYTES = 4 * 1024 * 1024

internal class KernelHostRejection(val code: String) : RuntimeException("Kernel rejected")

internal data class KernelScope(val sessionId: String, val epoch: Long, val frameId: String) {
    fun envelope() = mapOf("sessionId" to sessionId, "epoch" to epoch, "frameId" to frameId)
    fun matches(input: Map<*, *>) = input["sessionId"] == sessionId &&
        integer(input["epoch"]) == epoch && input["frameId"] == frameId

    companion object {
        fun integer(value: Any?): Long? = when (value) {
            is Int -> value.toLong()
            is Long -> value
            else -> null
        }
        fun parse(input: Map<*, *>): KernelScope {
            val session = input["sessionId"] as? String ?: throw KernelHostRejection("invalid")
            val frame = input["frameId"] as? String ?: throw KernelHostRejection("invalid")
            val epoch = integer(input["epoch"]) ?: throw KernelHostRejection("invalid")
            if (!Regex("session-[a-z0-9-]{1,96}").matches(session) ||
                !Regex("f:[a-f0-9]{48}").matches(frame) || epoch !in 0..9007199254740991L) {
                throw KernelHostRejection("invalid")
            }
            return KernelScope(session, epoch, frame)
        }
    }
}

internal class KernelOwnerLeases {
    private val owners = mutableMapOf<String, Any>()
    @Synchronized fun claim(sessionId: String, run: Any): Boolean {
        if (owners.containsKey(sessionId)) {
            return false
        }
        owners[sessionId] = run
        return true
    }
    @Synchronized fun release(sessionId: String, run: Any) {
        if (owners[sessionId] === run) {
            owners.remove(sessionId)
        }
    }
}

// Activity 生命周期门闩只允许 resumed 状态启动或继续持有内核运行。
internal class KernelActivityGate(initiallyActive: Boolean) {
    @Volatile private var active = initiallyActive
    fun isActive() = active
    @Synchronized fun resume() { active = true }
    @Synchronized fun suspend() { active = false }
}

// Native bridge callbacks are one-shot; closing drains them so late replies cannot reach JS.
internal class KernelReplyRegistry<T>(private val capacity: Int) {
    private val pending = mutableMapOf<Any, T>()
    private var closed = false

    @Synchronized fun add(key: Any, value: T): Boolean {
        if (closed || pending.size >= capacity || pending.containsKey(key)) return false
        pending[key] = value
        return true
    }

    @Synchronized fun take(key: Any): T? = if (closed) null else pending.remove(key)

    @Synchronized fun drain(): List<T> {
        closed = true
        val values = pending.values.toList()
        pending.clear()
        return values
    }
}

// Run-local asynchronous send slots fail closed at capacity and expire by unique key.
internal class KernelSendDeadlines<K>(private val capacity: Int) {
    private val active = mutableSetOf<K>()
    @Synchronized fun begin(key: K): Boolean =
        if (active.size >= capacity || !active.add(key)) false else true
    @Synchronized fun complete(key: K): Boolean = active.remove(key)
    @Synchronized fun expire(key: K): Boolean = active.remove(key)
    @Synchronized fun drain(): List<K> = active.toList().also { active.clear() }
    @Synchronized fun size() = active.size
}

// 每个原生 view 只能绑定一个会话，关闭后仅能以递增 epoch 和全新 frame 重建。
internal class KernelRunHistory {
    private var sessionId: String? = null
    private var epoch = -1L
    private val frames = mutableSetOf<String>()
    fun accept(scope: KernelScope) {
        if ((sessionId != null && sessionId != scope.sessionId) || scope.epoch <= epoch ||
            frames.contains(scope.frameId)) {
            throw KernelHostRejection("stale")
        }
        if (frames.size >= 4096) {
            throw KernelHostRejection("limit")
        }
        sessionId = scope.sessionId
        epoch = scope.epoch
        frames.add(scope.frameId)
    }
}

internal class KernelAssetPolicy(val host: String) {
    val page = "https://$host/bootstrap.html"
    fun asset(url: String, method: String, mainFrame: Boolean, hasCookie: Boolean): String? {
        if (method != "GET" || hasCookie || url.length > 512) {
            return null
        }
        val uri = try { URI(url) } catch (_: Exception) { return null }
        if (uri.scheme != "https" || uri.rawAuthority != host || uri.host != host ||
            uri.port != -1 || uri.rawUserInfo != null || uri.rawQuery != null || uri.rawFragment != null) {
            return null
        }
        val name = when (uri.rawPath) {
            "/bootstrap.html" -> "bootstrap.html"
            "/kernel_bootstrap.mjs" -> "kernel_bootstrap.mjs"
            "/kernel_bootstrap_host.mjs" -> "kernel_bootstrap_host.mjs"
            "/kernel_v1.mjs" -> "kernel_v1.mjs"
            "/kernel_protocol.mjs" -> "kernel_protocol.mjs"
            "/kernel_events.mjs" -> "kernel_events.mjs"
            "/kernel_resource_api.mjs" -> "kernel_resource_api.mjs"
            "/kernel_generation_api.mjs" -> "kernel_generation_api.mjs"
            else -> return null
        }
        if ((name == "bootstrap.html") != mainFrame) {
            return null
        }
        return name
    }

    companion object {
        const val CSP = "default-src 'none'; script-src 'self'; connect-src 'none'; " +
            "frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; " +
            "base-uri 'none'; form-action 'none'; frame-ancestors 'none'; navigate-to 'none'"
        val features = setOf(
            "state.v1", "chat.read.v1", "vars.v1", "events.v1",
            "resources.read.v1", "macros.read.v1", "slash.read.v1", "helper.version.v1"
        )
        fun capabilities(value: Any?): List<String> {
            val input = value as? List<*> ?: throw KernelHostRejection("invalid")
            if (input.size > features.size || input.any { it !is String || it !in features } ||
                input.toSet().size != input.size || "state.v1" !in input ||
                ("vars.v1" in input && "chat.read.v1" !in input) ||
                ("macros.read.v1" in input && "resources.read.v1" !in input) ||
                ("slash.read.v1" in input && "macros.read.v1" !in input)) {
                throw KernelHostRejection("invalid")
            }
            return input.map { it as String }.sorted()
        }
    }
}
