// 将会话授权资源挂载至受控 HTTPS 虚拟域，并通过同一字节预算代理显式获准的外网子资源。
package app.nyx.nyx.webview

import android.net.Uri
import android.util.Log
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import androidx.webkit.WebViewAssetLoader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.security.MessageDigest
import java.util.Locale
import java.util.zip.GZIPInputStream

/** 每次会话、授权或文档代际变更创建新实例；resolver 捕获该代快照，不读取可切换的全局状态。 */
internal class NyxWebAssetRouter(
    domain: String,
    ownerKey: String,
    private val cache: NyxWebResourceCache,
    private val allowResourceRequest: () -> Boolean,
    private val resolver: (String) -> NyxWebResourceCache.Entry?,
    private val resourcePrefix: String = DEFAULT_RESOURCE_PREFIX,
    private val streamResolver: ((String) -> NyxWebResourceCache.Source?)? = null,
    private val externalResourcesEnabled: () -> Boolean = { false },
    private val allowExternalUrl: (String) -> Boolean = { false },
) {
    val origin: String
    private val owner = cache.newOwner(ownerKey)
    // loader 不外露，防止绕过原始路径、query、端口与授权检查调用 handler。
    private val loader: WebViewAssetLoader
    @Volatile private var revoked = false

    init {
        require(validDomain(domain) && (domain.endsWith(".invalid") ||
            domain == "appassets.androidplatform.net" || domain.endsWith(".appassets.androidplatform.net")))
        require(resourcePrefix.length > 2 && resourcePrefix.startsWith('/') && resourcePrefix.endsWith('/') &&
            validRelativePath(resourcePrefix.substring(1, resourcePrefix.length - 1)))
        origin = "https://$domain"
        loader = WebViewAssetLoader.Builder()
            .setDomain(domain)
            .setHttpAllowed(false)
            .addPathHandler(resourcePrefix) { path -> handlePath(path) }
            .build()
    }

    /**
     * 两类宿主的静态子资源入口；文档、frame 票据和授权仍由消费者先行处理。
     * 永不返回 null，未知 URL、未启外网和解析失败不会回落到 WebView 自行联网。
     */
    fun shouldInterceptRequest(
        request: WebResourceRequest,
        responseHeaders: Map<String, String> = emptyMap(),
    ): WebResourceResponse {
        if (!authorized() || request.method != "GET" || request.isForMainFrame || request.isRedirect ||
            request.requestHeaders.keys.any {
                it.equals("Cookie", true) || it.equals("Authorization", true) ||
                    it.equals("Proxy-Authorization", true)
            }) return denied()
        val local = localPath(request.url)
        if (local != null) return localResponse(request.url, responseHeaders)
        if (request.requestHeaders.keys.any { it.equals("Range", true) }) return denied()
        // 非 https 页面（例如不透明 sandbox 的 null origin）不能直接携带虚拟源子资源；
        // 仍在当前主帧准入闭包内接受对精确 assets URL 的外网请求。
        if (request.url.scheme != "https") return denied()
        if (request.url.host == origin.removePrefix("https://")) return denied()
        return externalResponse(request.url.toString(), responseHeaders)
    }

    /** URI 入口仅提供精确本地资源；外网须经完整请求入口核对方法、主帧与请求头。 */
    fun shouldInterceptRequest(uri: Uri): WebResourceResponse {
        if (!authorized() || localPath(uri) == null) return denied()
        return localResponse(uri, emptyMap())
    }

    /** 撤销后已有流也停止读取；下一代必须创建新 router，不能重新激活旧实例。 */
    fun revoke() {
        revoked = true
        cache.revoke(owner)
    }

    private fun localResponse(uri: Uri, headers: Map<String, String>): WebResourceResponse {
        val result = loader.shouldInterceptRequest(uri) ?: return denied()
        if (!authorized()) {
            result.data?.close()
            return denied()
        }
        result.responseHeaders = headers + (result.responseHeaders ?: emptyMap())
        return result
    }

    // WebViewAssetLoader 传入的是已解码路径，不能在这里二次解码。
    private fun handlePath(path: String): WebResourceResponse {
        if (!authorized() || !validRelativePath(path)) return denied()
        val asset = cache.open(owner, "local/${sha256(path)}", ::authorized, waitForBudgetMillis = 2_000) {
            val sourceResolver = streamResolver
            if (sourceResolver != null) sourceResolver(path)
            else resolver(path)?.let { NyxWebResourceCache.Source(it.mimeType, it.bytes.inputStream(), it.bytes.size.toLong()) }
        } ?: return denied()
        return response(asset)
    }

    private fun externalResponse(url: String, headers: Map<String, String>): WebResourceResponse {
        if (!externalAllowed(url)) {
            Log.w(LOG_TAG, "external denied url=$url authorized=${authorized()} extEnabled=${runCatching(externalResourcesEnabled).getOrDefault(false)}")
            return denied()
        }
        val keyHash = sha256(url)
        var transientFailure = false
        val asset = cache.open(owner, "external/$keyHash", { externalAllowed(url) },
            waitForBudgetMillis = 120_000) {
            when (val cached = readDiskCache(keyHash)) {
                null -> when (val fetched = openExternal(url, keyHash)) {
                    is ExternalFetch.Hit -> fetched.source
                    ExternalFetch.DeterministicFailure -> {
                        null
                    }
                    ExternalFetch.TransientFailure -> {
                        transientFailure = true
                        null
                    }
                }
                else -> cached
            }
        } ?: return if (transientFailure && externalAllowed(url)) transientFallback() else denied()
        if (!externalAllowed(url)) {
            asset.input.close()
            return denied()
        }
        return response(
            asset,
            headers + mapOf(
                "Cache-Control" to "public, max-age=31536000, immutable",
                "Access-Control-Allow-Origin" to "*",
                "Cross-Origin-Resource-Policy" to "cross-origin",
            ),
        )
    }

    /** 不转发页面 header、不用平台 HTTP 缓存；每一跳重新执行 URL 与会话授权检查。 */
    private fun openExternal(url: String, keyHash: String): ExternalFetch {
        val first = openExternalOnce(url, keyHash)
        if (first !is ExternalFetch.TransientFailure || !externalAllowed(url)) return first
        return openExternalOnce(url, keyHash)
    }

    private fun openExternalOnce(url: String, keyHash: String): ExternalFetch {
        var currentUrl = url
        var redirects = 0
        while (redirects <= MAX_REDIRECTS) {
            if (!externalAllowed(currentUrl)) return ExternalFetch.TransientFailure
            val connection = try { URI(currentUrl).toURL().openConnection() as HttpURLConnection }
            catch (e: Exception) {
                Log.w(LOG_TAG, "external openConnection failed url=$currentUrl err=${e.javaClass.simpleName}: ${e.message}")
                return ExternalFetch.DeterministicFailure
            }
            try {
                connection.requestMethod = "GET"
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = EXTERNAL_CONNECT_TIMEOUT_MS
                connection.readTimeout = EXTERNAL_READ_TIMEOUT_MS
                connection.setRequestProperty("User-Agent", EXTERNAL_USER_AGENT)
                connection.setRequestProperty("Accept", EXTERNAL_ACCEPT)
                connection.setRequestProperty("Accept-Encoding", "gzip, identity")
                if (!externalAllowed(currentUrl)) {
                    connection.disconnect()
                    return ExternalFetch.TransientFailure
                }
                val status = connection.responseCode
                if (status in REDIRECT_CODES) {
                    val location = connection.getHeaderField("Location")
                    connection.disconnect()
                    if (redirects == MAX_REDIRECTS || location.isNullOrBlank()) {
                        Log.w(LOG_TAG, "external redirect limit/blank url=$currentUrl status=$status")
                        return ExternalFetch.DeterministicFailure
                    }
                    currentUrl = try { URI(currentUrl).resolve(location).toString() }
                    catch (_: Exception) { return ExternalFetch.DeterministicFailure }
                    if (!externalAllowed(currentUrl)) return ExternalFetch.TransientFailure
                    redirects++
                    continue
                }
                if (!externalAllowed(currentUrl)) {
                    connection.disconnect()
                    return ExternalFetch.TransientFailure
                }
                if (status != HttpURLConnection.HTTP_OK) {
                    connection.disconnect()
                    Log.w(LOG_TAG, "external non-200 url=$currentUrl status=$status")
                    return if (status in DETERMINISTIC_FAILURE_CODES) {
                        ExternalFetch.DeterministicFailure
                    } else {
                        ExternalFetch.TransientFailure
                    }
                }
                val encoding = connection.contentEncoding?.trim()?.lowercase(Locale.ROOT)
                val isGzip = encoding == "gzip"
                if (encoding != null && encoding.isNotEmpty() && encoding != "identity" && !isGzip) {
                    connection.disconnect()
                    Log.w(LOG_TAG, "external unsupported encoding url=$currentUrl encoding=$encoding")
                    return ExternalFetch.DeterministicFailure
                }
                val type = connection.contentType?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
                if (type == null || !allowedExternalMime(type)) {
                    connection.disconnect()
                    Log.w(LOG_TAG, "external unsupported mime url=$currentUrl mime=$type")
                    return ExternalFetch.DeterministicFailure
                }
                val rawStream = if (isGzip) GZIPInputStream(connection.inputStream) else connection.inputStream
                val body = readBounded(rawStream, MAX_DISK_CACHE_ENTRY_BYTES)
                connection.disconnect()
                if (body != null) {
                    writeDiskCache(keyHash, type, body)
                    return ExternalFetch.Hit(NyxWebResourceCache.Source(type, body.inputStream(), body.size.toLong()))
                }
                // 超出磁盘缓存单文件上限时，重新走流式读取不落盘。
                return openExternalStreaming(currentUrl)?.let { ExternalFetch.Hit(it) }
                    ?: ExternalFetch.TransientFailure
            } catch (e: Exception) {
                Log.w(LOG_TAG, "external fetch exception url=$currentUrl err=${e.javaClass.simpleName}: ${e.message}")
                connection.disconnect()
                return ExternalFetch.TransientFailure
            }
        }
        return ExternalFetch.DeterministicFailure
    }

    private fun openExternalStreaming(url: String): NyxWebResourceCache.Source? {
        if (!externalAllowed(url)) return null
        val connection = try { URI(url).toURL().openConnection() as HttpURLConnection }
        catch (_: Exception) { return null }
        return try {
            connection.requestMethod = "GET"
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = EXTERNAL_CONNECT_TIMEOUT_MS
            connection.readTimeout = EXTERNAL_READ_TIMEOUT_MS
            connection.setRequestProperty("User-Agent", EXTERNAL_USER_AGENT)
            connection.setRequestProperty("Accept", EXTERNAL_ACCEPT)
            connection.setRequestProperty("Accept-Encoding", "gzip, identity")
            if (connection.responseCode != HttpURLConnection.HTTP_OK || !externalAllowed(url)) {
                connection.disconnect()
                return null
            }
            val encoding = connection.contentEncoding?.trim()?.lowercase(Locale.ROOT)
            val isGzip = encoding == "gzip"
            val type = connection.contentType?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
                ?: run { connection.disconnect(); return null }
            val length = if (isGzip) null else connection.contentLengthLong.takeIf { it >= 0 }
            val rawStream = if (isGzip) GZIPInputStream(connection.inputStream) else connection.inputStream
            val stream = object : FilterInputStream(rawStream) {
                override fun close() {
                    try { super.close() } finally { connection.disconnect() }
                }
            }
            NyxWebResourceCache.Source(type, stream, length)
        } catch (_: Exception) {
            connection.disconnect()
            null
        }
    }

    private fun response(asset: NyxWebResourceCache.Resource, headers: Map<String, String> = emptyMap()) =
        WebResourceResponse(
            asset.mimeType,
            if (asset.mimeType.startsWith("text/") || asset.mimeType == "application/javascript" ||
                asset.mimeType == "application/json" || asset.mimeType == "image/svg+xml") "utf-8" else null,
            200, "OK", SECURITY_HEADERS + headers, asset.input,
        )

    private fun denied() = WebResourceResponse(
        "text/plain", "utf-8", 403, "Forbidden", SECURITY_HEADERS, ByteArray(0).inputStream(),
    )

    private fun transientFallback() = WebResourceResponse(
        "text/plain", "utf-8", 502, "Bad Gateway",
        SECURITY_HEADERS + mapOf(HEADER_FALLBACK_NETWORK to "1"),
        ByteArray(0).inputStream(),
    )

    private fun authorized() = !revoked && runCatching(allowResourceRequest).getOrDefault(false)

    private fun localPath(uri: Uri): String? {
        if (uri.scheme != "https" || uri.encodedAuthority != origin.removePrefix("https://") ||
            uri.userInfo != null || uri.port != -1 || uri.query != null || uri.fragment != null) return null
        val path = uri.encodedPath ?: return null
        if (!path.startsWith(resourcePrefix)) return null
        val raw = path.removePrefix(resourcePrefix)
        if (raw.isEmpty() || raw.length > MAX_ENCODED_PATH || ENCODED_SEPARATOR.containsMatchIn(raw)) return null
        val decoded = try { Uri.decode(raw) } catch (_: Exception) { return null }
        return decoded.takeIf { validRelativePath(it) && !it.contains('%') }
    }

    private fun externalAllowed(url: String): Boolean {
        if (!authorized() || !runCatching(externalResourcesEnabled).getOrDefault(false) ||
            !validExternalUrl(url)) return false
        return runCatching { allowExternalUrl(url) }.getOrDefault(false)
    }

    private fun validExternalUrl(url: String): Boolean {
        if (url.length > MAX_EXTERNAL_URL || url.any { it <= ' ' || it == '\\' }) return false
        return try {
            val uri = URI(url)
            val host = uri.host ?: return false
            val path = uri.rawPath.orEmpty()
            uri.scheme == "https" && validDomain(host) && host != origin.removePrefix("https://") &&
                !host.endsWith(".invalid") && host != "appassets.androidplatform.net" &&
                uri.rawAuthority == host && uri.rawUserInfo == null && uri.port == -1 && uri.rawFragment == null &&
                !UNSAFE_EXTERNAL_PATH.containsMatchIn(path) && path.split('/').none { it == "." || it == ".." }
        } catch (_: Exception) { false }
    }

    private fun sha256(value: String): String = MessageDigest.getInstance("SHA-256")
        .digest(value.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

    companion object {
        const val HEADER_FALLBACK_NETWORK = "X-Nyx-Fallback-Network"

        private sealed class ExternalFetch {
            data class Hit(val source: NyxWebResourceCache.Source) : ExternalFetch()
            object DeterministicFailure : ExternalFetch()
            object TransientFailure : ExternalFetch()
        }

        private const val LOG_TAG = "NyxWebAssetRouter"
        private const val EXTERNAL_CONNECT_TIMEOUT_MS = 12_000
        private const val EXTERNAL_READ_TIMEOUT_MS = 20_000
        private const val EXTERNAL_USER_AGENT = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
        private const val EXTERNAL_ACCEPT = "image/avif,image/webp,image/apng,image/*,*/*;q=0.8"
        private val DETERMINISTIC_FAILURE_CODES = setOf(400, 401, 403, 404, 405, 410, 451)
        private const val DEFAULT_RESOURCE_PREFIX = "/nyx-resources/"
        private const val MAX_PATH = 1024
        private const val MAX_ENCODED_PATH = 2048
        private const val MAX_EXTERNAL_URL = 16384
        private const val MAX_REDIRECTS = 5
        private val REDIRECT_CODES = setOf(301, 302, 303, 307, 308)
        private val SEGMENT = Regex("[A-Za-z0-9_-][A-Za-z0-9_.@+-]{0,239}")
        private val ENCODED_SEPARATOR = Regex("(?i)%2f|%5c|%2e")
        private val UNSAFE_EXTERNAL_PATH = Regex("(?i)%(?:2f|5c|2e|25|00)|[\\x00-\\x20]")
        private val DOMAIN_LABEL = Regex("[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")
        private val SECURITY_HEADERS = mapOf(
            "Cache-Control" to "no-store", "Referrer-Policy" to "no-referrer",
            "X-Content-Type-Options" to "nosniff", "Cross-Origin-Resource-Policy" to "same-origin",
            "Content-Security-Policy" to "default-src 'none'; frame-ancestors 'none'; sandbox",
        )

        private fun validRelativePath(path: String): Boolean = path.isNotEmpty() && path.length <= MAX_PATH &&
            path.split('/').all { it.isNotEmpty() && it != "." && it != ".." && SEGMENT.matches(it) }

        // .invalid 是离线虚拟源；不允许 IP、单标签和 localhost 冒充受控资源域。
        private fun validDomain(value: String): Boolean = value.length in 3..253 && '.' in value &&
            value == value.lowercase(Locale.ROOT) && value.split('.').all { DOMAIN_LABEL.matches(it) } &&
            value.split('.').last().any { it in 'a'..'z' } && value != "localhost" && !value.endsWith(".localhost")

        private const val MAX_DISK_CACHE_ENTRY_BYTES = 4 * 1024 * 1024
        private const val NEGATIVE_CACHE_MIME = "x-nyx/negative"
        @Volatile private var diskCacheDir: File? = null

        fun initDiskCache(cacheRoot: File) {
            val dir = File(cacheRoot, "nyx_ext_res_v1")
            if (dir.exists() || dir.mkdirs()) {
                diskCacheDir = dir
            }
        }

        private fun readBounded(input: java.io.InputStream, maxBytes: Int): ByteArray? {
            val out = ByteArrayOutputStream(8192)
            val buf = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                total += n
                if (total > maxBytes) return null
                out.write(buf, 0, n)
            }
            return out.toByteArray()
        }

        private fun readDiskCache(keyHash: String): NyxWebResourceCache.Source? {
            val dir = diskCacheDir ?: return null
            val meta = File(dir, "$keyHash.mime")
            val body = File(dir, "$keyHash.bin")
            if (!meta.isFile || !body.isFile) return null
            return try {
                val mime = meta.readText(Charsets.UTF_8).trim()
                if (mime == NEGATIVE_CACHE_MIME) {
                    meta.delete()
                    body.delete()
                    return null
                }
                if (!allowedExternalMime(mime)) return null
                val bytes = body.readBytes()
                NyxWebResourceCache.Source(mime, bytes.inputStream(), bytes.size.toLong())
            } catch (_: Exception) {
                null
            }
        }

        private fun writeDiskCache(keyHash: String, mime: String, bytes: ByteArray) {
            val dir = diskCacheDir ?: return
            try {
                val tmpBody = File(dir, "$keyHash.bin.tmp")
                val tmpMeta = File(dir, "$keyHash.mime.tmp")
                tmpBody.writeBytes(bytes)
                tmpMeta.writeText(mime, Charsets.UTF_8)
                tmpBody.renameTo(File(dir, "$keyHash.bin"))
                tmpMeta.renameTo(File(dir, "$keyHash.mime"))
            } catch (_: Exception) {
                // 缓存写入失败不影响正常响应。
            }
        }

        private fun allowedExternalMime(type: String): Boolean = type in setOf(
            "text/css", "text/html", "text/javascript", "application/javascript", "application/x-javascript",
            "application/json", "text/plain", "application/xml", "text/xml", "application/octet-stream",
            "application/vnd.ms-fontobject",
        ) || type.startsWith("image/") || type.startsWith("font/") ||
            type.startsWith("application/font-") || type.startsWith("application/x-font-") ||
            type.startsWith("audio/") || type.startsWith("video/")
    }
}
