// 为会话文档提供可撤销资源与同源兼容页外壳，并以全局字节预算约束外部资源的 LRU 缓存。
package app.nyx.nyx.sandbox

import android.content.res.AssetManager
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import app.nyx.nyx.webview.NyxWebAssetRouter
import app.nyx.nyx.webview.NyxWebResourceCache
import app.nyx.nyx.webview.WebHostScopeMessage
import org.json.JSONArray
import org.json.JSONObject
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.net.URI
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

internal class SandboxRejection(val code: String) : Exception("Sandbox operation rejected")

internal fun rejectUnless(condition: Boolean, code: String = "invalid_input") {
    if (!condition) throw SandboxRejection(code)
}

internal class SandboxResources(
    input: Map<*, *>,
    val surfaceMount: Long,
    private val isScopeCurrent: (String, Long, Long) -> Boolean,
) {
    val sessionId: String
    val epoch: Long
    val generation: Long
    val scope: Map<String, Any>
    val scriptsEnabled: Boolean
    val forwardStaticClickHandlers: Boolean
    val enabledMethods: Set<String>
    val externalResourcesEnabled: Boolean
    val promptPrefix = "nyx-card:${UUID.randomUUID()}:"
    val hostReadyPrompt = "nyx-card-ready:${UUID.randomUUID()}"
    val backgroundStatusPrompt = "nyx-background:${UUID.randomUUID()}:"
    // 仅父页闭包与原生持有，用于把被拦截的当前文档导航转成受控重建。
    val frameReloadToken = UUID.randomUUID().toString()
    private val background: SandboxBackgroundScripts
    val backgroundRequested get() = background.requested
    private val backgroundScripts: List<ByteArray>
    val origin: String
    val page: String
    private var bridgeScript: String
    private var initialDataSource: SandboxInitialDataSource?
    private var documents: List<SandboxDocument>
    private var files: Map<String, ByteArray>
    private var aliases: Map<String, String>
    private var scripts: Map<String, RegisteredScript>
    private var offlineLibraries: Map<String, String>
    private var scriptReadPermit = AtomicBoolean(true)
    private val vendorScriptPermit = AtomicBoolean(true)
    private var nativeTransport = NATIVE_TRANSPORT_UNAVAILABLE
    private val cacheMount = UUID.randomUUID().toString()
    private var scriptCacheOwner: NyxWebResourceCache.Owner? = null
    private lateinit var assetRouter: NyxWebAssetRouter
    private lateinit var sharedAssetRouter: NyxWebAssetRouter
    private class RegisteredScript(val mime: String, val bytes: ByteArray, val sha256: String)

    private class DocumentRoute(val url: String, val document: SandboxDocument) {
        val unloaded = AtomicBoolean(true)
        val initialDataPermit = AtomicBoolean(true)
        val initialDataUrl = "$url/${UUID.randomUUID()}/initial-data.js"
        var initialDataServed = false
    }
    private val routes = mutableMapOf<String, DocumentRoute>()
    var revision = 1L
        private set
    private var routeSerial = 0L
    private var closed = false
    private val firstPage = AtomicBoolean(true)
    // 同源卡帧可读取宿主来源的资源；含提示前缀的宿主脚本只交付给首次加载的外壳页。
    private val firstHostScript = AtomicBoolean(true)
    private val hostInitialDataUrl: String
    private val hostInitialDataPermit = AtomicBoolean(true)
    private var hostInitialDataServed = false

    init {
        val required = setOf("sessionId", "epoch", "generation", "frames", "files", "aliases")
        rejectUnless(input.keys.containsAll(required) && input.keys.all {
            it in required || it in setOf(
                "scriptsEnabled", "externalResourcesEnabled", "forwardStaticClickHandlers",
                "bridgeScript", "initialDataSource", "initialState", "scriptAssets", "backgroundScripts", "enabledMethods",
                SandboxBackgroundScripts.PROTOCOL, SandboxBackgroundScripts.REVISION,
            )
        })
        rejectUnless(surfaceMount > 0, "invalid_input")
        rejectUnless(!input.containsKey("scriptsEnabled") || input["scriptsEnabled"] is Boolean)
        scriptsEnabled = input["scriptsEnabled"] == true
        rejectUnless(!input.containsKey("forwardStaticClickHandlers") || input["forwardStaticClickHandlers"] is Boolean)
        forwardStaticClickHandlers = !scriptsEnabled && input["forwardStaticClickHandlers"] == true
        // 方法表由 Pigeon 强类型字段传入；此处只与协议词表求交，作为唯一放行点。
        enabledMethods = when {
            !scriptsEnabled -> emptySet()
            else -> SandboxScriptProtocol.enabledMethods(
                (input["enabledMethods"] as? List<*>).orEmpty().filterIsInstance<String>().toSet())
        }
        rejectUnless(!input.containsKey("externalResourcesEnabled") || input["externalResourcesEnabled"] is Boolean)
        externalResourcesEnabled = input["externalResourcesEnabled"] == true
        rejectUnless(scriptsEnabled || (!input.containsKey("scriptAssets") && !input.containsKey("backgroundScripts")))
        background = SandboxBackgroundScripts(input, scriptsEnabled)
        val rawBackground = if (backgroundRequested) null else input["backgroundScripts"]
        backgroundScripts = if (rawBackground == null) emptyList() else {
            rejectUnless(rawBackground is List<*>, "invalid_input")
            (rawBackground as List<*>).map { item ->
                rejectUnless(item is String, "invalid_input")
                (item as String).toByteArray(Charsets.UTF_8)
            }
        }
        bridgeScript = SandboxScriptProtocol.bridgeScript(input["bridgeScript"] ?: "")
        if (input.containsKey("initialState")) {
            rejectUnless(input["initialState"] is Map<*, *>)
            SandboxScriptProtocol.json(input["initialState"])
        }
        rejectUnless(!scriptsEnabled || bridgeScript.isNotBlank())
        sessionId = (input["sessionId"] as? String)?.also { rejectUnless(identifier.matches(it)) }
            ?: throw SandboxRejection("invalid_input")
        // 同一会话的兼容页沿用稳定来源，持久 Profile 中按来源分区的存储才能在重开后找回。
        origin = stableOrigin(sessionId)
        page = "$origin/surface"
        hostInitialDataUrl = "$origin/host-initial-data-${UUID.randomUUID()}.js"
        epoch = compatibilityInteger(input["epoch"], 0)
        generation = compatibilityInteger(input["generation"], 1)
        scope = mapOf("sessionId" to sessionId, "epoch" to epoch, "generation" to generation)
        val dataScope = WebHostScopeMessage(sessionId, epoch, generation)
        initialDataSource = if (input.containsKey("initialDataSource")) {
            (input["initialDataSource"] as? SandboxInitialDataSource)?.also {
                rejectUnless(it.scope == dataScope, "stale")
            } ?: throw SandboxRejection("invalid_input")
        } else SandboxInitialDataSource(dataScope, null)
        documents = compatibilityDocuments(input["frames"])
        documents.forEach { routes[it.id] = DocumentRoute(nextUrl(it.id), it) }
        val rawFiles = input["files"] as? Map<*, *> ?: throw SandboxRejection("invalid_input")
        var assetBytes = 0L
        files = rawFiles.entries.associate { (name, value) ->
            rejectUnless(name is String && name.length <= 240 && path.matches(name) &&
                mime.containsKey(name.substringAfterLast('.')))
            rejectUnless(value is ByteArray)
            val bytes = value as ByteArray
            assetBytes += bytes.size
            (name as String) to bytes
        }
        val rawAliases = input["aliases"] as? Map<*, *> ?: throw SandboxRejection("invalid_input")
        aliases = rawAliases.entries.associate { (url, name) ->
            rejectUnless(url is String && validAlias(url) && name is String && name in files)
            (url as String) to (name as String)
        }
        scripts = if (input.containsKey("scriptAssets")) {
            registeredScripts(input["scriptAssets"], aliases.keys, assetBytes)
        } else emptyMap()
        offlineLibraries = reviewedLibraries.mapNotNull { (global, review) ->
            val (path, sha256) = review
            val url = "$SCRIPT_ORIGIN/assets/$path"
            if (scripts[url]?.sha256 == sha256) global to url else null
        }.toMap()
        val cacheKey = "$sessionId:$epoch:$generation:$cacheMount"
        assetRouter = NyxWebAssetRouter(
            domain = origin.removePrefix("https://"), ownerKey = "$cacheKey:session-assets",
            cache = sharedResourceCache,
            allowResourceRequest = { resourceSessionAdmitted() },
            resolver = { name -> files[name]?.let { NyxWebResourceCache.Entry(mime.getValue(name.substringAfterLast('.')), it) } },
            resourcePrefix = "/assets/",
            externalResourcesEnabled = { synchronized(this) { !closed && this.externalResourcesEnabled } },
            allowExternalUrl = { url -> synchronized(this) { !closed && isAllowedExternalUrl(url, null) } },
        )
        sharedAssetRouter = NyxWebAssetRouter(
            domain = ASSET_ORIGIN.removePrefix("https://"), ownerKey = "$cacheKey:shared-assets",
            cache = sharedResourceCache,
            allowResourceRequest = { resourceSessionAdmitted() },
            resolver = { name -> files[name]?.let { NyxWebResourceCache.Entry(mime.getValue(name.substringAfterLast('.')), it) } },
            resourcePrefix = "/assets/",
        )
        scriptCacheOwner = sharedResourceCache.newOwner("$cacheKey:registered-scripts")
    }

    private fun registeredScripts(raw: Any?, mediaAliases: Set<String>, mediaBytes: Long): Map<String, RegisteredScript> {
        val entries = raw as? List<*> ?: throw SandboxRejection("invalid_input")
        rejectUnless(entries.size <= 32, "input_too_large")
        val result = mutableMapOf<String, RegisteredScript>()
        var totalBytes = 0L
        var totalAliases = 0
        for (rawEntry in entries) {
            val entry = rawEntry as? Map<*, *> ?: throw SandboxRejection("invalid_input")
            rejectUnless(entry.keys == scriptKeys)
            val name = entry["name"] as? String ?: throw SandboxRejection("invalid_input")
            val type = entry["mime"] as? String ?: throw SandboxRejection("invalid_input")
            val version = entry["version"] as? String ?: throw SandboxRejection("invalid_input")
            val license = entry["licenseId"] as? String ?: throw SandboxRejection("invalid_input")
            val hash = entry["sha256"] as? String ?: throw SandboxRejection("invalid_input")
            val rawBytes = entry["bytes"] as? ByteArray ?: throw SandboxRejection("invalid_input")
            val urls = entry["aliases"] as? List<*> ?: throw SandboxRejection("invalid_input")
            val bytes = if (rawBytes.isEmpty() && name.startsWith("vendor/")) {
                loadBundledVendorScript(name) ?: throw SandboxRejection("invalid_input")
            } else {
                rawBytes
            }
            rejectUnless(name.length <= 240 && path.matches(name) && name.endsWith(".js") &&
                type == SCRIPT_MIME && version.length <= 128 && scriptIdentifier.matches(version) &&
                license.length <= 128 && scriptIdentifier.matches(license) &&
                hash.length == 64 && scriptHash.matches(hash) && bytes.isNotEmpty())
            val script = RegisteredScript(type, bytes, hash)
            rejectUnless(result.put("$SCRIPT_ORIGIN/assets/$name", script) == null)
            for (rawUrl in urls) {
                val url = rawUrl as? String ?: throw SandboxRejection("invalid_input")
                val address = if (url.startsWith("/")) "$origin$url" else url
                rejectUnless(validScriptAlias(url) && address !in mediaAliases && result.put(address, script) == null)
            }
        }
        return result
    }

    fun matches(input: Map<*, *>): Boolean = input["sessionId"] == sessionId &&
        validInteger(input["epoch"], epoch) && validInteger(input["generation"], generation)

    @Synchronized private fun resourceSessionAdmitted(): Boolean = !closed &&
        nativeTransport != NATIVE_TRANSPORT_UNAVAILABLE &&
        isScopeCurrent(sessionId, epoch, generation)

    // 工厂根据实际桥安装结果选择通道；每次挂载只能发布一次。
    @Synchronized fun setNativeTransport(value: String, mount: Long) {
        rejectUnless(value == NATIVE_TRANSPORT_WEB_MESSAGE || value == NATIVE_TRANSPORT_PROMPT, "unavailable")
        rejectUnless(!closed && mount == surfaceMount && nativeTransport == NATIVE_TRANSPORT_UNAVAILABLE &&
            isScopeCurrent(sessionId, epoch, generation), "stale")
        nativeTransport = value
    }

    @Synchronized fun hasDocument(id: String) = documents.any { it.id == id }
    @Synchronized fun isBackgroundOnly() = scriptsEnabled && backgroundRequested && documents.isEmpty()
    @Synchronized fun frameToken(id: String): Any? = routes[id]
    @Synchronized fun frameUrl(id: String): String? = routes[id]?.url
    @Synchronized fun frameDocument(id: String): SandboxDocument? = routes[id]?.document
    @Synchronized fun updateBridgeScript(raw: Any?) {
        val next = SandboxScriptProtocol.bridgeScript(raw)
        rejectUnless(!scriptsEnabled || next.isNotBlank())
        bridgeScript = next
    }
    @Synchronized fun revokeFrame(id: String) {
        routes.remove(id)?.let {
            it.initialDataPermit.set(false)
            revokeScriptReads()
        }
    }

    private fun revokeScriptReads() {
        scriptReadPermit.set(false)
        scriptReadPermit = AtomicBoolean(true)
        scriptCacheOwner?.let(sharedResourceCache::revoke)
        // 新一代读取许可仅用于后续脚本响应；旧响应持有已撤销的 AtomicBoolean。
        scriptCacheOwner = sharedResourceCache.newOwner("$sessionId:$epoch:$generation:$cacheMount:registered-scripts")
    }

    private fun nextUrl(id: String) = "$origin/frame/$id/${++routeSerial}"

    // 宿主按逻辑顺序直接维护 DOM，不移动已挂载 iframe；只保留旧顺序中的最长有序子序列，其余文档换新路由重新插入。
    private fun keptInLogicalOrder(next: List<SandboxDocument>): Set<String> {
        val previous = documents.withIndex().associate { (index, document) -> document.id to index }
        val candidates = next.filter { routes[it.id]?.document == it && it.id in previous }
        val positions = candidates.map { previous.getValue(it.id) }
        val length = IntArray(candidates.size) { 1 }
        val parent = IntArray(candidates.size) { -1 }
        for (i in candidates.indices) for (j in 0 until i) {
            if (positions[j] < positions[i] && length[j] + 1 > length[i]) {
                length[i] = length[j] + 1
                parent[i] = j
            }
        }
        val kept = mutableSetOf<String>()
        var cursor = length.indices.maxByOrNull { length[it] } ?: -1
        while (cursor >= 0) {
            kept.add(candidates[cursor].id)
            cursor = parent[cursor]
        }
        return kept
    }

    @Synchronized fun rebuildFrame(id: String): JSONObject {
        val document = documents.firstOrNull { it.id == id } ?: throw SandboxRejection("invalid_input")
        val route = DocumentRoute(nextUrl(id), document)
        routes.put(id, route)?.let {
            it.initialDataPermit.set(false)
            revokeScriptReads()
        }
        return document.descriptor(route.url)
    }

    /// 整批校验后发布；内容未变且保持相对顺序的文档保留路由，其余文档换新路由并重建对应 iframe。
    @Synchronized fun replace(raw: Any?, nextRevision: Long): JSONObject {
        rejectUnless(!closed && nextRevision > revision)
        val next = compatibilityDocuments(raw)
        val retained = next.map { it.id }.toSet()
        routes.filterKeys { it !in retained }.values.forEach { it.initialDataPermit.set(false) }
        routes.keys.retainAll(retained)
        val kept = keptInLogicalOrder(next)
        var revoked = false
        for (document in next) {
            if (document.id !in kept) {
                routes.put(document.id, DocumentRoute(nextUrl(document.id), document))?.let {
                    it.initialDataPermit.set(false)
                    revoked = true
                }
            }
        }
        // 修订号推进后，已打开的脚本流必须立即停止读取，即使 iframe 内容未变化。
        if (revoked || nextRevision > revision) revokeScriptReads()
        documents = next
        revision = nextRevision
        return configuration()
    }

    @Synchronized fun configuration(): JSONObject {
        rejectUnless(resourceSessionAdmitted(), "unavailable")
        return configurationSnapshot()
    }

    private fun configurationSnapshot(): JSONObject = JSONObject()
        .put("sessionId", sessionId).put("epoch", epoch).put("generation", generation)
        .put("mount", surfaceMount)
        .put("nativeTransport", nativeTransport)
        .put("revision", revision).put("scriptsEnabled", scriptsEnabled)
        .put("forwardStaticClickHandlers", forwardStaticClickHandlers)
        .put("enabledMethods", JSONArray(enabledMethods.toList()))
        .put("externalResourcesEnabled", externalResourcesEnabled)
        .put("promptPrefix", if (scriptsEnabled) promptPrefix else "")
        .put("hostReadyPrompt", hostReadyPrompt)
        .put("backgroundStatusPrompt", if (backgroundRequested) backgroundStatusPrompt else "")
        .put("hasBackgroundScripts", backgroundRequested && background.hasScripts)
        .put("frameReloadToken", if (scriptsEnabled) frameReloadToken else "")

        .put("frames", JSONArray().apply {
            for (document in documents) {
                routes[document.id]?.let { put(document.descriptor(it.url)) }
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
        .put("hostInitialDataUrl", if (scriptsEnabled) hostInitialDataUrl else JSONObject.NULL)
        .put("offlineLibraries", if (scriptsEnabled) JSONObject(offlineLibraries) else JSONObject())

    @Synchronized fun activateBackground() = if (!closed && backgroundRequested) {
        background.activate(
            origin,
            offlineLibraries.mapValues { (_, url) -> scripts.getValue(url).bytes },
            initialDataSource ?: throw SandboxRejection("closed"),
        )
    } else JSONArray()

    @Synchronized fun backgroundDescriptors() = background.descriptors()

    // 仅从原生登记表取得后台身份，作者负载不能把普通帧提升为后台文档。
    @Synchronized fun backgroundDocument(id: String, url: String, revision: Long) =
        if (closed) null else background.requestDocument(id, url, revision)
    @Synchronized fun scriptToken(id: String, url: String, revision: Long): Any? =
        backgroundDocument(id, url, revision) ?: routes[id]?.takeIf {
            this.revision == revision && it.url == url
        }
    @Synchronized fun scriptDocumentCurrent(id: String, url: String, revision: Long, token: Any) =
        !closed && scriptToken(id, url, revision) === token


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
        (routes.values.any { it.url == url && it.unloaded.get() } ||
            background.resolve(url)?.let { url == it.url && !it.documentServed } == true)

    @Synchronized fun loadedFrameUrl(url: String): Boolean = !closed && scriptsEnabled &&
        routes.values.any { it.url == url && !it.unloaded.get() }

    // 背景路由保留，不允许错误目的地、已撤销文档或未知模块落到通用资源匹配。
    private fun serveBackground(url: String, request: WebResourceRequest): WebResourceResponse {
        val document = background.resolve(url) ?: return denied()
        if (request.isRedirect || request.requestHeaders.keys.any {
                it.equals("Cookie", ignoreCase = true) || it.equals("Authorization", ignoreCase = true)
            }) return denied()
        val destination = request.requestHeaders.entries
            .firstOrNull { it.key.equals("Sec-Fetch-Dest", ignoreCase = true) }?.value
        if (url == document.url) {
            if (document.documentServed || (destination != null && destination != "iframe")) return denied()
            document.documentServed = true
            val bytes = document.html().toByteArray(Charsets.UTF_8)
            return response("text/html", revocableScriptStream(bytes, document.permit), document.csp(externalResourcesEnabled))
        }
        if (!document.documentServed || (destination != null && destination != "script")) return denied()
        val bytes = if (url == document.bootstrapUrl) {
            if (document.bootstrapServed) return denied()
            document.bootstrapServed = true
            document.bootstrap(origin).toByteArray(Charsets.UTF_8)
        } else {
            if (!document.bootstrapServed) return denied()
            if (url == document.dataUrl) {
                if (document.dataServed) return denied()
                val data = runCatching { document.dataModule() }.getOrNull() ?: return denied()
                document.dataServed = true
                return response(SCRIPT_MIME, revocableScriptStream(data, document.permit),
                    document.csp(externalResourcesEnabled))
            }
            when (url) {
                document.transportUrl -> document.transport(scope).toByteArray(Charsets.UTF_8)
                document.bridgeUrl -> bridgeScript.toByteArray(Charsets.UTF_8)
                document.moduleUrl -> { document.moduleServed = true; document.bytes }
                else -> document.library(url) ?: return denied()
            }
        }
        return response(SCRIPT_MIME, revocableScriptStream(bytes, document.permit), document.csp(externalResourcesEnabled))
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
        return serveOrPassthrough(request) ?: denied()
    }

    fun serveOrPassthrough(request: WebResourceRequest): WebResourceResponse? {
        if (request.method != "GET") return denied()
        val url = request.url.toString()
        var localAssetUri: Uri? = null
        var sharedAssetRequest = false
        var localAssetRequest = false
        var externalRequest = false
        var deferredPolicy: String? = null
        val immediate: WebResourceResponse? = synchronized(this) {
            if (!resourceSessionAdmitted()) return denied()
            if (request.isForMainFrame) {
                return if (url == page && firstPage.compareAndSet(true, false)) {
                    response("text/html", surfaceHtml.toByteArray(Charsets.UTF_8), hostPolicy)
                } else denied()
            }
            if (url.startsWith("$origin/background/")) return serveBackground(url, request)
            if (url == "$origin/host.js") {
                if (!firstHostScript.compareAndSet(true, false)) return denied()
                return response("text/javascript", compatibilityBootstrap(configuration()).toByteArray(Charsets.UTF_8), hostPolicy)
            }
            if (scriptsEnabled && url == hostInitialDataUrl) {
                val dest = request.requestHeaders.entries
                    .firstOrNull { it.key.equals("Sec-Fetch-Dest", ignoreCase = true) }?.value
                if (hostInitialDataServed || request.isRedirect || (dest != null && dest != "script") ||
                    request.requestHeaders.keys.any {
                        it.equals("Cookie", true) || it.equals("Authorization", true)
                    }) return denied()
                val data = runCatching { initialDataSource?.open() }.getOrNull() ?: return denied()
                hostInitialDataServed = true
                return response(
                    SCRIPT_MIME,
                    revocableScriptStream(data, hostInitialDataPermit),
                    hostPolicy,
                )
            }
            if (url == "$origin/host.css") {
                return response("text/css", surfaceCss.toByteArray(Charsets.UTF_8), hostPolicy)
            }
            val route = routes.values.firstOrNull { it.url == url }
            if (route != null && route.unloaded.compareAndSet(true, false)) {
                val moduleUrls = backgroundScripts.indices.map { "${route.url}$BACKGROUND_SUFFIX$it.mjs" }
                val initialDataUrl = route.initialDataUrl
                val html = if (scriptsEnabled) compatibilityScriptDocument(
                    route.document, route.url, bridgeScript,
                    if ("nyx/document-v1.css" in files) "$ASSET_ORIGIN/assets/nyx/document-v1.css" else null,
                    moduleUrls, offlineLibraries, scope = scope, initialDataUrl = initialDataUrl,
                ) else route.document.html
                return response("text/html", html.toByteArray(Charsets.UTF_8),
                    documentPolicy(moduleUrls + if (scriptsEnabled) listOf(initialDataUrl) else emptyList(),
                        reviewedVue = "Vue" in offlineLibraries))
            }
            val destination = request.requestHeaders.entries
                .firstOrNull { it.key.equals("Sec-Fetch-Dest", ignoreCase = true) }?.value
            val scriptRequest = scriptsEnabled && !request.isRedirect && (destination == null || destination == "script")
            if (url.startsWith("$origin/frame/") && url.endsWith("/initial-data.js")) {
                val initialDataRoute = routes.values.firstOrNull { it.initialDataUrl == url } ?: return denied()
                if (!scriptRequest || initialDataRoute.unloaded.get() || initialDataRoute.initialDataServed ||
                    request.requestHeaders.keys.any {
                        it.equals("Cookie", true) || it.equals("Authorization", true)
                    }) return denied()
                val data = runCatching { initialDataSource?.open() }.getOrNull() ?: return denied()
                initialDataRoute.initialDataServed = true
                return response(
                    SCRIPT_MIME,
                    revocableScriptStream(data, initialDataRoute.initialDataPermit),
                    documentPolicy(),
                )
            }
            // 和文档位于相同目录以保留相对导入基址；只向已加载的当前文档提供登记的模块。
            if (url.startsWith("$origin/frame/") && url.endsWith(".mjs")) {
                val base = url.substringBeforeLast(BACKGROUND_SUFFIX, "")
                val index = url.substringAfterLast(BACKGROUND_SUFFIX).removeSuffix(".mjs").toIntOrNull()
                val bytes = index?.let(backgroundScripts::getOrNull)
                if (!scriptRequest || bytes == null || url != "$base$BACKGROUND_SUFFIX$index.mjs" ||
                    routes.values.none { it.url == base && !it.unloaded.get() }) return denied()
                return response(SCRIPT_MIME, revocableScriptStream(bytes, scriptReadPermit), documentPolicy())
            }
            val script = scripts[url]
            if (script != null) {
                val loaded = !firstHostScript.get() || routes.values.any { !it.unloaded.get() } || background.descriptors().length() > 0
                if (!scriptRequest || !loaded) return denied()
                return response(
                    script.mime,
                    revocableScriptStream(script.bytes, vendorScriptPermit),
                    documentPolicy(),
                    cacheControl = "public, max-age=31536000, immutable",
                )
            }
            val name = resolve(url)
            if (name != null) {
                deferredPolicy = documentPolicy()
                when {
                    url.startsWith("$origin/assets/") -> localAssetRequest = true
                    url.startsWith("$ASSET_ORIGIN/assets/") -> sharedAssetRequest = true
                    else -> localAssetUri = Uri.parse("$origin/assets/$name")
                }
                null
            } else if (url.startsWith("$ASSET_ORIGIN/assets/")) {
                deferredPolicy = documentPolicy()
                sharedAssetRequest = true
                null
            } else if (externalResourcesEnabled && !request.isForMainFrame && url.startsWith("https://")) {
                // 外网 URL 经共享授权、重定向与响应流预算；拒绝响应不会落回 WebView 网络栈。
                deferredPolicy = documentPolicy()
                localAssetRequest = true
                externalRequest = true
                null
            } else {
                denied()
            }
        }
        if (immediate != null) return immediate
        val policy = deferredPolicy ?: return denied()
        val routed = when {
            sharedAssetRequest -> sharedAssetRouter.shouldInterceptRequest(request)
            localAssetUri != null -> assetRouter.shouldInterceptRequest(localAssetUri!!)
            localAssetRequest -> assetRouter.shouldInterceptRequest(request)
            else -> return denied()
        }
        if (externalRequest && routed.statusCode != 200 &&
            routed.responseHeaders?.get(NyxWebAssetRouter.HEADER_FALLBACK_NETWORK) == "1") {
            routed.data?.close()
            if (synchronized(this) { !closed && resourceSessionAdmitted() && externalResourcesEnabled && isAllowedExternalUrl(url, request.requestHeaders) }) {
                return null
            }
            return denied()
        }
        return routedResponse(routed, policy)
    }

    private fun routedResponse(routed: WebResourceResponse, policy: String): WebResourceResponse {
        if (routed.statusCode != 200) {
            routed.data?.close()
            return denied()
        }
        val type = routed.mimeType ?: run {
            routed.data?.close()
            return denied()
        }
        val data = routed.data ?: ByteArray(0).inputStream()
        return response(type, data, policy, cacheControl = routed.responseHeaders?.get("Cache-Control") ?: "no-store")
    }

    private fun isAllowedExternalUrl(url: String, headers: Map<String, String>?): Boolean {
        if (url.length > MAX_EXTERNAL_URL || url.any { it <= ' ' || it == '\\' }) return false
        if (headers != null && headers.keys.any {
                it.equals("Cookie", true) || it.equals("Authorization", true) ||
                    it.equals("Proxy-Authorization", true) || it.equals("Range", true)
            }) return false
        return try {
            val uri = URI(url)
            val host = uri.host?.lowercase(java.util.Locale.ROOT) ?: return false
            uri.scheme == "https" && host.contains('.') && !host.endsWith(".invalid") &&
                host != "localhost" && !host.endsWith(".localhost") &&
                uri.rawAuthority == host && uri.rawUserInfo == null && uri.port == -1 &&
                uri.rawFragment == null && !unsafeExternalPath.containsMatchIn(uri.rawPath.orEmpty()) &&
                uri.rawPath.orEmpty().split('/').none { it == "." || it == ".." } &&
                !origin.equals("https://$host", true) &&
                !ASSET_ORIGIN.equals("https://$host", true) &&
                !SCRIPT_ORIGIN.equals("https://$host", true)
        } catch (_: Exception) { false }
    }

    @Synchronized fun close() {
        closed = true
        background.close()
        assetRouter.revoke()
        sharedAssetRouter.revoke()
        scriptCacheOwner?.let(sharedResourceCache::revoke)
        scriptCacheOwner = null
        routes.values.forEach { it.initialDataPermit.set(false) }
        routes.clear()
        documents = emptyList()
        files = emptyMap()
        aliases = emptyMap()
        scripts = emptyMap()
        offlineLibraries = emptyMap()
        scriptReadPermit.set(false)
        vendorScriptPermit.set(false)
        hostInitialDataPermit.set(false)
        bridgeScript = ""
        initialDataSource?.close()
        initialDataSource = null
    }

    private val resourceSources get() = "'self' $ASSET_ORIGIN " + aliases.keys.joinToString(" ") +
        if (externalResourcesEnabled) " https:" else ""
    // 获准脚本可在父页原模块环境导入已登记的本地模块；静态卡片保持静态策略。
    private val hostPolicy get() = run {
        val connect = if (externalResourcesEnabled) "https: wss: data: blob:" else "'none'"
        val media = if (externalResourcesEnabled) "https: data: blob:" else "'none'"
        val worker = if (scriptsEnabled) "'self' blob:" else "'none'"
        val frame = if (externalResourcesEnabled) "'self' https: data: blob:" else "'self' data: blob:"
        val script = if (scriptsEnabled) {
            "'self' 'unsafe-inline' 'unsafe-eval' ${scripts.keys.joinToString(" ")}" +
                if (externalResourcesEnabled) " https: blob:" else ""
        } else {
            "'self'"
        }
        "default-src 'none'; connect-src $connect; worker-src $worker; " +
            "object-src 'none'; media-src $media; base-uri 'none'; form-action 'none'; " +
            "manifest-src 'none'; " +
            "script-src $script; style-src 'unsafe-inline' $resourceSources data: blob:; " +
            "img-src $resourceSources data: blob:; font-src $resourceSources data: blob:; " +
            "frame-src $frame; child-src $frame; frame-ancestors 'none'"
    }
    // Vue 模板编译只在登记了固定审核版本的脚本文档放行，与外链开关无关。
    private fun documentPolicy(moduleUrls: List<String> = emptyList(), reviewedVue: Boolean = false): String {
        val net = if (externalResourcesEnabled) " https:" else ""
        val sources = resourceSources
        val inline = if (scriptsEnabled) "'unsafe-inline'" else "'none'"
        val eval = if (scriptsEnabled && (reviewedVue || externalResourcesEnabled)) " 'unsafe-eval'" else ""
        val blob = if (scriptsEnabled && externalResourcesEnabled) " blob:" else ""
        val script = (listOf(inline) + scripts.keys + moduleUrls).joinToString(" ") + eval + blob + net
        // 脚本帧与兼容父页同源，作者可按酒馆习惯访问 window.parent；表单提交按酒馆运行时放行。
        val sandbox = if (scriptsEnabled) "allow-scripts allow-same-origin allow-modals allow-forms allow-popups" else "allow-same-origin"
        val connect = if (externalResourcesEnabled) "https: wss: data: blob:" else "'none'"
        val media = if (externalResourcesEnabled) "https: data: blob:" else "'none'"
        val worker = if (scriptsEnabled) "'self' blob:" else "'none'"
        val frame = if (externalResourcesEnabled) "'self' https: data: blob:" else "'self' data: blob:"
        return "default-src 'none'; connect-src $connect; worker-src $worker; " +
            "object-src 'none'; media-src $media; base-uri 'none'; form-action 'none'; " +
            "manifest-src 'none'; " +
            "script-src $script; script-src-elem $script; style-src 'unsafe-inline' $sources data: blob:; " +
            "img-src $sources data: blob:; font-src $sources data: blob:; frame-src $frame; child-src $frame; frame-ancestors 'self'; " +
            "sandbox $sandbox"
    }

    // WebResourceRequest 没有发起 iframe 的身份；任一文档被撤销时，保守地中止全部未读完的脚本响应。
    private fun revocableScriptStream(bytes: ByteArray, permit: AtomicBoolean): InputStream =
        revocableScriptStream(bytes.inputStream(), permit)

    private fun revocableScriptStream(input: InputStream, permit: AtomicBoolean): InputStream =
        object : FilterInputStream(input) {
            private fun checkPermit() {
                if (!permit.get()) throw IOException("Sandbox script response revoked")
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

    private fun denied() = response(
        "text/plain",
        byteArrayOf(),
        "default-src 'none'; connect-src 'none'; worker-src 'none'; object-src 'none'; media-src 'none'; base-uri 'none'; form-action 'none'; manifest-src 'none'; script-src 'none'",
        403,
    )

    companion object {
        private const val NATIVE_TRANSPORT_UNAVAILABLE = "unavailable"
        private const val NATIVE_TRANSPORT_WEB_MESSAGE = "web-message"
        private const val NATIVE_TRANSPORT_PROMPT = "prompt"
        // 与插件共用同一总字节 LRU 与在途预算。
        private val sharedResourceCache = NyxWebResourceCache.shared
        private const val MAX_EXTERNAL_URL = 16384
        private const val MAX_REDIRECTS = 5
        private val REDIRECT_CODES = setOf(301, 302, 303, 307, 308)
        private val unsafeExternalPath = Regex("(?i)%(?:2f|5c|2e|25|00)|[\\x00-\\x20]")
        const val ASSET_ORIGIN = "https://nyx-compat-assets.invalid"
        const val SCRIPT_ORIGIN = "https://nyx-compat-scripts.invalid"
        private const val SCRIPT_MIME = "text/javascript"
        @Volatile private var assetManager: AssetManager? = null
        private val bundledVendorCache = ConcurrentHashMap<String, ByteArray>()

        fun initAssetManager(assets: AssetManager) {
            if (assetManager == null) {
                assetManager = assets
            }
        }

        private fun loadBundledVendorScript(name: String): ByteArray? {
            bundledVendorCache[name]?.let { return it }
            val assets = assetManager ?: return null
            val bytes = runCatching {
                assets.open("flutter_assets/assets/script_sandbox/$name").use { it.readBytes() }
            }.getOrNull() ?: return null
            bundledVendorCache.putIfAbsent(name, bytes)
            return bundledVendorCache[name] ?: bytes
        }
        private val reviewedLibraries = mapOf(
            "_" to ("vendor/lodash-4.18.1.js" to
                "6b241bbceb019f0139a6a8ef201e8485702de6eb56553d71315a27c81cf9ee0e"),
            // 酒馆脚本按浏览器全局使用 jQuery；同一审核字节同时满足两个全局名。
            "\$" to ("vendor/jquery-3.7.1.js" to
                "8659d34a5a8b6dbd88a87fb4e22401851c65f5dc93fbadca1b2d207901e035c5"),
            "jQuery" to ("vendor/jquery-3.7.1.js" to
                "8659d34a5a8b6dbd88a87fb4e22401851c65f5dc93fbadca1b2d207901e035c5"),
            "Vue" to ("vendor/vue/3.5.13/vue.esm-browser.prod.js" to
                "e28585ba6e1f47ab53e4784ccef9d7522437f58391b3dce7ddddce2532d6955e"),
            // 全局 z 跟随上游 JS-Slash-Runner 的 Zod 4；Zod 3 的精确 URL 仍保留。
            "z" to ("vendor/zod-4.4.3.js" to
                "253818b07a88cf19fa3eb732379faae025235226c95d604d125e43c8ad0a16d6"),
            // YAML 全局必须提供上游 yaml 2 的 Document API；js-yaml 精确导入地址仍独立保留。
            "YAML" to ("vendor/yaml-2.9.1.js" to
                "f2703002fda7bee0a10aa1b91ec594fb94024be8fa071bba4ef115ba1b77291b"),
        )
        private const val BACKGROUND_SUFFIX = "-background-"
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
        // #nyx-root 是宿主自有节点的唯一根；#chat 以 display:contents 提供酒馆阅读区结构，不另占盒子或滚动范围。
        private val surfaceHtml = "<!doctype html><html><head><meta name='viewport' " +
            "content='width=device-width,initial-scale=1'><link rel='stylesheet' href='/host.css'>" +
            "</head><body><div id='nyx-root'><div id='chat'><main id='frames'></main></div></div>" +
            "<script src='/host.js'></script></body></html>"
        private val surfaceCss = "html,body{margin:0;background:transparent;width:100%;overflow-x:hidden;overflow-anchor:none}" +
            "#nyx-root{width:100%;min-width:0}#chat{display:contents}" +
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
            if (url.startsWith("/") && !url.startsWith("//")) {
                val local = url.removePrefix("/")
                return path.matches(local) && local.split('/').none { it == "." || it == ".." }
            }
            val match = scriptAlias.matchEntire(url) ?: return false
            val host = match.groupValues[1]
            return host.length <= 253 && "https://$host" != ASSET_ORIGIN && "https://$host" != SCRIPT_ORIGIN &&
                match.groupValues[2].split('/').none { it == "." || it == ".." }
        }

        // UUID 形式的子域保持 Dart 侧文档地址校验不变；只由本机会话标识派生，不含用户内容。
        private fun stableOrigin(sessionId: String): String =
            "https://${UUID.nameUUIDFromBytes("nyx-card-origin:$sessionId".toByteArray(Charsets.UTF_8))}.invalid"

        private fun validInteger(value: Any?, expected: Long): Boolean =
            (value is Int || value is Long) && (value as Number).toLong() == expected
    }
}
