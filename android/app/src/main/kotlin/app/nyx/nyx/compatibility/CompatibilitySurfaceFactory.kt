// 注册每会话唯一的 Android 卡片面，隔离 WebView 生命周期并转交固定宿主命令。
package app.nyx.nyx.compatibility

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.ConsoleMessage
import android.webkit.GeolocationPermissions
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.widget.FrameLayout
import app.nyx.nyx.webview.NyxWebHostView
import app.nyx.nyx.webview.NyxWebMessageBridge
import app.nyx.nyx.webview.NyxWebProfileLease
import app.nyx.nyx.webview.NyxWebViewCore
import app.nyx.nyx.webview.EventsStreamHandler
import app.nyx.nyx.webview.NyxWebHostControlApi
import app.nyx.nyx.webview.WebHostCapabilitiesMessage
import app.nyx.nyx.webview.WebHostCommandOutcome
import app.nyx.nyx.webview.WebHostCommandResult
import app.nyx.nyx.webview.WebHostEventKind
import app.nyx.nyx.webview.WebHostEventMessage
import app.nyx.nyx.webview.WebHostFailureCode
import app.nyx.nyx.webview.WebHostFailureMessage
import app.nyx.nyx.webview.WebHostFrameMeasurementResult
import app.nyx.nyx.webview.WebHostScopeMessage
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

// 共享宿主视图唯一工厂；创建参数 kind=plugin 时承载本地插件，其余为酒馆卡片。
class CompatibilitySurfaceFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        if (app.nyx.nyx.plugins.LocalPluginView.matches(args)) {
            app.nyx.nyx.plugins.LocalPluginView(context, messenger, viewId.toString())
        } else {
            CompatibilityPlatformView(context, messenger, viewId.toString())
        }

    companion object {
        const val TYPE = "app.nyx/compatibility_surface"
        private var wholeDocumentDrawEnabled = false

        internal fun ensureWholeDocumentDraw() {
            if (!wholeDocumentDrawEnabled) {
                wholeDocumentDrawEnabled = true
                runCatching { WebView.enableSlowWholeDocumentDraw() }
            }
        }

        fun registerWith(engine: FlutterEngine) {
            ensureWholeDocumentDraw()
            engine.platformViewsController.registry.registerViewFactory(
                TYPE, CompatibilitySurfaceFactory(engine.dartExecutor.binaryMessenger),
            )
        }
    }
}

// 平台视图及通道均在 UI 线程执行；跨引擎也不允许同会话有第二个 surface。
private object CompatibilityLeases {
    private val owners = mutableMapOf<String, Any>()

    fun claim(sessionId: String, owner: Any): Boolean {
        if (owners[sessionId] != null && owners[sessionId] !== owner) {
            return false
        }
        owners[sessionId] = owner
        return true
    }

    fun release(sessionId: String, owner: Any) {
        if (owners[sessionId] === owner) {
            owners.remove(sessionId)
        }
    }
}

// 统一处理宿主提示的身份判定、就绪握手与业务回执，不改变业务桥的授权规则。
private class CompatibilityPromptInteraction(
    private val isCurrent: (WebView) -> Boolean,
    private val page: String,
    private val readyPrompt: String,
    private val onReady: (WebView) -> Unit,
    private val accept: (String, String) -> Boolean,
) {
    fun handle(view: WebView, url: String, message: String, result: JsPromptResult): Boolean {
        if (!isCurrent(view)) {
            result.cancel()
        } else if (readyPrompt.isNotEmpty() && url == page && message == readyPrompt) {
            result.cancel()
            // 仅明确不支持现代消息桥时启用旧握手；两种就绪通道互斥。
            onReady(view)
        } else if (accept(url, message)) {
            result.confirm("accepted")
        } else {
            result.cancel()
        }
        return true
    }
}

