// 校验只读插件包，在独占虚拟源上分发宿主页、入口模块和白名单静态资源。
package app.nyx.nyx.plugins

import android.os.SystemClock
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import app.nyx.nyx.webview.NyxWebAssetRouter
import app.nyx.nyx.webview.NyxWebMessageBridge
import app.nyx.nyx.webview.NyxWebResourceCache
import org.json.JSONObject
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

internal class PluginResources(config: Map<*, *>, sdk: ByteArray? = null) {
    private val assets = PluginAssetPolicy("${UUID.randomUUID()}.invalid")
    val page = assets.page
    val origin = assets.origin
    val documentLeaseId = UUID.randomUUID().toString()
    val scope = JSONObject().apply {
        for (key in listOf("instanceId", "sessionId")) {
            put(key, (config[key] as String).also {
                require(it.isNotBlank() && it.length <= 128 && it.none { char -> char.code < 0x20 || char.code == 0x7f })
            })
        }
        val epoch = config["sessionEpoch"]
        require((epoch is Int || epoch is Long) && (epoch as Number).toLong() in 0..9007199254740991L)
        put("sessionEpoch", epoch)
        val run = config["run"]
        require((run is Int || run is Long) && (run as Number).toLong() in 1..Int.MAX_VALUE.toLong())
        put("run", run.toInt())
    }
    val sessionId = scope.getString("sessionId")
    val epoch = scope.getLong("sessionEpoch")
    val generation = scope.getLong("run")
    val capabilities = (config["capabilities"] as List<*>).toSet().also {
        require(supported.containsAll(it))
    }
    val methods = setOf("plugin.request")
    @Volatile private var hostCurrent: (() -> Boolean)? = null
    @Volatile private var payload: Payload? = buildPayload(config, sdk)
    private val transfers = ConcurrentHashMap<String, TransferEntry>()
    private val transferBytes = AtomicLong(0L)
    private val documentOwner = cache.newOwner("plugin-document-$documentLeaseId")
    // 入口、相对导入和资产准入共用同一路径前缀，避免迁移后全部子资源被旧路径策略拒绝。
    private val router = NyxWebAssetRouter(
        domain = origin.removePrefix("https://"),
        ownerKey = "plugin-assets-$documentLeaseId",
        cache = cache,
        allowResourceRequest = { authorized() && assets.resourceAllowed() },
        resolver = { name ->
            payload?.let { content ->
                when (name) {
                    "boot.js" -> NyxWebResourceCache.Entry("text/javascript", content.boot)
                    PluginAssetPolicy.HOST_SDK -> content.sdk?.let {
                        NyxWebResourceCache.Entry("text/javascript", it)
                    }
                    else -> {
                        val key = name.takeIf { it.startsWith("pkg/") }?.removePrefix("pkg/")
                        val type = key?.let { mime[it.substringAfterLast('.')] }
                        val bytes = content.files[key]
                        if (type != null && bytes != null) {
                            NyxWebResourceCache.Entry(type, bytes)
                        } else {
                            null
                        }
                    }
                }
            }
        },
        resourcePrefix = PluginAssetPolicy.ASSET_PREFIX,
        externalResourcesEnabled = { false },
        allowExternalUrl = { false },
    )

    fun bindHost(isCurrent: () -> Boolean) {
        check(hostCurrent == null && payload != null)
        hostCurrent = isCurrent
    }

    private fun authorized() = payload != null && runCatching { hostCurrent?.invoke() == true }.getOrDefault(false)

