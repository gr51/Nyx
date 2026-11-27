// 为酒馆兼容 WebView 提供已校验的本地前端、扩展、JSR 和依赖缓存资源。
package app.nyx.nyx.compatibility

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.util.Locale

/**
 * 只接收安装器发布的只读私有目录：publicRoot 是当前已校验包的公开资源根，
 * dependencyRoot 是独立的已校验依赖缓存。不要传入包含用户数据或暂存下载的目录。
 * 页面重挂载时，以新的扩展权限和依赖白名单创建路由器。
 */
internal class StCompatPathRouter(
    localOrigin: String,
    publicRoot: File,
    entryHtmlPath: String,
    enabledThirdPartyExtensions: Set<String> = emptySet(),
    dependencyRoot: File? = null,
    remoteAllowlist: Map<String, String> = emptyMap(),
    enabledSystemExtensions: Set<String>? = null,
) {
    private val origin = requireNotNull(parseUrl(localOrigin)).also {
        require(it.host.endsWith(".invalid") && it.port == -1)
        require(it.rawPath.isEmpty() && it.rawQuery == null)
    }
    private val publicDir = checkedRoot(publicRoot)
    private val dependencyDir = dependencyRoot?.let(::checkedRoot)?.also {
        require(it != publicDir && !below(publicDir, it) && !below(it, publicDir))
    }
    private val entry = requireNotNull(normalizePath("/" + entryHtmlPath.removePrefix("/"))).also {
        require(it.isNotEmpty() && !reserved(it) && !it.startsWith(extensionPrefix))
        require(typeFor(it)?.value == "text/html")
    }
    private val allowedThirdParty = enabledThirdPartyExtensions.map { id ->
        val folder = id.removePrefix("third-party/")
        require(id == "third-party/$folder" && validExtensionId(folder))
        folder
    }.toSet()
    private val allowedSystem = enabledSystemExtensions?.onEach { id ->
        require(id != "third-party" && validExtensionId(id))
    }?.toSet()

    // 白名单按完整 HTTPS URL 匹配（包括版本查询串），由已验证缓存提供内容。
    private val remoteFiles = remoteAllowlist.entries.associate { (url, path) ->
        checkNotNull(dependencyDir)
        val remote = requireNotNull(parseUrl(url))
        require(!sameOrigin(remote) && remote.port in setOf(-1, 443))
        require(normalizePath(remote.rawPath)?.isNotEmpty() == true)
        val normalized = requireNotNull(normalizePath("/$path"))
        require(requireNotNull(typeFor(normalized)).value in remoteTypes)
        url to normalized
    }

    /**
     * 传输层先处理经验证的同源 API，再将静态请求交到这里。
     * 每个请求均返回响应，未知 URL 不落入 WebView 的默认网络加载。
     */
    fun serve(request: WebResourceRequest): WebResourceResponse {
        val rawUrl = request.url.toString()
        val url = parseUrl(rawUrl) ?: return error(403, "Forbidden")
        val local = sameOrigin(url)
        val remotePath = if (local) null else remoteFiles[rawUrl]
        if (!local && (remotePath == null || request.isForMainFrame)) return error(403, "Forbidden")
        val head = request.method == "HEAD"
        if (!head && request.method != "GET") {
            return error(405, "Method Not Allowed", mapOf("Allow" to "GET, HEAD"))
        }

        val root: File
        val path: String
        if (local) {
            val normalized = normalizePath(url.rawPath) ?: return error(400, "Bad Request")
            path = normalized.ifEmpty { entry }
            if (reserved(path)) return error(404, "Not Found")
            if (!extensionAllowed(path)) return error(403, "Forbidden")
            root = publicDir
        } else {
            root = checkNotNull(dependencyDir)
            path = checkNotNull(remotePath)
        }
        val type = typeFor(path) ?: return error(415, "Unsupported Media Type")
        return try {
            val requested = File(root, path)
            val file = requested.canonicalFile
            // 拒绝指向目录外的路径，也拒绝目录内的符号链接别名绕过扩展开关。
            if (!below(root, file) || file.path != requested.path) return error(403, "Forbidden")
            if (!file.isFile) return error(404, "Not Found")
            val bytes = file.length()
            if (bytes > maxAssetBytes) return error(413, "Payload Too Large")
            val headers = baseHeaders.toMutableMap()
            headers["Content-Length"] = bytes.toString()
            if (!local) {
                // 只对显式登记的公共依赖开放无凭据读取；JSR 沙箱 iframe 的源可能为 null。
                headers["Access-Control-Allow-Origin"] = "*"
                headers["Cross-Origin-Resource-Policy"] = "cross-origin"
            }
            WebResourceResponse(
                type.value,
                if (type.utf8) "UTF-8" else null,
                200,
                "OK",
                headers,
                if (head) ByteArrayInputStream(byteArrayOf()) else file.inputStream().buffered(),
            )
        } catch (_: IOException) {
            error(404, "Not Found")
        } catch (_: SecurityException) {
            error(403, "Forbidden")
        }
    }

    private fun sameOrigin(url: URI): Boolean = url.rawAuthority == origin.rawAuthority

    private fun extensionAllowed(path: String): Boolean {
        if (!path.startsWith(extensionPrefix)) return true
        val parts = path.removePrefix(extensionPrefix).split('/')
        if (parts.size < 2) return false
        val folder = parts.first()
        return if (folder == "third-party") {
            parts.size >= 3 && parts[1] in allowedThirdParty
        } else {
            validExtensionId(folder) && (allowedSystem?.contains(folder) != false)
        }
    }

    private data class Mime(val value: String, val utf8: Boolean = false)

    companion object {
        private const val extensionPrefix = "scripts/extensions/"
        private const val maxAssetBytes = 32L * 1024 * 1024
        private val extensionId = Regex("[A-Za-z0-9_-][A-Za-z0-9_.-]{0,127}")
        private val invalidSegmentChars = "/\\:%?#<>\"|*"
        private val baseHeaders = mapOf(
            "Cache-Control" to "no-store",
            "X-Content-Type-Options" to "nosniff",
            "Cross-Origin-Resource-Policy" to "same-origin",
        )
        private val mime = mapOf(
            "html" to Mime("text/html", true),
            "htm" to Mime("text/html", true),
            "css" to Mime("text/css", true),
            "js" to Mime("text/javascript", true),
            "mjs" to Mime("text/javascript", true),
            "cjs" to Mime("text/javascript", true),
            "json" to Mime("application/json", true),
            "map" to Mime("application/json", true),
            "webmanifest" to Mime("application/manifest+json", true),
            "wasm" to Mime("application/wasm"),
            "txt" to Mime("text/plain", true),
            "md" to Mime("text/markdown", true),
            "csv" to Mime("text/csv", true),
            "xml" to Mime("application/xml", true),
            "tmpl" to Mime("text/plain", true),
            "hbs" to Mime("text/plain", true),
            "jst" to Mime("text/plain", true),
            "svg" to Mime("image/svg+xml", true),
            "png" to Mime("image/png"),
            "apng" to Mime("image/apng"),
            "jpg" to Mime("image/jpeg"),
            "jpeg" to Mime("image/jpeg"),
            "jfif" to Mime("image/jpeg"),
            "gif" to Mime("image/gif"),
            "webp" to Mime("image/webp"),
            "avif" to Mime("image/avif"),
            "jxl" to Mime("image/jxl"),
            "bmp" to Mime("image/bmp"),
            "ico" to Mime("image/vnd.microsoft.icon"),
            "tif" to Mime("image/tiff"),
            "tiff" to Mime("image/tiff"),
            "woff" to Mime("font/woff"),
            "woff2" to Mime("font/woff2"),
            "ttf" to Mime("font/ttf"),
            "otf" to Mime("font/otf"),
            "ttc" to Mime("font/collection"),
            "eot" to Mime("application/vnd.ms-fontobject"),
            "mp3" to Mime("audio/mpeg"),
            "m4a" to Mime("audio/mp4"),
            "aac" to Mime("audio/aac"),
            "wav" to Mime("audio/wav"),
            "ogg" to Mime("audio/ogg"),
            "oga" to Mime("audio/ogg"),
            "opus" to Mime("audio/ogg"),
            "flac" to Mime("audio/flac"),
            "mp4" to Mime("video/mp4"),
            "m4v" to Mime("video/mp4"),
            "ogv" to Mime("video/ogg"),
            "webm" to Mime("video/webm"),
            "vtt" to Mime("text/vtt", true),
            "bin" to Mime("application/octet-stream"),
        )
        private val remoteTypes = mime.values.map { it.value }.filter {
            it.startsWith("image/") || it.startsWith("font/") || it in setOf(
                "text/css", "text/javascript", "application/json", "application/wasm",
                "application/vnd.ms-fontobject", "application/octet-stream",
            )
        }.toSet()

        private fun typeFor(path: String): Mime? =
            mime[path.substringAfterLast('/').substringAfterLast('.', "").lowercase(Locale.ROOT)]

        private fun reserved(path: String): Boolean =
            path == "api" || path.startsWith("api/") || path == "csrf-token" ||
                path == "user" || path.startsWith("user/") ||
                path == "User Avatars" || path.startsWith("User Avatars/") ||
                path == "characters" || path.startsWith("characters/")

        private fun validExtensionId(id: String): Boolean =
            extensionId.matches(id) && !id.endsWith('.')

        private fun checkedRoot(directory: File): File = directory.canonicalFile.also {
            require(it.isDirectory && it.parentFile != null)
        }

        private fun below(root: File, candidate: File): Boolean =
            candidate.canonicalPath.startsWith(root.canonicalPath + File.separator)

        private fun parseUrl(raw: String): URI? {
            if (raw.length > 8192) return null
            return try {
                URI(raw).takeIf { url ->
                    url.scheme == "https" && url.host != null &&
                        url.rawUserInfo == null && url.rawFragment == null &&
                        url.rawQuery?.length.let { it == null || it <= 2048 }
                }
            } catch (_: URISyntaxException) {
                null
            }
        }

        private fun normalizePath(path: String): String? {
            if (path.isEmpty() || path == "/") return ""
            if (!path.startsWith('/') || path.length > 4096) return null
            val segments = path.substring(1).split('/')
            if (segments.size > 32) return null
            return segments.map { segment ->
                val decoded = decodeSegment(segment) ?: return null
                if (decoded.isEmpty() || decoded != decoded.trim() ||
                    decoded.startsWith('.') || decoded.endsWith('.') ||
                    decoded.any { it in invalidSegmentChars || Character.isISOControl(it) } ||
                    decoded.toByteArray(Charsets.UTF_8).size > 255
                ) return null
                decoded
            }.joinToString("/")
        }

        private fun decodeSegment(segment: String): String? {
            if (!Charsets.UTF_8.newEncoder().canEncode(segment)) return null
            if ('%' !in segment) return segment
            val bytes = ByteArrayOutputStream(segment.length)
            var offset = 0
            while (offset < segment.length) {
                if (segment[offset] == '%') {
                    if (offset + 2 >= segment.length) return null
                    val high = hex(segment[offset + 1])
                    val low = hex(segment[offset + 2])
                    if (high < 0 || low < 0) return null
                    bytes.write((high shl 4) or low)
                    offset += 3
                } else {
                    val end = segment.indexOf('%', offset).let { if (it < 0) segment.length else it }
                    bytes.write(segment.substring(offset, end).toByteArray(Charsets.UTF_8))
                    offset = end
                }
            }
            return try {
                Charsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
            } catch (_: CharacterCodingException) {
                null
            }
        }

        private fun hex(value: Char): Int = when (value) {
            in '0'..'9' -> value - '0'
            in 'a'..'f' -> value - 'a' + 10
            in 'A'..'F' -> value - 'A' + 10
            else -> -1
        }

        private fun error(
            status: Int,
            reason: String,
            extraHeaders: Map<String, String> = emptyMap(),
        ): WebResourceResponse = WebResourceResponse(
            "text/plain", "UTF-8", status, reason, baseHeaders + extraHeaders,
            ByteArrayInputStream(byteArrayOf()),
        )
    }
}
