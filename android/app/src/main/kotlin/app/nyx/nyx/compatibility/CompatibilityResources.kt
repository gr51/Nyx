// 提供单会话文档、已登记离线资源和一次性 iframe 票据的安全映射。
// 为单会话兼容面提供可撤销文档票据和精确离线资源映射，任何未登记请求均拒绝。
package app.nyx.nyx.compatibility

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class CompatibilityRejection(val code: String) : Exception("Compatibility operation rejected")

internal fun rejectUnless(condition: Boolean, code: String = "invalid_input") {
    if (!condition) throw CompatibilityRejection(code)
}

internal class CompatibilityResources(input: Map<*, *>) {
    val origin = "https://${UUID.randomUUID()}.invalid"
    val page = "$origin/surface"
    val sessionId: String
    val epoch: Long
    val generation: Long
    val scope: Map<String, Any>
    private var documents: List<CompatibilityDocument>
    private var files: Map<String, ByteArray>
    private var aliases: Map<String, String>
    private class Ticket(val url: String, val document: CompatibilityDocument) {
        val unused = AtomicBoolean(true)
    }
    private val tickets = mutableMapOf<String, Ticket>()
    var revision = 1L
        private set
    private var ticketSerial = 0L
    private var closed = false
    private val firstPage = AtomicBoolean(true)

