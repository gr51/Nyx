// 为会话文档提供可撤销票据，分隔静态素材与校验过摘要的离线脚本。
package app.nyx.nyx.compatibility

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import org.json.JSONArray
import org.json.JSONObject
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.net.URI
import java.security.MessageDigest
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
    val scriptsEnabled: Boolean
    val externalResourcesEnabled: Boolean
    val promptPrefix = "nyx-card:${UUID.randomUUID()}:"
    val hostReadyPrompt = "nyx-card-ready:${UUID.randomUUID()}"
    val backgroundStatusPrompt = "nyx-background:${UUID.randomUUID()}:"
    private val background: CompatibilityBackgroundScripts
    val backgroundRequested get() = background.requested
    private val backgroundScripts: List<ByteArray>
    private var bridgeScript: String
    private var documents: List<CompatibilityDocument>
    private var files: Map<String, ByteArray>
    private var aliases: Map<String, String>
    private var scripts: Map<String, RegisteredScript>
    private var scriptReadPermit = AtomicBoolean(true)
    private class RegisteredScript(val mime: String, val bytes: ByteArray)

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
        val required = setOf("sessionId", "epoch", "generation", "frames", "files", "aliases")
        rejectUnless(input.keys.containsAll(required) && input.keys.all {
            it in required || it in setOf(
                "scriptsEnabled", "externalResourcesEnabled",
                "bridgeScript", "initialState", "scriptAssets", "backgroundScripts",
                CompatibilityBackgroundScripts.PROTOCOL, CompatibilityBackgroundScripts.REVISION,
            )
        })
        rejectUnless(!input.containsKey("scriptsEnabled") || input["scriptsEnabled"] is Boolean)
        scriptsEnabled = input["scriptsEnabled"] == true
        rejectUnless(!input.containsKey("externalResourcesEnabled") || input["externalResourcesEnabled"] is Boolean)
        externalResourcesEnabled = input["externalResourcesEnabled"] == true
        rejectUnless(scriptsEnabled || (!input.containsKey("scriptAssets") && !input.containsKey("backgroundScripts")))
        background = CompatibilityBackgroundScripts(input, scriptsEnabled)
        val rawBackground = if (backgroundRequested) null else input["backgroundScripts"]
        backgroundScripts = if (rawBackground == null) emptyList() else {
            rejectUnless(rawBackground is List<*> && rawBackground.size <= 32, "input_too_large")
            var totalBytes = 0L
            (rawBackground as List<*>).map { item ->
                rejectUnless(item is String && item.length <= MAX_BACKGROUND_SCRIPT_BYTES, "input_too_large")
                val bytes = (item as String).toByteArray(Charsets.UTF_8)
                totalBytes += bytes.size
                rejectUnless(bytes.size <= MAX_BACKGROUND_SCRIPT_BYTES && totalBytes <= MAX_BACKGROUND_TOTAL_BYTES,
                    "input_too_large")
                bytes
            }
        }
        bridgeScript = CompatibilityScriptProtocol.bridgeScript(input["bridgeScript"] ?: "")
        if (input.containsKey("initialState")) {
            rejectUnless(input["initialState"] is Map<*, *>)
            CompatibilityScriptProtocol.json(input["initialState"])
        }
        rejectUnless(!scriptsEnabled || bridgeScript.isNotBlank())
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
        scripts = if (input.containsKey("scriptAssets")) {
            registeredScripts(input["scriptAssets"], aliases.keys, assetBytes)
        } else emptyMap()
    }

    private fun registeredScripts(raw: Any?, mediaAliases: Set<String>, mediaBytes: Long): Map<String, RegisteredScript> {
        val entries = raw as? List<*> ?: throw CompatibilityRejection("invalid_input")
        rejectUnless(entries.size <= 16, "input_too_large")
        val result = mutableMapOf<String, RegisteredScript>()
        val sha256 = MessageDigest.getInstance("SHA-256")
        var totalBytes = 0L
        var totalAliases = 0
        for (rawEntry in entries) {
            val entry = rawEntry as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(entry.keys == scriptKeys)
            val name = entry["name"] as? String ?: throw CompatibilityRejection("invalid_input")
            val type = entry["mime"] as? String ?: throw CompatibilityRejection("invalid_input")
            val version = entry["version"] as? String ?: throw CompatibilityRejection("invalid_input")
            val license = entry["licenseId"] as? String ?: throw CompatibilityRejection("invalid_input")
            val hash = entry["sha256"] as? String ?: throw CompatibilityRejection("invalid_input")
            val rawBytes = entry["bytes"] as? ByteArray ?: throw CompatibilityRejection("invalid_input")
            val urls = entry["aliases"] as? List<*> ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(name.length <= 240 && path.matches(name) && name.endsWith(".js") &&
                type == SCRIPT_MIME && version.length <= 128 && scriptIdentifier.matches(version) &&
                license.length <= 128 && scriptIdentifier.matches(license) &&
                hash.length == 64 && scriptHash.matches(hash) && rawBytes.isNotEmpty())
            totalBytes += rawBytes.size
            // 脚本大小限制已完全移除。
            totalAliases += urls.size
            val bytes = rawBytes.copyOf()
            val expected = ByteArray(32) { hash.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
            rejectUnless(MessageDigest.isEqual(expected, sha256.digest(bytes)))
            val script = RegisteredScript(type, bytes)
            rejectUnless(result.put("$SCRIPT_ORIGIN/assets/$name", script) == null)
            for (rawUrl in urls) {
                val url = rawUrl as? String ?: throw CompatibilityRejection("invalid_input")
                rejectUnless(validScriptAlias(url) && url !in mediaAliases && result.put(url, script) == null)
            }
        }
        return result
    }

    fun matches(input: Map<*, *>): Boolean = input["sessionId"] == sessionId &&
        validInteger(input["epoch"], epoch) && validInteger(input["generation"], generation)

    @Synchronized fun hasDocument(id: String) = documents.any { it.id == id }
    @Synchronized fun frameToken(id: String): Any? = tickets[id]
    @Synchronized fun frameUrl(id: String): String? = tickets[id]?.url
    @Synchronized fun frameDocument(id: String): CompatibilityDocument? = tickets[id]?.document
    @Synchronized fun updateBridgeScript(raw: Any?) {
        val next = CompatibilityScriptProtocol.bridgeScript(raw)
        rejectUnless(!scriptsEnabled || next.isNotBlank())
        bridgeScript = next
    }
    @Synchronized fun revokeFrame(id: String) {
        if (tickets.remove(id) != null) revokeScriptReads()
    }

    private fun revokeScriptReads() {
        scriptReadPermit.set(false)
        scriptReadPermit = AtomicBoolean(true)
    }

    private fun nextUrl(id: String) = "$origin/frame/$id/${++ticketSerial}"

    @Synchronized fun rebuildFrame(id: String): JSONObject {
        val document = documents.firstOrNull { it.id == id } ?: throw CompatibilityRejection("invalid_input")
        val ticket = Ticket(nextUrl(id), document)
        if (tickets.put(id, ticket) != null) revokeScriptReads()
        return document.descriptor(ticket.url)
    }

    /// 整批校验后发布；未变化的票据保留，正文、选中回复或变量变化只重建对应 iframe。
    @Synchronized fun replace(raw: Any?, nextRevision: Long): JSONObject {
        rejectUnless(!closed && nextRevision > revision)
        val next = compatibilityDocuments(raw)
        val retained = next.map { it.id }.toSet()
        var revoked = tickets.keys.retainAll(retained)
        for (document in next) {
            if (tickets[document.id]?.document != document) {
                if (tickets.put(document.id, Ticket(nextUrl(document.id), document)) != null) revoked = true
            }
        }
        if (revoked) revokeScriptReads()
        documents = next
        revision = nextRevision
        return configuration()
    }

    @Synchronized fun configuration(): JSONObject = JSONObject()
        .put("revision", revision).put("scriptsEnabled", scriptsEnabled)
        .put("externalResourcesEnabled", externalResourcesEnabled)
        .put("promptPrefix", if (scriptsEnabled) promptPrefix else "")
        .put("hostReadyPrompt", hostReadyPrompt)
        .put("backgroundStatusPrompt", if (backgroundRequested) backgroundStatusPrompt else "")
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

    @Synchronized fun activateBackground() = if (!closed && backgroundRequested) background.activate(origin) else JSONArray()

    @Synchronized fun backgroundDescriptors() = background.descriptors()

    @Synchronized fun revokeBackground() = background.revoke()

    @Synchronized fun backgroundStatus(
        id: String,
        revision: Long,
        url: String,
        nonce: String,
        mount: Long,
        state: String,
    ) = if (closed) null else background.status(id, revision, url, nonce, mount, state)

    @Synchronized fun allowFrameNavigation(url: String): Boolean = !closed &&
        (tickets.values.any { it.url == url && it.unused.get() } ||
            background.resolve(url)?.let { url == it.url && !it.documentServed } == true)

    // 背景路由保留，不允许错误目的地、过期票据或未知模块落到通用资源匹配。
    private fun serveBackground(url: String, request: WebResourceRequest): WebResourceResponse {
        val ticket = background.resolve(url) ?: return denied()
        if (request.isRedirect || request.requestHeaders.keys.any {
                it.equals("Cookie", ignoreCase = true) || it.equals("Authorization", ignoreCase = true)
            }) return denied()
        val destination = request.requestHeaders.entries
            .firstOrNull { it.key.equals("Sec-Fetch-Dest", ignoreCase = true) }?.value
        if (url == ticket.url) {
            if (ticket.documentServed || (destination != null && destination != "iframe")) return denied()
            ticket.documentServed = true
            return response("text/html", revocableScriptStream(ticket.html().toByteArray(Charsets.UTF_8), ticket.permit), ticket.csp())
        }
        if (!ticket.documentServed || (destination != null && destination != "script")) return denied()
        val bytes = if (url == ticket.bootstrapUrl) {
            if (ticket.bootstrapServed) return denied()
            ticket.bootstrapServed = true
            ticket.bootstrap(origin).toByteArray(Charsets.UTF_8)
        } else {
            if (!ticket.bootstrapServed) return denied()
            ticket.moduleServed = true
            ticket.bytes
        }
        return response(SCRIPT_MIME, revocableScriptStream(bytes, ticket.permit), ticket.csp())
    }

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

    fun serve(request: WebResourceRequest): WebResourceResponse {
        if (request.method != "GET") return denied()
        val url = request.url.toString()
        val externalPolicy: String? = synchronized(this) {
            if (closed) return denied()
            if (request.isForMainFrame) {
                return if (url == page && firstPage.compareAndSet(true, false)) {
                    response("text/html", surfaceHtml.toByteArray(Charsets.UTF_8), hostPolicy)
                } else denied()
            }
            if (url.startsWith("$origin/background/")) return serveBackground(url, request)
            if (url == "$origin/host.js") {
                return response("text/javascript", compatibilityBootstrap(configuration()).toByteArray(Charsets.UTF_8), hostPolicy)
            }
            if (url == "$origin/host.css") {
                return response("text/css", surfaceCss.toByteArray(Charsets.UTF_8), hostPolicy)
            }
            val ticket = tickets.values.firstOrNull { it.url == url }
            if (ticket != null && ticket.unused.compareAndSet(true, false)) {
                val moduleUrls = backgroundScripts.indices.map { "${ticket.url}$BACKGROUND_SUFFIX$it.mjs" }
                val html = if (scriptsEnabled) compatibilityScriptDocument(
                    ticket.document, ticket.url, bridgeScript,
                    if ("nyx/document-v1.css" in files) "$ASSET_ORIGIN/assets/nyx/document-v1.css" else null,
                    moduleUrls,
                ) else ticket.document.html
                return response("text/html", html.toByteArray(Charsets.UTF_8), documentPolicy(moduleUrls))
            }
            val destination = request.requestHeaders.entries
                .firstOrNull { it.key.equals("Sec-Fetch-Dest", ignoreCase = true) }?.value
            val scriptRequest = scriptsEnabled && !request.isRedirect && (destination == null || destination == "script")
            // 和文档位于相同目录以保留相对导入基址；只向当前已消费票据提供登记的模块。
            if (url.startsWith("$origin/frame/") && url.endsWith(".mjs")) {
                val base = url.substringBeforeLast(BACKGROUND_SUFFIX, "")
                val index = url.substringAfterLast(BACKGROUND_SUFFIX).removeSuffix(".mjs").toIntOrNull()
                val bytes = index?.let(backgroundScripts::getOrNull)
                if (!scriptRequest || bytes == null || url != "$base$BACKGROUND_SUFFIX$index.mjs" ||
                    tickets.values.none { it.url == base && !it.unused.get() }) return denied()
                return response(SCRIPT_MIME, revocableScriptStream(bytes, scriptReadPermit), documentPolicy())
            }
            val script = scripts[url]
            if (script != null) {
                if (!scriptRequest || tickets.values.none { !it.unused.get() }) return denied()
                return response(script.mime, revocableScriptStream(script.bytes, scriptReadPermit), documentPolicy())
            }
            val name = resolve(url)
            if (name != null) {
                return response(mime.getValue(name.substringAfterLast('.')), files.getValue(name), documentPolicy())
            }
            // 外链重定向仍逐跳校验；isRedirect 不能误拦 CDN 的合法子资源。
            if (externalResourcesEnabled && !request.isForMainFrame &&
                url.startsWith("https://") && isAllowedExternalUrl(url, request.requestHeaders)) {
                documentPolicy()
            } else null
        }
        if (externalPolicy != null) {
            return fetchExternal(url, externalPolicy) ?: denied()
        }
        return denied()
    }

    private fun isAllowedExternalUrl(url: String, headers: Map<String, String>?): Boolean {
        if (url.length > 16384) return false
        if (headers != null && headers.keys.any {
                it.equals("Cookie", ignoreCase = true) || it.equals("Authorization", ignoreCase = true)
            }) return false
        return try {
            val uri = URI(url)
            val host = uri.host?.lowercase() ?: return false
            uri.scheme == "https" &&
                uri.rawUserInfo == null &&
                !host.endsWith(".invalid") &&
                host != "localhost" &&
                !origin.endsWith("://$host", ignoreCase = true) &&
                !ASSET_ORIGIN.endsWith("://$host", ignoreCase = true) &&
                !SCRIPT_ORIGIN.endsWith("://$host", ignoreCase = true)
        } catch (_: Exception) {
            false
        }
    }

    private fun fetchExternal(url: String, policy: String): WebResourceResponse? {
        val permit = synchronized(this) {
            if (closed || !externalResourcesEnabled) return null
            scriptReadPermit
        }
        synchronized(externalCache) { externalCache[url] }?.let { cached ->
            return response(cached.mimeType, revocableScriptStream(cached.bytes, permit), policy, cacheControl = "public, max-age=3600")
        }
        var currentUrl = url
        for (hop in 0 until 6) {
            if (!permit.get()) return null
            if (!isAllowedExternalUrl(currentUrl, null)) {
                android.util.Log.w("NyxCompatNet", "blocked url host")
                return null
            }
            var conn: java.net.HttpURLConnection? = null
            try {
                conn = (java.net.URL(currentUrl).openConnection() as java.net.HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 12000
                    readTimeout = 25000
                    instanceFollowRedirects = false
                    useCaches = true
                    setRequestProperty(
                        "User-Agent",
                        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36",
                    )
                    setRequestProperty("Accept", "*/*")
                }
                val code = conn.responseCode
                if (code in setOf(301, 302, 303, 307, 308)) {
                    val location = conn.getHeaderField("Location") ?: return null
                    currentUrl = URI(currentUrl).resolve(location).toString()
                    continue
                }
                if (code != 200) {
                    val host = runCatching { URI(currentUrl).host }.getOrNull() ?: "?"
                    android.util.Log.w("NyxCompatNet", "http $code host=$host")
                    return null
                }
                val rawType = conn.contentType?.substringBefore(';')?.trim()?.lowercase()
                    ?: inferExternalMime(currentUrl)
                val allowed = rawType == "text/css" ||
                    rawType == "text/html" ||
                    rawType == "text/javascript" ||
                    rawType == "application/javascript" ||
                    rawType == "application/x-javascript" ||
                    rawType == "application/json" ||
                    rawType == "text/plain" ||
                    rawType == "application/xml" ||
                    rawType == "text/xml" ||
                    rawType.startsWith("image/") ||
                    rawType.startsWith("font/") ||
                    rawType.startsWith("application/font-") ||
                    rawType.startsWith("application/x-font-") ||
                    rawType == "application/vnd.ms-fontobject" ||
                    rawType == "application/octet-stream" ||
                    rawType.startsWith("audio/") ||
                    rawType.startsWith("video/")
                if (!allowed) {
                    val host = runCatching { URI(currentUrl).host }.getOrNull() ?: "?"
                    android.util.Log.w("NyxCompatNet", "disallowed mime=$rawType host=$host")
                    return null
                }
                val maxBytes = 8 * 1024 * 1024
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(8192)
                conn.inputStream.use { input ->
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        if (out.size() + n > maxBytes) return null
                        out.write(buf, 0, n)
                    }
                }
                val bytes = out.toByteArray()
                if (!permit.get()) return null
                val effectiveMime = if (rawType == "text/plain" || rawType == "application/octet-stream") {
                    inferExternalMime(currentUrl).ifEmpty { rawType }
                } else rawType
                if (bytes.size <= 4 * 1024 * 1024) {
                    synchronized(externalCache) {
                        if (externalCache.size >= 128) {
                            val oldest = externalCache.keys.firstOrNull()
                            if (oldest != null) externalCache.remove(oldest)
                        }
                        externalCache[url] = CachedExternalResource(effectiveMime, bytes)
                    }
                }
                return response(effectiveMime, revocableScriptStream(bytes, permit), policy, cacheControl = "public, max-age=3600")
            } catch (err: Exception) {
                val host = runCatching { URI(currentUrl).host }.getOrNull() ?: "?"
                android.util.Log.w("NyxCompatNet", "fetch error host=$host type=${err.javaClass.simpleName}")
                return null
            } finally {
                try { conn?.disconnect() } catch (_: Exception) {}
            }
        }
        return null
    }

    private fun inferExternalMime(rawUrl: String): String {
        val cleanPath = rawUrl.substringBefore('?').substringBefore('#').lowercase()
        return when {
            cleanPath.endsWith(".svg") -> "image/svg+xml"
            cleanPath.endsWith(".woff2") -> "font/woff2"
            cleanPath.endsWith(".woff") -> "font/woff"
            cleanPath.endsWith(".ttf") -> "font/ttf"
            cleanPath.endsWith(".otf") -> "font/otf"
            cleanPath.endsWith(".eot") -> "application/vnd.ms-fontobject"
            cleanPath.endsWith(".css") -> "text/css"
            cleanPath.endsWith(".html") || cleanPath.endsWith(".htm") -> "text/html"
            cleanPath.endsWith(".js") || cleanPath.endsWith(".mjs") ||
                cleanPath.endsWith("/+esm") -> "text/javascript"
            cleanPath.endsWith(".json") -> "application/json"
            cleanPath.endsWith(".png") -> "image/png"
            cleanPath.endsWith(".jpg") || cleanPath.endsWith(".jpeg") -> "image/jpeg"
            cleanPath.endsWith(".webp") -> "image/webp"
            cleanPath.endsWith(".gif") -> "image/gif"
            cleanPath.endsWith(".mp3") -> "audio/mpeg"
            cleanPath.endsWith(".ogg") -> "audio/ogg"
            cleanPath.endsWith(".wav") -> "audio/wav"
            else -> ""
        }
    }

    @Synchronized fun close() {
        closed = true
        background.close()
        tickets.clear()
        documents = emptyList()
        files = emptyMap()
        aliases = emptyMap()
        scripts = emptyMap()
        scriptReadPermit.set(false)
        bridgeScript = ""
    }

    private val commonPolicy = "default-src 'none'; connect-src 'none'; worker-src 'none'; " +
        "object-src 'none'; media-src 'none'; base-uri 'none'; form-action 'none'; " +
        "manifest-src 'none'; webrtc 'block'; "
    private val hostPolicy get() = commonPolicy + "script-src 'self'; style-src 'self'; " +
        "frame-src 'self'; frame-ancestors 'none'"
    // 离线资源仍精确匹配；显式开启外链后允许 HTTPS，eval/blob 仅在脚本与外链同时开启时允许。
    private fun documentPolicy(moduleUrls: List<String> = emptyList()): String {
        val net = if (externalResourcesEnabled) " https:" else ""
        val sources = "'self' $ASSET_ORIGIN " + aliases.keys.joinToString(" ") + net
        val inline = if (scriptsEnabled) "'unsafe-inline'" else "'none'"
        val evalAndBlob = if (scriptsEnabled && externalResourcesEnabled) " 'unsafe-eval' blob:" else ""
        val script = (listOf(inline) + scripts.keys + moduleUrls).joinToString(" ") + evalAndBlob + net
        val sandbox = if (scriptsEnabled) "allow-scripts" else "allow-same-origin"
        val connect = if (externalResourcesEnabled) "https: data: blob:" else "'none'"
        val media = if (externalResourcesEnabled) "https: data: blob:" else "'none'"
        return "default-src 'none'; connect-src $connect; worker-src 'none'; " +
            "object-src 'none'; media-src $media; base-uri 'none'; form-action 'none'; " +
            "manifest-src 'none'; webrtc 'block'; " +
            "script-src $script; script-src-elem $script; style-src 'unsafe-inline' $sources data:; " +
            "img-src $sources data: blob:; font-src $sources data: blob:; frame-src 'none'; child-src 'none'; frame-ancestors 'self'; " +
            "navigate-to 'none'; sandbox $sandbox"
    }

    // WebResourceRequest 没有发起 iframe 的身份；任一文档被撤销时，保守地中止全部未读完的脚本响应。
    private fun revocableScriptStream(bytes: ByteArray, permit: AtomicBoolean): InputStream =
        object : FilterInputStream(bytes.inputStream()) {
            private fun checkPermit() {
                if (!permit.get()) throw IOException("Compatibility script response revoked")
            }

            override fun read(): Int {
                checkPermit()
                return super.read().also { checkPermit() }
            }
            override fun read(buffer: ByteArray): Int = read(buffer, 0, buffer.size)
            override fun read(buffer: ByteArray, offset: Int, count: Int): Int {
                checkPermit()
                return super.read(buffer, offset, count).also { checkPermit() }
            }
            override fun skip(count: Long): Long {
                checkPermit()
                return super.skip(count).also { checkPermit() }
            }
            override fun available(): Int {
                checkPermit()
                return super.available().also { checkPermit() }
            }
        }

    private fun response(
        type: String,
        data: ByteArray,
        policy: String,
        code: Int = 200,
        cacheControl: String = "no-store",
    ) = response(type, data.inputStream(), policy, code, cacheControl)

    private fun response(
        type: String,
        data: InputStream,
        policy: String,
        code: Int = 200,
        cacheControl: String = "no-store",
    ) = WebResourceResponse(
        type,
        if (type.startsWith("text/") || type == "application/javascript" ||
            type == "application/x-javascript" || type == "application/json" ||
            type == "application/xml" || type == "image/svg+xml") "utf-8" else null,
        code,
        if (code == 200) "OK" else "Forbidden",
        mapOf(
            "Content-Security-Policy" to policy, "Cache-Control" to cacheControl,
            "Referrer-Policy" to "no-referrer", "X-Content-Type-Options" to "nosniff",
            "X-DNS-Prefetch-Control" to "off", "Access-Control-Allow-Origin" to "*",
            "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), usb=(), payment=(), display-capture=()",
        ), data,
    )

    private fun denied() = response("text/plain", byteArrayOf(), commonPolicy + "script-src 'none'", 403)

    companion object {
        private class CachedExternalResource(val mimeType: String, val bytes: ByteArray)
        private val externalCache = LinkedHashMap<String, CachedExternalResource>(32, 0.75f, true)
        const val ASSET_ORIGIN = "https://nyx-compat-assets.invalid"
        const val SCRIPT_ORIGIN = "https://nyx-compat-scripts.invalid"
        private const val SCRIPT_MIME = "text/javascript"
        private const val BACKGROUND_SUFFIX = "-background-"
        private const val MAX_BACKGROUND_SCRIPT_BYTES = 16 * 1024 * 1024
        private const val MAX_BACKGROUND_TOTAL_BYTES = 32 * 1024 * 1024
        val identifier = Regex("[A-Za-z0-9_-]{1,128}")
        private val path = Regex("[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*")
        private val aliasPattern = Regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9_./@+-]*")
        private val scriptKeys = setOf("name", "mime", "version", "licenseId", "sha256", "bytes", "aliases")
        private val scriptIdentifier = Regex("[A-Za-z0-9][A-Za-z0-9.+_-]{0,127}")
        private val scriptHash = Regex("[0-9a-f]{64}")
        private val scriptAlias = Regex(
            "https://([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?" +
                "(?:\\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*" +
                "\\.[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?)/([A-Za-z0-9_@+.-]+(?:/[A-Za-z0-9_@+.-]+)*)"
        )
        private val mime = mapOf("css" to "text/css", "png" to "image/png", "jpg" to "image/jpeg",
            "jpeg" to "image/jpeg", "gif" to "image/gif", "webp" to "image/webp",
            "svg" to "image/svg+xml", "ttf" to "font/ttf", "otf" to "font/otf",
            "woff" to "font/woff", "woff2" to "font/woff2")
        private val surfaceHtml = "<!doctype html><html><head><meta name='viewport' " +
            "content='width=device-width,initial-scale=1'><link rel='stylesheet' href='/host.css'>" +
            "</head><body><main id='frames'></main><script src='/host.js'></script></body></html>"
        private val surfaceCss = "html,body{margin:0;background:transparent;width:100%;overflow-x:hidden;overflow-anchor:none}" +
            "main,section{width:100%;min-width:0}main{display:flex;flex-direction:column}" +
            "iframe{display:block;width:100%;border:0;height:1px;overflow:hidden;background-color:transparent}" +
            "iframe[hidden]{display:none}"

        private fun validAlias(url: String): Boolean {
            if (url.length > 512 || !aliasPattern.matches(url)) return false
            return try {
                val uri = URI(url)
                val host = uri.host ?: return false
                host.isNotEmpty() &&
                    !ASSET_ORIGIN.endsWith("://$host", ignoreCase = true) &&
                    !SCRIPT_ORIGIN.endsWith("://$host", ignoreCase = true) &&
                    uri.rawUserInfo == null && uri.port == -1 &&
                    uri.rawQuery == null && uri.rawFragment == null &&
                    uri.path.split('/').none { it == "." || it == ".." }
            } catch (_: Exception) { false }
        }

        private fun validScriptAlias(url: String): Boolean {
            if (url.length > 512) return false
            val match = scriptAlias.matchEntire(url) ?: return false
            val host = match.groupValues[1]
            return host.length <= 253 && "https://$host" != ASSET_ORIGIN && "https://$host" != SCRIPT_ORIGIN &&
                match.groupValues[2].split('/').none { it == "." || it == ".." }
        }

        private fun validInteger(value: Any?, expected: Long): Boolean =
            (value is Int || value is Long) && (value as Number).toLong() == expected
    }
}
