// 校验独立兼容面的有界输入，仅在虚拟 HTTPS 源上提供内存文档和静态资产。
package app.nyx.nyx.compatibility

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

internal class CompatibilityRejection(val code: String) : Exception("Compatibility operation rejected")

internal fun rejectUnless(condition: Boolean, code: String = "invalid_input") {
    if (!condition) {
        throw CompatibilityRejection(code)
    }
}

internal class CompatibilityResources(input: Map<*, *>) {
    val origin = "https://${UUID.randomUUID()}.invalid"
    val page = "$origin/surface"
    val sessionId: String
    val epoch: Long
    val generation: Long
    val scope: Map<String, Any>
    private val documents: Map<String, String>
    private val files: Map<String, ByteArray>
    private val aliases: Map<String, String>
    private class Ticket(val url: String) {
        val unused = AtomicBoolean(true)
    }
    private val tickets = ConcurrentHashMap<String, Ticket>()
    private var revision = 0L // 仅 UI 线程修改；请求线程只读取不可变 Ticket。
    private val firstPage = AtomicBoolean(true)

    init {
        rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "frames", "files", "aliases"))
        sessionId = (input["sessionId"] as? String)?.also {
            rejectUnless(identifier.matches(it))
        } ?: throw CompatibilityRejection("invalid_input")
        epoch = integer(input["epoch"], 0)
        generation = integer(input["generation"], 1)
        scope = mapOf("sessionId" to sessionId, "epoch" to epoch, "generation" to generation)

        val frames = input["frames"] as? List<*> ?: throw CompatibilityRejection("invalid_input")
        rejectUnless(frames.size <= 16, "input_too_large")
        var documentBytes = 0L
        documents = frames.associate { entry ->
            val frame = entry as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(frame.keys == setOf("id", "document"))
            val id = frame["id"] as? String ?: throw CompatibilityRejection("invalid_input")
            val document = frame["document"] as? String ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(identifier.matches(id))
            rejectUnless(document.length <= 262144, "input_too_large")
            val size = document.toByteArray(Charsets.UTF_8).size
            documentBytes += size
            rejectUnless(size <= 262144 && documentBytes <= 1048576, "input_too_large")
            // Dart 检测不是安全边界；原生仍只接受完整根文档，真正隔离由响应 CSP 负责。
            rejectUnless(completeStart.containsMatchIn(document.trim()) &&
                completeEnd.containsMatchIn(document.trim()) && bodyOrHead.containsMatchIn(document))
            id to document
        }
        rejectUnless(documents.size == frames.size)
        for (id in documents.keys) {
            tickets[id] = Ticket("$origin/frame/$id/0")
        }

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

    fun hasDocument(id: String) = id in documents

    fun frameToken(id: String): Any? = tickets[id]

    fun revokeFrame(id: String) {
        tickets.remove(id)
    }

    fun rebuildFrame(id: String): String {
        rejectUnless(id in documents)
        val url = "$origin/frame/$id/${++revision}"
        tickets[id] = Ticket(url)
        return url
    }

    fun allowFrameNavigation(url: String): Boolean =
        tickets.values.any { it.url == url && it.unused.get() }

    fun serve(request: WebResourceRequest): WebResourceResponse {
        val url = request.url.toString()
        if (request.method != "GET") {
            return denied()
        }
        if (request.isForMainFrame) {
            return if (url == page && firstPage.compareAndSet(true, false)) {
                response("text/html", surfaceHtml.toByteArray(), hostPolicy)
            } else {
                denied()
            }
        }
        if (url == "$origin/host.js") {
            val config = JSONObject().put("frames", JSONArray().apply {
                for (id in documents.keys) {
                    put(JSONObject().put("id", id).put("url", "$origin/frame/$id/0"))
                }
            })
            return response("text/javascript", compatibilityBootstrap(config).toByteArray(), hostPolicy)
        }
        if (url == "$origin/host.css") {
            return response("text/css", surfaceCss.toByteArray(), hostPolicy)
        }
        val ticket = tickets.entries.firstOrNull { it.value.url == url }
        if (ticket != null && ticket.value.unused.compareAndSet(true, false)) {
            val document = documents.getValue(ticket.key)
            return response("text/html", document.toByteArray(Charsets.UTF_8), documentPolicy)
        }
        val name = when {
            url.startsWith("$origin/assets/") -> url.removePrefix("$origin/assets/")
            url.startsWith("$ASSET_ORIGIN/assets/") -> url.removePrefix("$ASSET_ORIGIN/assets/")
            else -> aliases[url]
        }
        val assetName = name ?: return denied()
        val data = files[assetName] ?: return denied()
        val type = mime[assetName.substringAfterLast('.')] ?: return denied()
        return response(type, data, documentPolicy)
    }

    private val commonPolicy = "default-src 'none'; connect-src 'none'; worker-src 'none'; " +
        "object-src 'none'; media-src 'none'; base-uri 'none'; form-action 'none'; " +
        "manifest-src 'none'; webrtc 'block'; "
    private val hostPolicy get() = commonPolicy + "script-src 'self'; style-src 'self'; " +
        "frame-src 'self'; frame-ancestors 'none'"
    // 仅宿主脚本可运行。卡片文档脚本、事件属性、嵌套 frame 及导航均无执行授权。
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
            "Content-Security-Policy" to policy,
            "Cache-Control" to "no-store",
            "Referrer-Policy" to "no-referrer",
            "X-Content-Type-Options" to "nosniff",
            "X-DNS-Prefetch-Control" to "off",
            "Access-Control-Allow-Origin" to origin,
            "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), usb=(), payment=(), display-capture=()",
        ), data.inputStream(),
    )

    private fun denied() = response("text/plain", byteArrayOf(), commonPolicy + "script-src 'none'", 403)

    companion object {
        const val ASSET_ORIGIN = "https://nyx-compat-assets.invalid"
        val identifier = Regex("[A-Za-z0-9_-]{1,128}")
        private val path = Regex("[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*")
        private val aliasPattern = Regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9_./@+-]*")
        private val completeStart = Regex("^(?:<!doctype\\s+html\\s*>\\s*)?<html(?:\\s[^<>]*)?>", RegexOption.IGNORE_CASE)
        private val completeEnd = Regex("</html\\s*>$", RegexOption.IGNORE_CASE)
        private val bodyOrHead = Regex("<(?:head|body)(?:\\s[^<>]*)?>", RegexOption.IGNORE_CASE)
        private val mime = mapOf("css" to "text/css", "png" to "image/png", "jpg" to "image/jpeg",
            "jpeg" to "image/jpeg", "gif" to "image/gif", "webp" to "image/webp",
            "woff" to "font/woff", "woff2" to "font/woff2")
        private val surfaceHtml = "<!doctype html><html><head><meta name='viewport' " +
            "content='width=device-width,initial-scale=1'><link rel='stylesheet' href='/host.css'>" +
            "</head><body><main id='frames'></main><script src='/host.js'></script></body></html>"
        private val surfaceCss = "html,body{margin:0;background:transparent}main{width:100%}" +
            "iframe{display:block;width:100%;border:0;height:1px;overflow:hidden}"

        private fun validAlias(url: String): Boolean {
            if (url.length > 512 || !aliasPattern.matches(url) || url.startsWith("$ASSET_ORIGIN/")) {
                return false
            }
            return try {
                val uri = URI(url)
                !uri.host.isNullOrEmpty() && uri.rawUserInfo == null && uri.port == -1 &&
                    uri.rawQuery == null && uri.rawFragment == null &&
                    uri.path.split('/').none { it == "." || it == ".." }
            } catch (_: Exception) {
                false
            }
        }

        private fun integer(value: Any?, minimum: Long): Long {
            rejectUnless(value is Int || value is Long)
            return (value as Number).toLong().also { rejectUnless(it in minimum..9007199254740991L) }
        }

        private fun validInteger(value: Any?, expected: Long): Boolean =
            (value is Int || value is Long) && (value as Number).toLong() == expected
    }
}