    private fun buildPayload(config: Map<*, *>, sdk: ByteArray?): Payload {
        val input = config["files"] as Map<*, *>
        require(input.isNotEmpty())
        val files = input.entries.associate { (name, data) ->
            require(name is String && PluginAssetPolicy.validPath(name))
            require(data is ByteArray)
            name to data.copyOf()
        }
        val entry = (config["entry"] as String).also {
            require(it in files && mime[it.substringAfterLast('.')] == "text/javascript")
        }
        // ABI 2 的门面由可信宿主注入保留文件名，与作者入口沿用同源资源和路径策略。
        val sdkEntry = if ("sdk.invoke" in capabilities) {
            require(sdk != null)
            "${PluginAssetPolicy.ASSET_PREFIX}${PluginAssetPolicy.HOST_SDK}"
        } else null
        val styles = (config["css"] ?: emptyList<String>()) as List<*>
        require(styles.size <= files.size && styles.distinct().size == styles.size)
        val styleLinks = styles.joinToString("") { name ->
            // files 中每个键已通过仅含安全 ASCII 路径字符的白名单。
            require(name is String && name in files && name.endsWith(".css"))
            "<link rel='stylesheet' href='${PluginAssetPolicy.ASSET_PREFIX}pkg/$name'>"
        }
        val boot = pluginBootstrap(
            JSONObject(scope.toString()).apply {
                put("epoch", epoch)
                put("generationId", generation)
                put("documentLeaseId", documentLeaseId)
                put("entry", "${PluginAssetPolicy.ASSET_PREFIX}pkg/$entry")
                put("ui", "ui.render" in capabilities)
                put("chat", "chat.read" in capabilities)
                put("storage", "storage.local" in capabilities)
                put("generation", "chat.generate" in capabilities)
                put("sdk", "sdk.invoke" in capabilities)
                if (sdkEntry != null) put("sdkEntry", sdkEntry)
                // 主线只传批准的只读投影；无 chat.read 时不把投影嵌入任何资源。
                if ("chat.read" in capabilities) {
                    val raw = config["contextJson"] as String
                    require(raw.length <= MAX_CONTEXT_UNITS)
                    // 先扫描严格语法及深度，再构树；字节预算保留原有 UTF-16 长度契约。
                    val context = NyxWebMessageBridge.parseObject(
                        raw,
                        maxBytes = 3 * MAX_CONTEXT_UNITS,
                        maxDepth = 64,
                        maxNodes = MAX_CONTEXT_UNITS,
                    ) ?: throw IllegalArgumentException("invalid_plugin_context")
                    put("context", context)
                }
                if ("storage.local" in capabilities) {
                    val state = config["initialState"] as Map<*, *>
                    require(state.size <= 256 && state.all { (k, v) ->
                        k is String && kvKey.matches(k) && v is String && v.length <= 8192
                    })
                    put("initialState", JSONObject(state).also { require(it.toString().length <= 65536) })
                }
            },
        ).toByteArray(Charsets.UTF_8)
        val html = "<!doctype html><html><head><meta name=viewport content='width=device-width,initial-scale=1'>" +
            styleLinks + "</head><body><main id=panel></main><script src='${PluginAssetPolicy.ASSET_PREFIX}boot.js'></script></body></html>"
        return Payload(files, sdk?.copyOf(), html.toByteArray(Charsets.UTF_8), boot)
    }
    private val policy = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; " +
        "media-src 'self' data: blob:; font-src 'self'; connect-src 'self'; frame-src 'none'; " +
        "worker-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; " +
        "frame-ancestors 'none'; child-src 'none'; " +
        "sandbox allow-scripts allow-same-origin; webrtc 'block'"

    fun revoke() {
        assets.revoke()
        hostCurrent = null
        router.revoke()
        cache.revoke(documentOwner)
        transfers.clear()
        transferBytes.set(0L)
        // 通道回执可能仍引用旧资源对象；撤销后不再由它持有插件字节与启动数据。
        payload = null
    }