private class CompatibilityPlatformView(
    context: Context,
    messenger: BinaryMessenger,
    instanceSuffix: String,
) : PlatformView {
    private val pigeonHost = CompatibilityPigeonHost(
        messenger, instanceSuffix, ::dispatchCommand,
        completeScript = { scriptRelay?.completeFromPigeon(it) == true },
        cancelScript = { scriptRelay?.cancelFromPigeon(it) == true },
    )
    private val container = CompatibilityViewContainer(context)
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var web: WebView? = null
    @Volatile private var webOwner: NyxWebHostView? = null
    @Volatile private var resourceOwner: NyxWebHostView? = null
    private var messageBridge: NyxWebMessageBridge? = null
    private var bridgeTransport = "prompt"
    private var surfaceMount = 0L
    @Volatile private var surfaceScope: Triple<String, Long, Long>? = null
    @Volatile private var resources: CompatibilityResources? = null
    private var ready = false
    @Volatile private var disposed = false
    private var projectionUpdating = false
    private val generations = CompatibilityGenerationFence()
    private val diagnostics = CompatibilityLifecycleDiagnostics(CompatibilityHostKind.CARD)
    private val pending = mutableMapOf<MethodChannel.Result, Runnable>()
    private var activationDeadline: Runnable? = null
    private var sampling = false
    private var lastStatus: String? = null
    private var statusMonitor: Runnable? = null
    private var pendingHostReady = false
    private var pausedForVisibility = false
    private var scriptRelay: CompatibilityScriptRelay? = null
    private var scriptStateRevision = -1L
    private var scriptStateUpdating = false
    private var backgroundWanted = false
    private var backgroundMounted = false
    private var backgroundApplied = false
    private var backgroundCommand: Runnable? = null
    private var backgroundCommandCompletion: ((String) -> Unit)? = null
    init {
        pigeonHost.register()
        container.lifecycleChanged = ::updateLifecycle
        trace(CompatibilityLifecycleEvent.CREATED)
    }

    private fun dispatchCommand(method: String, input: Map<String, Any?>, result: MethodChannel.Result) {
        try {
            rejectUnless(!disposed, "unavailable")
            if (web != null && webOwner?.view !== web && method != "start" && method != "stop") {
                fail("unavailable")
                throw CompatibilityRejection("unavailable")
            }
            if (projectionUpdating && method !in setOf("start", "stop", "getCapabilities"))
                throw CompatibilityRejection("busy")
            when (method) {
                "getCapabilities" -> {
                    rejectUnless(input.isEmpty())
                    result.success(if (Build.VERSION.SDK_INT >= 26)
                        mapOf(CompatibilityBackgroundScripts.PROTOCOL to CompatibilityBackgroundScripts.VERSION)
                    else emptyMap<String, Int>())
                }
                "start" -> {
                    rejectUnless(Build.VERSION.SDK_INT >= 26, "unavailable")
                    val rawSession = input["sessionId"] as? String ?: throw CompatibilityRejection("invalid_input")
                    val rawEpoch = compatibilityInteger(input["epoch"], 0)
                    val rawGeneration = compatibilityInteger(input["generation"], 1)
                    if (!generations.allows(rawSession, rawEpoch, rawGeneration))
                        throw CompatibilityRejection("invalid_input")
                    val nextMount = Math.addExact(surfaceMount, 1L)
                    val nextScope = Triple(rawSession, rawEpoch, rawGeneration)
                    val startSnapshot = LinkedHashMap(input)
                    val next = CompatibilityResources(startSnapshot, nextMount) { id, epoch, generation ->
                        val owner = resourceOwner
                        !disposed && owner != null && owner.view != null &&
                            webOwner === owner && web === owner.view && resources?.let { current ->
                                current.sessionId == id && current.epoch == epoch && current.generation == generation
                            } == true && surfaceScope == nextScope
                    }
                    // start 尚未创建 owner 时仅允许构造候选资源；不可对候选下发可读授权。
                    if (!generations.allows(next.sessionId, next.epoch, next.generation)) {
                        next.close()
                        throw CompatibilityRejection("invalid_input")
                    }
                    if (!CompatibilityLeases.claim(next.sessionId, this)) {
                        next.close()
                        throw CompatibilityRejection("busy")
                    }
                    stop(releaseLease = false)
                    generations.accept(next.sessionId, next.epoch, next.generation)
                    surfaceMount = nextMount
                    surfaceScope = nextScope
                    resources = next
                    resourceOwner = null
                    scriptStateRevision = -1L
                    backgroundWanted = false
                    trace(CompatibilityLifecycleEvent.START_ACCEPTED)
                    // start 可以先于 AndroidView 附着；真正的创建只在可见时发生。
                    updateLifecycle()
                    result.success(true)
                }
                "stop" -> {
                    if (resources?.matches(input) == true) {
                        stop()
                    }
                    result.success(null)
                }
                "setBackgroundScriptsActive" -> {
                    rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "active"))
                    val active = input["active"] as? Boolean ?: throw CompatibilityRejection("invalid_input")
                    val current = resources
                    if (current == null || !ready || !current.backgroundRequested || !current.matches(input)) {
                        result.success("unavailable")
                        return
                    }
                    finishBackgroundCommand("superseded")
                    backgroundWanted = active
                    backgroundCommandCompletion = { outcome -> result.success(outcome) }
                    syncBackground(current)
                }
                "syncProjection" -> {
                    val current = resources
                    if (current == null || !ready || !current.matches(input)) {
                        result.success(null)
                        return
                    }
                    val keys = setOf("sessionId", "epoch", "generation", "revision", "frames")
                    rejectUnless(input.keys.containsAll(keys) && input.keys.all { it in keys || it == "bridgeScript" })
                    rejectUnless(pending.size < 16 && !scriptStateUpdating, "busy")
                    val revision = compatibilityInteger(input["revision"], 2)
                    if (input.containsKey("bridgeScript")) current.updateBridgeScript(input["bridgeScript"])
                    scriptRelay?.revoke("stale", messagesOnly = true)
                    val config = current.replace(input["frames"], revision)
                    projectionUpdating = true
                    lastStatus = null
                    evaluate(current, "syncProjection", config, result) {
                        updateLifecycle()
                    }
                }
                "syncScriptState" -> {
                    val current = resources
                    if (current == null || !current.matches(input)) {
                        result.success(null)
                        return
                    }
                    val keys = setOf("sessionId", "epoch", "generation", "state", "bridgeScript")
                    rejectUnless(input.keys == keys && current.scriptsEnabled && ready, "unavailable")
                    rejectUnless(pending.size < 16 && !scriptStateUpdating, "busy")
                    val rawState = input["state"] as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
                    val stateRevision = compatibilityInteger(rawState["revision"], 0)
                    val allowRevisionRollback = rawState["allowRevisionRollback"] == true
                    rejectUnless(!rawState.containsKey("allowRevisionRollback") ||
                        rawState["allowRevisionRollback"] is Boolean, "invalid_input")
                    if (!allowRevisionRollback) {
                        rejectUnless(stateRevision >= scriptStateRevision, "stale")
                    }
                    val stateForSync = rawState.filterKeys { it != "allowRevisionRollback" }
                    val snapshot = CompatibilityScriptProtocol.json(stateForSync) as? JSONObject
                        ?: throw CompatibilityRejection("invalid_input")
                    val bridgeScript = CompatibilityScriptProtocol.bridgeScript(input["bridgeScript"])
                    rejectUnless(bridgeScript.isNotBlank())
                    scriptStateUpdating = true
                    // 状态修订只在同代 JavaScript 明确接受后发布，false/超时会结束失配宿主。
                    evaluate(current, "syncScriptState", JSONObject()
                        .put("state", snapshot)
                        .put("allowRevisionRollback", allowRevisionRollback), result) {
                        scriptStateRevision = stateRevision
                        current.updateBridgeScript(bridgeScript)
                    }
                }
                "scriptEvent" -> {
                    val current = resources
                    if (current == null || !current.matches(input) || !current.scriptsEnabled || !ready) {
                        result.success(false)
                        return
                    }
                    val keys = setOf("sessionId", "epoch", "generation", "revision", "frameId",
                        "documentUrl", "documentLeaseId", "eventId", "event", "listenerId", "args")
                    rejectUnless(input.keys == keys)
                    rejectUnless(pending.size < 16, "busy")
                    val revision = compatibilityInteger(input["revision"], 0)
                    val frameId = input["frameId"] as? String ?: throw CompatibilityRejection("invalid_input")
                    rejectUnless(CompatibilityResources.identifier.matches(frameId))
                    val documentUrl = input["documentUrl"] as? String ?: throw CompatibilityRejection("invalid_input")
                    if (current.scriptToken(frameId, documentUrl, revision) == null) {
                        result.success(false)
                        return
                    }
                    fun field(key: String): String {
                        val value = input[key] as? String ?: throw CompatibilityRejection("invalid_input")
                        rejectUnless(value.isNotBlank() && value.length <= 128 &&
                            value.none { it.code < 32 || it.code == 127 })
                        return value
                    }
                    val documentLeaseId = field("documentLeaseId")
                    val documentMount = scriptRelay?.documentMount(frameId, documentUrl, revision, documentLeaseId)
                    if (documentMount == null) {
                        result.success(false)
                        return
                    }
                    val eventId = field("eventId")
                    val event = field("event")
                    val listenerId = field("listenerId")
                    val args = input["args"] as? List<*> ?: throw CompatibilityRejection("invalid_input")
                    rejectUnless(args.size <= 64)
                    val payloadArgs = CompatibilityScriptProtocol.json(args) as? JSONArray
                        ?: throw CompatibilityRejection("invalid_input")
                    val payload = JSONObject().put("sessionId", current.sessionId)
                        .put("epoch", current.epoch).put("generation", current.generation)
                        .put("mount", documentMount).put("documentLeaseId", documentLeaseId)
                        .put("id", frameId)
                        .put("revision", revision)
                        .put("documentUrl", documentUrl)
                        .put("eventId", eventId)
                        .put("event", event)
                        .put("listenerId", listenerId)
                        .put("args", payloadArgs)
                    evaluate(current, "deliverScriptEvent", payload, result)
                }
                "destroyFrame", "rebuildFrame", "measureFrame", "setViewportHeight" -> {
                    val current = resources
                    if (current == null || !ready || !current.matches(input)) {
                        result.success(null)
                        return
                    }
                    rejectUnless(pending.size < 16, "busy")
                    var args = JSONObject()
                    if (method == "setViewportHeight") {
                        rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "height"))
                        val height = input["height"] as? Number ?: throw CompatibilityRejection("invalid_input")
                        rejectUnless(height.toDouble().isFinite() && height.toDouble() in 1.0..8192.0)
                        args.put("height", height)
                    } else {
                        rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "id"))
                        val id = input["id"] as? String ?: throw CompatibilityRejection("invalid_input")
                        rejectUnless(CompatibilityResources.identifier.matches(id))
                        if (!current.hasDocument(id)) {
                            result.success(null)
                            return
                        }
                        args.put("id", id)
                        if (method == "rebuildFrame" || method == "destroyFrame") scriptRelay?.revoke(frameId = id)
                        if (method == "rebuildFrame") {
                            args = current.rebuildFrame(id)
                        } else if (method == "destroyFrame") {
                            current.revokeFrame(id)
                        }
                    }
                    evaluate(current, method, args, result)
                }
                else -> result.notImplemented()
            }
        } catch (error: CompatibilityRejection) {
            result.error(error.code, "Compatibility operation rejected", null)
        } catch (_: Exception) {
            result.error("failed", "Compatibility operation failed", null)
        }
    }

    private fun updateLifecycle() {
        val current = resources ?: return
        if (projectionUpdating) return
        if (disposed) return
        if (!container.visibleForRendering) {
            // 弹层、底部菜单、键盘或切会话后台驻留时不销毁 WebView，暂停轮询并休眠离屏渲染以保留状态且释放瓦片缓存。
            statusMonitor?.let(main::removeCallbacks)
            statusMonitor = null
            webOwner?.setActive(false)
            syncBackground(current)
            pausedForVisibility = web != null
            return
        }
        if (web != null) {
            webOwner?.setActive(true)
            pausedForVisibility = false
            if (!ready && pendingHostReady) {
                pendingHostReady = false
                completeReady(current, web!!)
            } else if (ready) {
                if (statusMonitor == null) monitorStatus(current, web!!)
                syncBackground(current)
            }
            return
        }
        if (!CompatibilityNativeStarts.acquire(CompatibilityHostKind.CARD, current.sessionId)) {
            trace(CompatibilityLifecycleEvent.START_BLOCKED)
            fail("unavailable")
            return
        }
        try {
            start(current)
        } catch (error: CompatibilityRejection) {
            fail(error.code)
        } catch (_: Exception) {
            fail()
        }
    }

    private fun hostCurrent(current: CompatibilityResources, view: WebView): Boolean {
        val owner = webOwner ?: return false
        return !disposed && resources === current && web === view && resourceOwner === owner && owner.view === view
    }

    private fun completeReady(current: CompatibilityResources, view: WebView) {
        if (!hostCurrent(current, view) || view.url != current.page || ready) return
        activationDeadline?.let(main::removeCallbacks)
        activationDeadline = null
        ready = true
        trace(CompatibilityLifecycleEvent.READY)
        state(current, "ready")
        monitorStatus(current, view)
        syncBackground(current)
    }

    private fun syncBackground(current: CompatibilityResources) {
        if (!ready || resources !== current || !current.backgroundRequested) {
            finishBackgroundCommand("unavailable")
            return
        }
        val view = web?.takeIf { hostCurrent(current, it) } ?: run {
            finishBackgroundCommand("unavailable")
            return
        }
        val active = backgroundWanted && container.visibleForRendering
        // 意图反转时先撤销读取和终态身份，不等待旧 JavaScript 回执。
        if (!active && backgroundMounted) {
            backgroundMounted = false
            for (document in current.revokeBackground()) {
                scriptRelay?.revoke("closed", frameId = document.runtimeId)
                reportBackground(current, document, "revoked")
            }
        }
        // 同一时刻只允许一个 evaluate；可见性抖动不能不断重置 watchdog。
        if (backgroundCommand != null) return
        if (active == backgroundMounted && active == backgroundApplied) {
            finishBackgroundCommand(if (backgroundWanted && !active) "deferred" else "applied")
            return
        }
        backgroundMounted = active
        val frames = if (active) current.activateBackground() else JSONArray()
        val deadline = object : Runnable {
            override fun run() {
                if (backgroundCommand === this && resources === current && web === view) fail()
            }
        }
        backgroundCommand = deadline
        try {
            if (!main.postDelayed(deadline, 3000)) {
                fail()
                return
            }
            val args = compatibilityQuote(JSONObject().put("frames", frames).toString())
            view.evaluateJavascript("window.__nyxCompatibility.dispatch('setBackgroundFrames',JSON.parse($args))") { raw ->
                if (!hostCurrent(current, view) || backgroundCommand !== deadline) return@evaluateJavascript
                backgroundCommand = null
                main.removeCallbacks(deadline)
                if (raw != "true") {
                    fail()
                    return@evaluateJavascript
                }
                backgroundApplied = active
                // 旧命令只结束自己的安装，再串行协调当前意图，不覆盖新请求。
                syncBackground(current)
            }
        } catch (_: Exception) {
            fail()
        }
    }

    private fun finishBackgroundCommand(outcome: String) {
        val completion = backgroundCommandCompletion
        backgroundCommandCompletion = null
        if (completion != null) runCatching { completion(outcome) }
    }

    private fun backgroundPrompt(current: CompatibilityResources, url: String, message: String): Boolean {
        if (!current.backgroundRequested || !backgroundMounted || !backgroundWanted ||
            !container.visibleForRendering || url != current.page || web?.url != current.page ||
            !message.startsWith(current.backgroundStatusPrompt) || message.length > 1024) return false
        return try {
            val payload = JSONObject(message.substring(current.backgroundStatusPrompt.length))
            if (payload.keys().asSequence().toSet() !=
                setOf("documentKind", "id", "revision", "documentUrl", "nonce", "mount", "state") ||
                payload.opt("documentKind") != CompatibilityBackgroundScripts.KIND) return false
            val id = payload.opt("id") as? String ?: return false
            val revision = compatibilityInteger(payload.opt("revision"), 1)
            val documentUrl = payload.opt("documentUrl") as? String ?: return false
            val nonce = payload.opt("nonce") as? String ?: return false
            val mount = compatibilityInteger(payload.opt("mount"), 1)
            val status = payload.opt("state") as? String ?: return false
            if (status !in setOf("ready", "failed", "timeout")) return false
            val document = current.backgroundStatus(id, revision, documentUrl, nonce, mount, status) ?: return false
            if (status != "ready") scriptRelay?.revoke("unavailable", frameId = document.runtimeId)
            reportBackground(current, document, status)
            true
        } catch (_: Exception) { false }
    }

    private fun reportBackground(current: CompatibilityResources, document: CompatibilityBackgroundScripts.Document, status: String) {
        val payload = current.scope + document.identity() + ("state" to status)
        pigeonHost.publish("backgroundScriptState", payload)
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun start(current: CompatibilityResources) {
        sampling = false
        lastStatus = null
        pendingHostReady = false
        CompatibilitySurfaceFactory.ensureWholeDocumentDraw()
        // 按卡+会话派生稳定的持久 Profile；正常关闭只归还租约，localStorage 等数据留到显式清理。
        val profile = NyxWebProfileLease.acquirePersistent(
            CompatibilityProfiles.name(cardId = null, sessionId = current.sessionId))
            ?: throw CompatibilityRejection("web_profile_unavailable")
        var host: NyxWebHostView? = null
        val view = NyxWebHostView.create(container.context, profile) { configured ->
            host = NyxWebHostView.forView(configured)
            configured.settings.apply {
                javaScriptEnabled = true // 宿主自有脚本；作者脚本仅在显式开启的同源沙箱帧中执行。
                // 当前会话授权后允许 HTTPS 网络能力；资源仍必须经过本实例的受控拦截器。
                blockNetworkLoads = !current.externalResourcesEnabled
                setSupportMultipleWindows(true)
                // 同源卡帧经 window.parent 使用的 Web 存储落在本卡+会话的持久 Profile 内。
                domStorageEnabled = true
            }
        }.let { owner ->
            host = owner
            owner.view ?: throw CompatibilityRejection("unavailable")
        }
        webOwner = host
        resourceOwner = host
        web = view
        val activeOwner = checkNotNull(host)
        fun hostCurrent() = !disposed && web === view && resources === current &&
            webOwner === activeOwner && resourceOwner === activeOwner && activeOwner.view === view
        scriptRelay = CompatibilityScriptRelay(main, current, view,
            publishEvent = pigeonHost::publish,
        ) { hostCurrent() && !projectionUpdating }
        val bridgeResult = NyxWebMessageBridge.install(
            view, "NyxCompatibilityMessages", current.sessionId, current.epoch, current.generation,
            setOf(current.origin), setOf("host.ready", "script.request", "script.cancel"),
            isSessionCurrent = { id, epoch, generation -> hostCurrent() &&
                current.sessionId == id && current.epoch == epoch && current.generation == generation },
            onRequest = { request, reply ->
                if (request.method == "host.ready") {
                    if (request.requestId != "ready-${current.surfaceMount}" ||
                        request.params.keys().asSequence().toSet() != setOf("mount") ||
                        runCatching { compatibilityInteger(request.params.get("mount"), 1) }.getOrNull() != current.surfaceMount) {
                        reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    } else {
                        if (container.visibleForRendering) completeReady(current, view) else pendingHostReady = true
                        reply.success("{}")
                    }
                } else if (request.method == "script.request" || request.method == "script.cancel") {
                    if (scriptRelay?.acceptBridge(request, reply) != true)
                        reply.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
                } else reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            },
        )
        when (bridgeResult) {
            is NyxWebMessageBridge.InstallResult.Installed -> {
                messageBridge = bridgeResult.bridge
                bridgeTransport = "web-message"
            }
            is NyxWebMessageBridge.InstallResult.Failed -> when (bridgeResult.reason) {
                NyxWebMessageBridge.InstallFailure.UNSUPPORTED -> bridgeTransport = "prompt"
                else -> throw CompatibilityRejection("unavailable")
            }
        }
        current.setNativeTransport(bridgeTransport, current.surfaceMount)
        view.setBackgroundColor(0)
        view.isHorizontalScrollBarEnabled = false
        view.overScrollMode = View.OVER_SCROLL_NEVER
        view.settings.useWideViewPort = true
        view.settings.loadWithOverviewMode = false
        view.settings.setSupportZoom(false)
        view.isLongClickable = false
        view.setOnLongClickListener { true }
        view.setDownloadListener { _, _, _, _, _ -> }
        val promptInteraction = CompatibilityPromptInteraction(
            isCurrent = { it === view && hostCurrent() && view.url == current.page },
            page = current.page,
            readyPrompt = if (bridgeTransport == "prompt") current.hostReadyPrompt else "",
            onReady = { readyView ->
                if (!ready) {
                    if (container.visibleForRendering) {
                        completeReady(current, readyView)
                    } else {
                        // 短暂离屏（如 Reparenting/弹层）后恢复可见时立即完成就绪握手。
                        pendingHostReady = true
                    }
                }
            },
            accept = { url, message ->
                backgroundPrompt(current, url, message) ||
                    (bridgeTransport == "prompt" && scriptRelay?.accept(url, message) == true)
            },
        )
        view.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) =
                callback.invoke(origin, false, false)
            override fun onConsoleMessage(message: ConsoleMessage): Boolean {
                if (message.messageLevel() == ConsoleMessage.MessageLevel.ERROR) {
                    // 调试构建保留截断的错误正文，便于定位卡片脚本失败；发布构建只记录行号。
                    val debuggable = (view.context.applicationInfo.flags and
                        android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
                    val detail = if (debuggable) {
                        " " + message.message().replace('\n', ' ').take(500)
                    } else {
                        ""
                    }
                    android.util.Log.w("NyxCardJS", "card_console_error line=${message.lineNumber()}$detail")
                }
                return true
            }
            override fun onJsAlert(v: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onJsConfirm(v: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onJsPrompt(v: WebView, url: String, message: String, default: String?, result: JsPromptResult): Boolean =
                promptInteraction.handle(v, url, message, result)
            override fun onShowFileChooser(v: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                callback.onReceiveValue(null)
                return true
            }
        }
        view.webViewClient = object : NyxWebViewCore.RendererAwareClient() {
            override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest) = current.serve(request)
            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean =
                request.isForMainFrame || request.method != "GET" ||
                    !current.allowFrameNavigation(request.url.toString())
            @Suppress("OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(v: WebView, url: String) = true
            override fun onPageStarted(v: WebView, url: String, icon: Bitmap?) {
                if (v === web && resources === current && url != current.page) {
                    fail()
                }
            }
            override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (v === web && resources === current && request.isForMainFrame) {
                    fail()
                }
            }
            override fun onReceivedHttpError(v: WebView, request: WebResourceRequest, error: android.webkit.WebResourceResponse) {
                if (v === web && resources === current && request.isForMainFrame) fail()
            }
            override fun onRendererGone(view: WebView, didCrash: Boolean) {
                if (view === web && resources === current) {
                    trace(CompatibilityLifecycleEvent.RENDERER_GONE, didCrash)
                    fail("renderer_gone", rendererGone = true, didCrash = didCrash)
                }
            }
        }
        // 不注册 addJavascriptInterface；没有可供任意子 frame 调用的原生桥。
        container.addView(view, FrameLayout.LayoutParams(-1, -1))
        val deadline = Runnable {
            if (web === view && resources === current && !ready) fail()
        }
        activationDeadline = deadline
        main.postDelayed(deadline, 15000)
        trace(CompatibilityLifecycleEvent.LOAD_STARTED)
        view.loadUrl(current.page)
    }

    private fun monitorStatus(current: CompatibilityResources, view: WebView) {
        statusMonitor?.let(main::removeCallbacks)
        val monitor = object : Runnable {
            override fun run() {
                if (!hostCurrent(current, view) || !ready) return
                sampleStatus(current)
                if (hostCurrent(current, view) && ready) main.postDelayed(this, 200)
            }
        }
        statusMonitor = monitor
        main.post(monitor)
    }

    private fun evaluate(current: CompatibilityResources, method: String, args: JSONObject,
                         result: MethodChannel.Result, onAccepted: (() -> Unit)? = null) {
        val view = web
        val expectedRevision = current.revision
        val synchronizing = method == "syncProjection" || method == "syncScriptState"
        val frameId = args.optString("id").takeIf { it.isNotEmpty() }
        val frameToken = frameId?.let { current.frameToken(it) }
        if (view == null || webOwner?.view !== view || resources !== current || pending.size >= 16) {
            if (synchronizing && resources === current) fail()
            result.error("busy", "Compatibility operation unavailable", null)
            return
        }
        val deadline = Runnable {
            if (pending.remove(result) != null) {
                if (synchronizing && resources === current && web === view) fail()
                result.error("failed", "Compatibility operation timed out", null)
            }
        }
        pending[result] = deadline
        if (!main.postDelayed(deadline, 3000)) {
            pending.remove(result)
            if (synchronizing && resources === current) fail()
            result.error("unavailable", "Compatibility operation unavailable", null)
            return
        }
        try {
            val script = "window.__nyxCompatibility.dispatch(${compatibilityQuote(method)}," +
                "JSON.parse(${compatibilityQuote(CompatibilityScriptProtocol.encode(args))}))"
            view.evaluateJavascript(script) { raw ->
                if (pending.remove(result) == null) {
                    return@evaluateJavascript
                }
                main.removeCallbacks(deadline)
                if (view !== web || webOwner?.view !== view || resources !== current || !ready ||
                    current.revision != expectedRevision ||
                    (frameId != null && current.frameToken(frameId) !== frameToken)) {
                    if (synchronizing && resources === current && web === view) fail()
                    result.success(null)
                    return@evaluateJavascript
                }
                try {
                    rejectUnless(raw != null && raw.length <= 1024)
                    val decoded = JSONTokener(raw).nextValue()
                    val value: Any? = when (decoded) {
                        JSONObject.NULL -> null
                        is Boolean -> decoded
                        is JSONObject -> when (method) {
                            "measureFrame" -> mapOf(
                                "height" to decoded.getDouble("height"),
                                "viewportHeight" to decoded.getDouble("viewportHeight"),
                            )
                            else -> throw CompatibilityRejection("failed")
                        }
                        else -> throw CompatibilityRejection("failed")
                    }
                    if (synchronizing) {
                        if (value != true) {
                            fail()
                            result.success(false)
                            return@evaluateJavascript
                        }
                        if (method == "syncProjection") projectionUpdating = false
                        if (method == "syncScriptState") scriptStateUpdating = false
                        // 接受回调可能协调生命周期，必须先解除同步中的重入门。
                        onAccepted?.invoke()
                    }
                    result.success(value)
                } catch (_: Exception) {
                    if (synchronizing && resources === current) fail()
                    result.error("failed", "Compatibility result rejected", null)
                }
            }
        } catch (_: Exception) {
            if (pending.remove(result) != null) {
                main.removeCallbacks(deadline)
                if (synchronizing && resources === current) fail()
                result.error("failed", "Compatibility operation failed", null)
            }
        }
    }

    private fun state(current: CompatibilityResources, value: String, didCrash: Boolean? = null) {
        val failed = value != "ready"
        val payload = current.scope + mapOf("state" to if (failed) "failed" else "ready", "reason" to value) +
            (didCrash?.let { mapOf("didCrash" to it) } ?: emptyMap())
        pigeonHost.publish("state", payload)
    }

    private fun sampleStatus(current: CompatibilityResources) {
        if (sampling || resources !== current || !ready) return
        val view = web?.takeIf { hostCurrent(current, it) } ?: return
        sampling = true
        val script = "window.__nyxCompatibility.dispatch('readStatus',{})"
        try {
            view.evaluateJavascript(script) { raw ->
                if (!hostCurrent(current, view) || !ready) return@evaluateJavascript
                sampling = false
                if (raw == null || raw.length > 32768) return@evaluateJavascript
                try {
                    val decoded = JSONTokener(raw).nextValue()
                    if (decoded == JSONObject.NULL) return@evaluateJavascript
                    rejectUnless(decoded is JSONObject)
                    val status = decoded as JSONObject
                    rejectUnless(status.optLong("revision", -1) == current.revision)
                    status.optJSONObject("action")?.let { relayAction(current, it) }
                    val frames = status.optJSONArray("frames") ?: return@evaluateJavascript
                    rejectUnless(frames.length() <= 16)
                    val reports = JSONArray()
                    for (index in 0 until frames.length()) {
                        val frame = frames.optJSONObject(index) ?: continue
                        val id = frame.optString("id")
                        if (!current.hasDocument(id) || current.frameUrl(id) != frame.optString("url")) continue
                        val issues = frame.optJSONArray("issues") ?: JSONArray()
                        val safeIssues = JSONArray()
                        for (issueIndex in 0 until issues.length()) {
                            val issue = issues.optString(issueIndex)
                            if (issue in setOf("missing_resource", "unsupported_document", "layout_overflow", "load_failed", "script_failed")) safeIssues.put(issue)
                        }
                        val entry = JSONObject().put("id", id).put("issues", safeIssues)
                        val height = frame.optDouble("height", Double.NaN)
                        if (height.isFinite() && height in 1.0..32768.0) entry.put("height", height)
                        reports.put(entry)
                    }
                    val encoded = reports.toString()
                    if (encoded != lastStatus) {
                        lastStatus = encoded
                        val payload = current.scope + mapOf(
                            "revision" to current.revision,
                            "frames" to reports.toString(),
                        )
                        pigeonHost.publish("diagnostics", payload)
                    }
                } catch (_: Exception) {
                    // Diagnostic data is nonessential; reject malformed reports without UI-thread failure.
                }
            }
        } catch (_: Exception) { sampling = false }
    }

    private fun relayAction(current: CompatibilityResources, action: JSONObject) {
        if (current.scriptsEnabled) return
        val id = action.opt("id") as? String ?: return
        val url = action.opt("url") as? String ?: return
        if (current.frameUrl(id) != url) return
        val kind = action.opt("kind") as? String ?: return
        val text = action.opt("text") as? String
        when (kind) {
            "reply" -> if (text.isNullOrBlank() || text.length > 2048 || '\u0000' in text) return
            "continue" -> if (text != null) return
            else -> return
        }
        val payload = current.scope + mapOf(
            "id" to id, "revision" to current.revision, "kind" to kind, "text" to text,
        )
        pigeonHost.publish("cardAction", payload)
    }

    private fun fail(reason: String = "failed", rendererGone: Boolean = false, didCrash: Boolean? = null) {
        val current = resources ?: return
        if (!rendererGone) trace(CompatibilityLifecycleEvent.LOAD_FAILED)
        stop()
        state(current, reason, didCrash)
    }

    private fun stop(releaseLease: Boolean = true) {
        activationDeadline?.let(main::removeCallbacks)
        activationDeadline = null
        statusMonitor?.let(main::removeCallbacks)
        statusMonitor = null
        val previous = resources
        val view = web
        val retiringOwner = webOwner
        val retiringResourceOwner = resourceOwner
        // 先关闭跨线程资源与消息准入，随后才触发可能重入的撤销回调。
        resourceOwner = null
        backgroundWanted = false
        backgroundMounted = false
        backgroundApplied = false
        backgroundCommand?.let(main::removeCallbacks)
        backgroundCommand = null
        val backgroundCompletion = backgroundCommandCompletion
        backgroundCommandCompletion = null
        val revokedBackground = previous?.revokeBackground().orEmpty()
        scriptRelay?.close()
        scriptRelay = null
        if (view != null) trace(CompatibilityLifecycleEvent.DISPOSED)
        val retiringBridge = messageBridge
        messageBridge = null
        bridgeTransport = "prompt"
        if (retiringBridge != null) runCatching { retiringBridge.unbind() }
        // 先撤销身份和资源，再完成结果/调用 WebView；重入与迟到回调均不能碰到新一代。
        ready = false
        pendingHostReady = false
        pausedForVisibility = false
        sampling = false
        web = null
        webOwner = null
        resourceOwner = null
        surfaceScope = null
        resources = null
        previous?.close()
        scriptStateRevision = -1L
        scriptStateUpdating = false
        projectionUpdating = false
        if (previous != null) {
            if (releaseLease) CompatibilityLeases.release(previous.sessionId, this)
            for (document in revokedBackground) reportBackground(previous, document, "revoked")
        }
        if (backgroundCompletion != null) {
            runCatching { backgroundCompletion("unavailable") }
        }
        val cancelled = pending.toMap()
        pending.clear()
        for ((result, deadline) in cancelled) {
            main.removeCallbacks(deadline)
            runCatching { result.success(null) }
        }
        // renderer 回调内 owner 已封闭，dispose 幂等返回，最终仍由该 owner 的 finally 销毁。
        runCatching { retiringOwner?.dispose() }
        if (retiringResourceOwner !== retiringOwner) runCatching { retiringResourceOwner?.dispose() }
    }

    private fun trace(event: CompatibilityLifecycleEvent, didCrash: Boolean? = null) {
        diagnostics.record(event, resources?.generation ?: 0, container.visibleForRendering, didCrash)
    }

    override fun getView() = container

    override fun dispose() {
        if (disposed) return
        disposed = true
        container.lifecycleChanged = null
        pigeonHost.unregister()
        stop()
    }
}