    init {
        rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "frames", "files", "aliases"))
        sessionId = (input["sessionId"] as? String)?.also { rejectUnless(identifier.matches(it)) }
            ?: throw CompatibilityRejection("invalid_input")
        epoch = compatibilityInteger(input["epoch"], 0)
        generation = compatibilityInteger(input["generation"], 1)
        scope = mapOf("sessionId" to sessionId, "epoch" to epoch, "generation" to generation)
        documents = compatibilityDocuments(input["frames"])
        documents.forEach { tickets[it.id] = Ticket(nextUrl(it.id), it) }
        val rawFiles = input["files"] as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
        rejectUnless(rawFiles.size <= 64, "input_too_large")
        var assetBytes = 0L
        files = rawFiles.entries.associate { (name, value) ->
            rejectUnless(name is String && name.length <= 240 && path.matches(name) &&
                mime.containsKey(name.substringAfterLast('.')))
            rejectUnless(value is ByteArray)
            val bytes = value as ByteArray
            assetBytes += bytes.size
            rejectUnless(bytes.size <= 524288 && assetBytes <= 4194304, "input_too_large")
            (name as String) to bytes.copyOf()
        }
        val rawAliases = input["aliases"] as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
        rejectUnless(rawAliases.size <= 64, "input_too_large")
        aliases = rawAliases.entries.associate { (url, name) ->
            rejectUnless(url is String && validAlias(url) && name is String && name in files)
            (url as String) to (name as String)
        }
    }

    fun matches(input: Map<*, *>): Boolean = input["sessionId"] == sessionId &&
        validInteger(input["epoch"], epoch) && validInteger(input["generation"], generation)

    @Synchronized fun hasDocument(id: String) = documents.any { it.id == id }
    @Synchronized fun frameToken(id: String): Any? = tickets[id]
    @Synchronized fun frameUrl(id: String): String? = tickets[id]?.url
    @Synchronized fun revokeFrame(id: String) { tickets.remove(id) }

    private fun nextUrl(id: String) = "$origin/frame/$id/${++ticketSerial}"

    @Synchronized fun rebuildFrame(id: String): JSONObject {
        val document = documents.firstOrNull { it.id == id } ?: throw CompatibilityRejection("invalid_input")
        val ticket = Ticket(nextUrl(id), document)
        tickets[id] = ticket
        return document.descriptor(ticket.url)
    }

    /// 整批校验后发布；未变化的票据保留，正文、选中回复或变量变化只重建对应 iframe。
    @Synchronized fun replace(raw: Any?, nextRevision: Long): JSONObject {
        rejectUnless(!closed && nextRevision > revision)
        val next = compatibilityDocuments(raw)
        val retained = next.map { it.id }.toSet()
        tickets.keys.retainAll(retained)
        for (document in next) {
            if (tickets[document.id]?.document != document) {
                tickets[document.id] = Ticket(nextUrl(document.id), document)
            }
        }
        documents = next
        revision = nextRevision
        return configuration()
    }

    @Synchronized fun configuration(): JSONObject = JSONObject()
        .put("revision", revision)
        .put("frames", JSONArray().apply {
            for (document in documents) {
                tickets[document.id]?.let { put(document.descriptor(it.url)) }
            }
        })
        .put("assets", JSONArray().apply {
            for (name in files.keys) {
                put("$origin/assets/$name")
                put("$ASSET_ORIGIN/assets/$name")
            }
            aliases.keys.forEach { put(it) }
        })
        .put("stylesheet", if ("nyx/document-v1.css" in files)
            "$ASSET_ORIGIN/assets/nyx/document-v1.css" else JSONObject.NULL)

    @Synchronized fun allowFrameNavigation(url: String): Boolean =
        !closed && tickets.values.any { it.url == url && it.unused.get() }

    /// 精确匹配，不规范化查询串、百分号或点段；没有通配域、文件地址或网络回退。
    private fun resolve(url: String): String? {
        if (url.length > 512) return null
        val name = when {
            url.startsWith("$origin/assets/") -> url.removePrefix("$origin/assets/")
            url.startsWith("$ASSET_ORIGIN/assets/") -> url.removePrefix("$ASSET_ORIGIN/assets/")
            else -> aliases[url]
        }
        return name?.takeIf { it in files }
    }

    @Synchronized fun serve(request: WebResourceRequest): WebResourceResponse {
        if (closed || request.method != "GET") return denied()
        val url = request.url.toString()
        if (request.isForMainFrame) {
            return if (url == page && firstPage.compareAndSet(true, false)) {
                response("text/html", surfaceHtml.toByteArray(Charsets.UTF_8), hostPolicy)
            } else denied()
        }
        if (url == "$origin/host.js") {
            return response("text/javascript", compatibilityBootstrap(configuration()).toByteArray(Charsets.UTF_8), hostPolicy)
        }
        if (url == "$origin/host.css") {
            return response("text/css", surfaceCss.toByteArray(Charsets.UTF_8), hostPolicy)
        }
        val ticket = tickets.values.firstOrNull { it.url == url }
        if (ticket != null && ticket.unused.compareAndSet(true, false)) {
            return response("text/html", ticket.document.html.toByteArray(Charsets.UTF_8), documentPolicy)
        }
        val name = resolve(url) ?: return denied()
        return response(mime.getValue(name.substringAfterLast('.')), files.getValue(name), documentPolicy)
    }

    @Synchronized fun close() {
        closed = true
        tickets.clear()
        documents = emptyList()
        files = emptyMap()
        aliases = emptyMap()
    }

    private val commonPolicy = "default-src 'none'; connect-src 'none'; worker-src 'none'; " +
        "object-src 'none'; media-src 'none'; base-uri 'none'; form-action 'none'; " +
        "manifest-src 'none'; webrtc 'block'; "
    private val hostPolicy get() = commonPolicy + "script-src 'self'; style-src 'self'; " +
        "frame-src 'self'; frame-ancestors 'none'"
    // 双重隔离：没有 allow-scripts；即使文档写自己的 CSP，也只能进一步收紧响应策略。
    private val documentPolicy get(): String {
        val sources = "'self' $ASSET_ORIGIN " + aliases.keys.joinToString(" ")
        return commonPolicy + "script-src 'none'; style-src 'unsafe-inline' $sources; " +
            "img-src $sources; font-src $sources; frame-src 'none'; frame-ancestors 'self'; " +
            "sandbox allow-same-origin"
    }

    private fun response(type: String, data: ByteArray, policy: String, code: Int = 200) = WebResourceResponse(
        type, if (type.startsWith("text/")) "utf-8" else null, code,
        if (code == 200) "OK" else "Forbidden",
        mapOf(
            "Content-Security-Policy" to policy, "Cache-Control" to "no-store",
            "Referrer-Policy" to "no-referrer", "X-Content-Type-Options" to "nosniff",
            "X-DNS-Prefetch-Control" to "off", "Access-Control-Allow-Origin" to origin,
            "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), usb=(), payment=(), display-capture=()",
        ), data.inputStream(),
    )

    private fun denied() = response("text/plain", byteArrayOf(), commonPolicy + "script-src 'none'", 403)

    companion object {
        const val ASSET_ORIGIN = "https://nyx-compat-assets.invalid"
        val identifier = Regex("[A-Za-z0-9_-]{1,128}")
        private val path = Regex("[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*")
        private val aliasPattern = Regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9_./@+-]*")
        private val mime = mapOf("css" to "text/css", "png" to "image/png", "jpg" to "image/jpeg",
            "jpeg" to "image/jpeg", "gif" to "image/gif", "webp" to "image/webp",
            "woff" to "font/woff", "woff2" to "font/woff2")
        private val surfaceHtml = "<!doctype html><html><head><meta name='viewport' " +
            "content='width=device-width,initial-scale=1'><link rel='stylesheet' href='/host.css'>" +
            "</head><body><main id='frames'></main><script src='/host.js'></script></body></html>"
        private val surfaceCss = "html,body{margin:0;background:transparent;width:100%;overflow-x:hidden;overflow-anchor:none}" +
            "main,section{width:100%;min-width:0}iframe{display:block;width:100%;border:0;height:1px;overflow:hidden}"

        private fun validAlias(url: String): Boolean {
            if (url.length > 512 || !aliasPattern.matches(url) || url.startsWith("$ASSET_ORIGIN/")) return false
            return try {
                val uri = URI(url)
                !uri.host.isNullOrEmpty() && uri.rawUserInfo == null && uri.port == -1 &&
                    uri.rawQuery == null && uri.rawFragment == null &&
                    uri.path.split('/').none { it == "." || it == ".." }
            } catch (_: Exception) { false }
        }

        private fun validInteger(value: Any?, expected: Long): Boolean =
            (value is Int || value is Long) && (value as Number).toLong() == expected
    }
}