    fun registerTransfer(bytes: ByteArray): Pair<String, String>? {
        if (!authorized() || !assets.resourceAllowed() || bytes.isEmpty() ||
            bytes.size.toLong() > MAX_TRANSFER_TOTAL_BYTES) return null
        val now = SystemClock.elapsedRealtime()
        pruneExpiredTransfers(now)
        synchronized(transfers) {
            if (!authorized() || !assets.resourceAllowed()) return null
            if (transfers.size >= MAX_TRANSFER_ENTRIES ||
                transferBytes.get() + bytes.size.toLong() > MAX_TRANSFER_TOTAL_BYTES) {
                return null
            }
            val token = nextTransferToken()
            transfers[token] = TransferEntry(bytes, now + TRANSFER_TTL_MILLIS)
            transferBytes.addAndGet(bytes.size.toLong())
            return token to "$origin$TRANSFER_PREFIX$token"
        }
    }

    fun readTransferChunk(token: String, offset: Int, maxBytes: Int): TransferChunk? {
        if (!authorized() || !assets.resourceAllowed() || offset < 0 || maxBytes <= 0 ||
            !transferTokenPattern.matches(token)) return null
        val now = SystemClock.elapsedRealtime()
        pruneExpiredTransfers(now)
        val entry = transfers[token] ?: return null
        if (entry.expiresAt <= now) {
            if (transfers.remove(token, entry)) transferBytes.addAndGet(-entry.bytes.size.toLong())
            return null
        }
        if (offset >= entry.bytes.size) return null
        val end = minOf(entry.bytes.size, offset + maxBytes)
        val slice = entry.bytes.copyOfRange(offset, end)
        val done = end >= entry.bytes.size
        if (done && transfers.remove(token, entry)) {
            transferBytes.addAndGet(-entry.bytes.size.toLong())
        }
        return TransferChunk(slice, end, done)
    }

    private fun pruneExpiredTransfers(now: Long) {
        for ((token, entry) in transfers) {
            if (entry.expiresAt <= now && transfers.remove(token, entry)) {
                transferBytes.addAndGet(-entry.bytes.size.toLong())
            }
        }
    }

    private fun serveTransfer(request: WebResourceRequest): WebResourceResponse? {
        val uri = request.url
        val path = uri.encodedPath ?: return null
        if (!path.startsWith(TRANSFER_PREFIX)) return null
        if (request.isForMainFrame || request.method != "GET" || !assets.resourceAllowed()) return denied()
        if (uri.scheme != "https" || uri.encodedAuthority != origin.removePrefix("https://") ||
            uri.userInfo != null || uri.port != -1 || uri.encodedQuery != null || uri.encodedFragment != null) {
            return denied()
        }
        val token = path.removePrefix(TRANSFER_PREFIX)
        if (!transferTokenPattern.matches(token)) return denied()
        val now = SystemClock.elapsedRealtime()
        pruneExpiredTransfers(now)
        val entry = transfers.remove(token) ?: return denied()
        transferBytes.addAndGet(-entry.bytes.size.toLong())
        if (entry.expiresAt <= now) return denied()
        return response("application/json", entry.bytes.inputStream(), entry.bytes.size)
    }
    fun startDocument(url: String) = authorized() && assets.start(url)
    fun isDocumentReady() = authorized() && assets.isReady()

    fun matchesDocument(message: JSONObject) = matches(message) &&
        message.opt("documentLeaseId") == documentLeaseId &&
        integer(message.opt("epoch")) == epoch && integer(message.opt("generation")) == generation

    fun transportMessage(message: JSONObject): JSONObject = JSONObject(message.toString()).apply {
        put("sessionId", sessionId)
        put("instanceId", scope.getString("instanceId"))
        put("sessionEpoch", epoch)
        put("run", generation)
        put("epoch", epoch)
        put("generation", generation)
        put("documentLeaseId", documentLeaseId)
    }

    fun matches(message: JSONObject): Boolean = listOf("sessionId", "instanceId").all {
        message.opt(it) == scope.get(it)
    } && integer(message.opt("run")) == generation && integer(message.opt("sessionEpoch")) == epoch

