// 将会话授权资源挂载至受控 HTTPS 虚拟域，并通过同一字节预算代理显式获准的外网子资源。
package app.nyx.nyx.webview

import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import androidx.webkit.WebViewAssetLoader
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
        if (!externalAllowed(url)) return denied()
        val asset = cache.open(owner, "external/${sha256(url)}", { externalAllowed(url) },
            waitForBudgetMillis = 120_000) {
            openExternal(url)
        } ?: return denied()
        if (!externalAllowed(url)) {
            asset.input.close()
            return denied()
        }
        return response(
            asset,
            headers + mapOf(
                "Access-Control-Allow-Origin" to "*",
                "Cross-Origin-Resource-Policy" to "cross-origin",
            ),
        )
    }

    /** 不转发页面 header、不用平台 HTTP 缓存；每一跳重新执行 URL 与会话授权检查。 */
    private fun openExternal(url: String): NyxWebResourceCache.Source? {
        var currentUrl = url
        var redirects = 0
        while (redirects <= MAX_REDIRECTS) {
            if (!externalAllowed(currentUrl)) return null
            val connection = try { URI(currentUrl).toURL().openConnection() as HttpURLConnection }
            catch (_: Exception) { return null }
            try {
                connection.requestMethod = "GET"
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = 6000
                connection.readTimeout = 15000
                connection.setRequestProperty("Accept", "*/*")
                connection.setRequestProperty("Accept-Encoding", "gzip, identity")
                if (!externalAllowed(currentUrl)) {
                    connection.disconnect()
                    return null
                }
                val status = connection.responseCode
                if (status in REDIRECT_CODES) {
                    val location = connection.getHeaderField("Location")
                    connection.disconnect()
                    if (redirects == MAX_REDIRECTS || location.isNullOrBlank()) return null
                    currentUrl = try { URI(currentUrl).resolve(location).toString() }
                    catch (_: Exception) { return null }
                    if (!externalAllowed(currentUrl)) return null
                    redirects++
                    continue
                }
                if (status != HttpURLConnection.HTTP_OK || !externalAllowed(currentUrl)) {
                    connection.disconnect()
                    return null
                }
                val encoding = connection.contentEncoding?.trim()?.lowercase(Locale.ROOT)
                val isGzip = encoding == "gzip"
                if (encoding != null && encoding.isNotEmpty() && encoding != "identity" && !isGzip) {
                    connection.disconnect()
                    return null
                }
                val type = connection.contentType?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
                if (type == null || !allowedExternalMime(type)) {
                    connection.disconnect()
                    return null
                }
                val length = if (isGzip) null else connection.contentLengthLong.takeIf { it >= 0 }
                if (length != null && length > MAX_EXTERNAL_RESPONSE_BYTES) {
                    connection.disconnect()
                    return null
                }
                val rawStream = if (isGzip) GZIPInputStream(connection.inputStream) else connection.inputStream
                val stream = object : FilterInputStream(rawStream) {
                    private var count = 0L
                    override fun read(): Int {
                        val value = super.read()
                        if (value >= 0 && ++count > MAX_EXTERNAL_RESPONSE_BYTES) throw IOException("External response exceeds limit")
                        return value
                    }
                    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                        val value = super.read(buffer, offset, length)
                        if (value > 0) {
                            count += value
                            if (count > MAX_EXTERNAL_RESPONSE_BYTES) throw IOException("External response exceeds limit")
                        }
                        return value
                    }
                    override fun close() {
                        try { super.close() } finally { connection.disconnect() }
                    }
                }
                return NyxWebResourceCache.Source(type, stream, length)
            } catch (_: Exception) {
                connection.disconnect()
                return null
            }
        }
        return null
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
        private const val DEFAULT_RESOURCE_PREFIX = "/nyx-resources/"
        private const val MAX_PATH = 1024
        private const val MAX_ENCODED_PATH = 2048
        private const val MAX_EXTERNAL_URL = 16384
        private const val MAX_EXTERNAL_RESPONSE_BYTES = 8 * 1024 * 1024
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

        private fun allowedExternalMime(type: String): Boolean = type in setOf(
            "text/css", "text/html", "text/javascript", "application/javascript", "application/x-javascript",
            "application/json", "text/plain", "application/xml", "text/xml", "application/octet-stream",
            "application/vnd.ms-fontobject",
        ) || type.startsWith("image/") || type.startsWith("font/") ||
            type.startsWith("application/font-") || type.startsWith("application/x-font-") ||
            type.startsWith("audio/") || type.startsWith("video/")
    }
}