    private fun integer(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    fun serve(request: WebResourceRequest): WebResourceResponse {
        if (!authorized() || request.isRedirect || request.requestHeaders.keys.any {
                it.equals("Cookie", true) || it.equals("Authorization", true) ||
                    it.equals("Proxy-Authorization", true)
            }) return denied()
        serveTransfer(request)?.let { return it }
        val name = assets.asset(request.url.toString(), request.method, request.isForMainFrame, false)
            ?: return denied()
        val content = payload ?: return denied()
        if (name == "panel") {
            val document = cache.open(documentOwner, "panel", { authorized() && assets.resourceAllowed() }) {
                NyxWebResourceCache.Source("text/html", content.panel.inputStream(), content.panel.size.toLong())
            } ?: return denied()
            return response("text/html", document.input, content.panel.size)
        }
        // 将原始请求交给共享路由，继续校验主帧、方法、凭据、重定向及精确路径。
        return router.shouldInterceptRequest(request)
    }

    private fun response(type: String, input: java.io.InputStream, size: Int, code: Int = 200) = WebResourceResponse(
        type, if (type.startsWith("text/") || type == "application/json") "utf-8" else null, code, if (code == 200) "OK" else "Forbidden",
        mapOf("Content-Security-Policy" to policy, "Cache-Control" to "no-store", "Referrer-Policy" to "no-referrer",
            "X-Content-Type-Options" to "nosniff", "X-DNS-Prefetch-Control" to "off",
            "X-Frame-Options" to "DENY", "Cross-Origin-Resource-Policy" to "same-origin",
            "Content-Length" to size.toString(),
            "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), usb=(), payment=(), display-capture=()"),
        input,
    )
    fun denied() = response("text/plain", byteArrayOf().inputStream(), 0, 403)

    internal class TransferChunk(
        val bytes: ByteArray,
        val nextOffset: Int,
        val done: Boolean,
    )

    private class TransferEntry(
        val bytes: ByteArray,
        val expiresAt: Long,
    )

    private class Payload(
        val files: Map<String, ByteArray>,
        val sdk: ByteArray?,
        val panel: ByteArray,
        val boot: ByteArray,
    )

    companion object {
        private const val MAX_CONTEXT_UNITS = 262144
        const val TRANSFER_PREFIX = "/_nyx-transfer/"
        private const val MAX_TRANSFER_ENTRIES = 8
        private const val MAX_TRANSFER_TOTAL_BYTES = 32L * 1024L * 1024L
        private const val TRANSFER_TTL_MILLIS = 30_000L
        private const val HEX_DIGITS = "0123456789abcdef"
        private val transferTokenPattern = Regex("[0-9a-f]{32}")
        private val secureRandom = SecureRandom()

        private fun nextTransferToken(): String {
            val random = ByteArray(16)
            secureRandom.nextBytes(random)
            return buildString(32) {
                for (byte in random) {
                    val unsigned = byte.toInt() and 0xff
                    append(HEX_DIGITS[unsigned ushr 4])
                    append(HEX_DIGITS[unsigned and 0x0f])
                }
            }
        }
        // 与卡片共用进程级字节和在途预算，owner 对象仍按独立文档隔离缓存及已打开的流。
        private val cache = NyxWebResourceCache.shared
        val kvKey = Regex("[A-Za-z0-9_.-]{1,128}")
        // sdk.invoke 仅表示可信宿主已接通 ABI 2 传输，具体领域权限仍由 Dart 逐次裁决。
        private val supported = setOf<Any?>("ui.render", "storage.local", "chat.read", "chat.generate", "sdk.invoke")
        private val mime = mapOf(
            "js" to "text/javascript",
            "mjs" to "text/javascript",
            "css" to "text/css",
            "png" to "image/png",
            "jpg" to "image/jpeg",
            "jpeg" to "image/jpeg",
            "webp" to "image/webp",
            "gif" to "image/gif",
            "svg" to "image/svg+xml",
            "woff" to "font/woff",
            "woff2" to "font/woff2",
            "mp3" to "audio/mpeg",
            "ogg" to "audio/ogg",
            "wav" to "audio/wav",
            "m4a" to "audio/mp4",
            "webm" to "audio/webm",
        )
    }
}
