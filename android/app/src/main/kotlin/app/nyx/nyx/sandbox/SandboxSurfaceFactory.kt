// 注册每会话唯一的 Android 卡片面，隔离 WebView 生命周期并转交固定宿主命令。
package app.nyx.nyx.sandbox

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Rect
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
import app.nyx.nyx.webview.NyxWebDialogs
import app.nyx.nyx.webview.NyxWebFilePicker
import app.nyx.nyx.webview.NyxWebHostView
import app.nyx.nyx.webview.NyxWebSystemUi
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
class SandboxSurfaceFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        SandboxResources.initAssetManager(context.applicationContext.assets)
        return if (app.nyx.nyx.plugins.LocalPluginView.matches(args)) {
            app.nyx.nyx.plugins.LocalPluginView(context, messenger, args)
        } else {
            SandboxPlatformView(context, messenger, viewId.toString())
        }
    }

    companion object {
        const val TYPE = "app.nyx/sandbox_surface"

        fun registerWith(engine: FlutterEngine) {
            engine.platformViewsController.registry.registerViewFactory(
                TYPE, SandboxSurfaceFactory(engine.dartExecutor.binaryMessenger),
            )
        }
    }
}

// 平台视图及通道均在 UI 线程执行；同一会话的多个独立片段各自持有租约。
private object SandboxLeases {
    private val owners = mutableMapOf<String, MutableSet<Any>>()

    fun claim(sessionId: String, owner: Any): Boolean {
        val sessionOwners = owners.getOrPut(sessionId) { mutableSetOf() }
        return sessionOwners.add(owner)
    }

    fun release(sessionId: String, owner: Any) {
        val sessionOwners = owners[sessionId] ?: return
        sessionOwners.remove(owner)
        if (sessionOwners.isEmpty()) owners.remove(sessionId)
    }
}

// 统一处理宿主提示的身份判定、就绪握手与业务回执，不改变业务桥的授权规则。
private class SandboxPromptInteraction(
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

private class SandboxPlatformView(
    context: Context,
    messenger: BinaryMessenger,
    private val instanceSuffix: String,
) : PlatformView {
    private val pigeonHost = SandboxPigeonHost(
        messenger, instanceSuffix, ::dispatchCommand, context.cacheDir,
        completeScript = { scriptRelay?.completeFromPigeon(it) == true },
        cancelScript = { scriptRelay?.cancelFromPigeon(it) == true },
    )
    private val container = SandboxViewContainer(context)
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var web: WebView? = null
    @Volatile private var webOwner: NyxWebHostView? = null
    @Volatile private var resourceOwner: NyxWebHostView? = null
    private var messageBridge: NyxWebMessageBridge? = null
    private var bridgeTransport = "prompt"
    private var surfaceMount = 0L
    private var leaseKey: String? = null
    @Volatile private var surfaceScope: Triple<String, Long, Long>? = null
    @Volatile private var resources: SandboxResources? = null
    private var ready = false
    @Volatile private var disposed = false
    private var projectionUpdating = false
    private val generations = SandboxGenerationFence()
    private val diagnostics = SandboxLifecycleDiagnostics(SandboxHostKind.CARD)
    private val pending = mutableMapOf<MethodChannel.Result, Runnable>()
    private var activationDeadline: Runnable? = null
    private var sampling = false
    private var layoutPending = false
    private var flutterVisibleBounds: Pair<SandboxResources, JSONObject>? = null
    private var lastStatus: String? = null
    private var statusMonitor: Runnable? = null
    private var pendingHostReady = false
    private var pausedForVisibility = false
    private var scriptRelay: SandboxScriptRelay? = null
    private var scriptStateRevision = -1L
    private var scriptStateUpdating = false
    private var backgroundWanted = false
    private var backgroundMounted = false
    private var backgroundApplied = false
    private var backgroundCommand: Runnable? = null
    private var backgroundCommandCompletion: ((String) -> Unit)? = null
    private var stopSystemUiObservation: (() -> Unit)? = null
    private var reloadReported = false
    init {
        pigeonHost.register()
        container.lifecycleChanged = ::updateLifecycle
        trace(SandboxLifecycleEvent.CREATED)
    }

    private fun dispatchCommand(method: String, input: Map<String, Any?>, result: MethodChannel.Result) {
        try {
            rejectUnless(!disposed, "unavailable")
            if (web != null && webOwner?.view !== web && method != "start" && method != "stop") {
                fail("unavailable")
                throw SandboxRejection("unavailable")
            }
            if (projectionUpdating && method !in setOf("start", "stop", "getCapabilities", "setBackgroundScriptsActive"))
                throw SandboxRejection("busy")
            when (method) {
                "getCapabilities" -> {
                    rejectUnless(input.isEmpty())
                    result.success(if (Build.VERSION.SDK_INT >= 26)
                        mapOf(SandboxBackgroundScripts.PROTOCOL to SandboxBackgroundScripts.VERSION)
                    else emptyMap<String, Int>())
                }
                "start" -> {
                    rejectUnless(Build.VERSION.SDK_INT >= 26, "unavailable")
                    val rawSession = input["sessionId"] as? String ?: throw SandboxRejection("invalid_input")
                    val rawEpoch = compatibilityInteger(input["epoch"], 0)
                    val rawGeneration = compatibilityInteger(input["generation"], 1)
                    if (!generations.allows(rawSession, rawEpoch, rawGeneration))
                        throw SandboxRejection("invalid_input")
                    val nextMount = Math.addExact(surfaceMount, 1L)
                    val nextScope = Triple(rawSession, rawEpoch, rawGeneration)
                    val startSnapshot = LinkedHashMap(input)
                    val next = SandboxResources(startSnapshot, nextMount) { id, epoch, generation ->
                        val owner = resourceOwner
                        !disposed && owner != null && owner.view != null &&
                            webOwner === owner && web === owner.view && resources?.let { current ->
                                current.sessionId == id && current.epoch == epoch && current.generation == generation
                            } == true && surfaceScope == nextScope
                    }
                    // start 尚未创建 owner 时仅允许构造候选资源；不可对候选下发可读授权。
                    if (!generations.allows(next.sessionId, next.epoch, next.generation)) {
                        next.close()
                        throw SandboxRejection("invalid_input")
                    }
                    val nextLeaseKey = "${next.sessionId}:$instanceSuffix"
                    stop(releaseLease = true)
                    if (!SandboxLeases.claim(nextLeaseKey, this)) {
                        next.close()
                        throw SandboxRejection("busy")
                    }
                    leaseKey = nextLeaseKey
                    generations.accept(next.sessionId, next.epoch, next.generation)
                    surfaceMount = nextMount
                    surfaceScope = nextScope
                    resources = next
                    resourceOwner = null
                    scriptStateRevision = -1L
                    backgroundWanted = next.isBackgroundOnly()
                    trace(SandboxLifecycleEvent.START_ACCEPTED)
                    // 普通卡面等待可见；已授权纯后台面只在 Activity 前台执行。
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
                    val active = input["active"] as? Boolean ?: throw SandboxRejection("invalid_input")
                    val current = resources
                    if (current == null || !ready || !current.backgroundRequested || !current.matches(input)) {
                        result.success("unavailable")
                        return
                    }
                    finishBackgroundCommand("superseded")
                    backgroundWanted = active
                    backgroundCommandCompletion = { outcome -> result.success(outcome) }
                    if (!projectionUpdating) {
                        updateLifecycle()
                        syncBackground(current)
                    }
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
                        if (current.backgroundRequested) syncBackground(current)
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
                    val rawState = input["state"] as? Map<*, *> ?: throw SandboxRejection("invalid_input")
                    val stateRevision = compatibilityInteger(rawState["revision"], 0)
                    val allowRevisionRollback = rawState["allowRevisionRollback"] == true
                    rejectUnless(!rawState.containsKey("allowRevisionRollback") ||
                        rawState["allowRevisionRollback"] is Boolean, "invalid_input")
                    if (!allowRevisionRollback) {
                        rejectUnless(stateRevision >= scriptStateRevision, "stale")
                    }
                    val stateForSync = rawState.filterKeys { it != "allowRevisionRollback" }
                    val snapshot = SandboxScriptProtocol.json(stateForSync) as? JSONObject
                        ?: throw SandboxRejection("invalid_input")
                    val bridgeScript = SandboxScriptProtocol.bridgeScript(input["bridgeScript"])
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
                    val frameId = input["frameId"] as? String ?: throw SandboxRejection("invalid_input")
                    rejectUnless(SandboxResources.identifier.matches(frameId))
                    val documentUrl = input["documentUrl"] as? String ?: throw SandboxRejection("invalid_input")
                    if (current.scriptToken(frameId, documentUrl, revision) == null) {
                        result.success(false)
                        return
                    }
                    fun field(key: String): String {
                        val value = input[key] as? String ?: throw SandboxRejection("invalid_input")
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
                    val args = input["args"] as? List<*> ?: throw SandboxRejection("invalid_input")
                    rejectUnless(args.size <= 64)
                    val payloadArgs = SandboxScriptProtocol.json(args) as? JSONArray
                        ?: throw SandboxRejection("invalid_input")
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
                "setVisibleBounds" -> {
                    val current = resources
                    if (current == null || !ready || !current.matches(input)) {
                        result.success(false)
                        return
                    }
                    rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "top", "height", "width"))
                    fun number(key: String): Double = (input[key] as? Number)?.toDouble()
                        ?.takeIf { it.isFinite() } ?: throw SandboxRejection("invalid_input")
                    val top = number("top"); val height = number("height"); val width = number("width")
                    val view = web ?: throw SandboxRejection("unavailable")
                    val density = view.resources.displayMetrics.density.toDouble()
                    rejectUnless(density.isFinite() && density > 0.0)
                    // top 是整块多帧 surface 的逻辑偏移，不能套用单帧高度上限；容许物理像素取整误差。
                    val layoutHeight = view.height / density
                    val layoutWidth = view.width / density
                    rejectUnless(top >= 0.0 && height >= 1.0 && width >= 1.0 &&
                        top + height <= layoutHeight + 1.0 && width <= layoutWidth + 1.0)
                    flutterVisibleBounds = current to JSONObject().put("top", top)
                        .put("height", height).put("width", width)
                    result.success(true)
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
                        val height = input["height"] as? Number ?: throw SandboxRejection("invalid_input")
                        rejectUnless(height.toDouble().isFinite() && height.toDouble() >= 1.0)
                        args.put("height", height)
                    } else {
                        rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "id"))
                        val id = input["id"] as? String ?: throw SandboxRejection("invalid_input")
                        rejectUnless(SandboxResources.identifier.matches(id))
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
        } catch (error: SandboxRejection) {
            result.error(error.code, "Sandbox operation rejected", null)
        } catch (_: Exception) {
            result.error("failed", "Sandbox operation failed", null)
        }
    }

    private fun canRun(current: SandboxResources) = container.visibleForRendering ||
        (current.scriptsEnabled && current.backgroundRequested && backgroundWanted && container.foregroundForScripts)

    private fun updateLifecycle() {
        val current = resources ?: return
        if (projectionUpdating) return
        if (disposed) return
        webOwner?.setOffscreenExecutionAllowed(current.scriptsEnabled && current.backgroundRequested && backgroundWanted)
        if (!canRun(current)) {
            // 弹层、底部菜单、键盘或切会话后台驻留时不销毁 WebView，暂停轮询并休眠离屏渲染以保留状态且释放瓦片缓存。
            statusMonitor?.let(main::removeCallbacks)
            statusMonitor = null
            webOwner?.setActive(false)
            // 系统窗口只暂时接管焦点；保留正在等文件/确认结果的后台文档及其闭包。
            if (web?.let(NyxWebSystemUi::isPending) != true) syncBackground(current)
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
        if (!SandboxNativeStarts.acquire(SandboxHostKind.CARD, current.sessionId)) {
            trace(SandboxLifecycleEvent.START_BLOCKED)
            fail("unavailable")
            return
        }
        try {
            start(current)
        } catch (error: SandboxRejection) {
            fail(error.code)
        } catch (_: Exception) {
            fail()
        }
    }

    private fun requestHostReload(current: SandboxResources, view: WebView) {
        if (reloadReported || !current.scriptsEnabled || !ready || !hostCurrent(current, view)) return
        reloadReported = true
        pigeonHost.publish("state", current.scope + mapOf("state" to "reload_requested"))
    }

    private fun hostCurrent(current: SandboxResources, view: WebView): Boolean {
        val owner = webOwner ?: return false
        return !disposed && resources === current && web === view && resourceOwner === owner && owner.view === view
    }

    private fun completeReady(current: SandboxResources, view: WebView) {
        if (!hostCurrent(current, view) || view.url != current.page || ready) return
        activationDeadline?.let(main::removeCallbacks)
        activationDeadline = null
        ready = true
        trace(SandboxLifecycleEvent.READY)
        state(current, "ready")
        monitorStatus(current, view)
        syncBackground(current)
    }

    private fun syncBackground(current: SandboxResources) {
        if (!ready || resources !== current || !current.backgroundRequested) {
            finishBackgroundCommand("unavailable")
            return
        }
        val view = web?.takeIf { hostCurrent(current, it) } ?: run {
            finishBackgroundCommand("unavailable")
            return
        }
        if (NyxWebSystemUi.isPending(view) && !canRun(current) && backgroundWanted) {
            finishBackgroundCommand("deferred")
            return
        }
        val active = backgroundWanted && canRun(current)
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
            val args = sandboxQuote(JSONObject().put("frames", frames).toString())
            view.evaluateJavascript("window.__nyxSandbox.dispatch('setBackgroundFrames',JSON.parse($args))") { raw ->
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

    private fun backgroundPrompt(current: SandboxResources, url: String, message: String): Boolean {
        if (!current.backgroundRequested || !backgroundMounted || !backgroundWanted ||
            !canRun(current) || url != current.page || web?.url != current.page ||
            !message.startsWith(current.backgroundStatusPrompt) || message.length > 1024) return false
        return try {
            val payload = JSONObject(message.substring(current.backgroundStatusPrompt.length))
            if (payload.keys().asSequence().toSet() !=
                setOf("documentKind", "id", "revision", "documentUrl", "nonce", "mount", "state") ||
                payload.opt("documentKind") != SandboxBackgroundScripts.KIND) return false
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

    private fun reportBackground(current: SandboxResources, document: SandboxBackgroundScripts.Document, status: String) {
        val payload = current.scope + document.identity() + ("state" to status)
        pigeonHost.publish("backgroundScriptState", payload)
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun start(current: SandboxResources) {
        sampling = false
        lastStatus = null
        pendingHostReady = false
        // 按卡+会话派生稳定的持久 Profile；正常关闭只归还租约，localStorage 等数据留到显式清理。
        val profile = NyxWebProfileLease.acquirePersistent(
            SandboxProfiles.name(cardId = null, sessionId = current.sessionId))
            ?: throw SandboxRejection("web_profile_unavailable")
        var host: NyxWebHostView? = null
        val view = NyxWebHostView.create(container.context, profile) { configured ->
            host = NyxWebHostView.forView(configured)
            configured.settings.apply {
                javaScriptEnabled = true // 宿主自有脚本；作者脚本仅在显式开启的同源沙箱帧中执行。
                // 已授权脚本通过文件输入读取系统选择的 content URI；本机文件路径仍保持禁用。
                allowContentAccess = current.scriptsEnabled
                // 当前会话授权后允许 HTTPS 网络能力；资源仍必须经过本实例的受控拦截器。
                blockNetworkLoads = !current.externalResourcesEnabled
                setSupportMultipleWindows(true)
                // 同源卡帧经 window.parent 使用的 Web 存储落在本卡+会话的持久 Profile 内。
                domStorageEnabled = true
            }
        }.let { owner ->
            host = owner
            owner.view ?: throw SandboxRejection("unavailable")
        }
        webOwner = host
        resourceOwner = host
        web = view
        val activeOwner = checkNotNull(host)
        reloadReported = false
        stopSystemUiObservation = NyxWebSystemUi.observe(view) { active ->
            if (hostCurrent(current, view)) {
                pigeonHost.publish("state", current.scope + mapOf("state" to "system_ui", "active" to active))
                updateLifecycle()
            }
        }
        fun hostCurrent() = !disposed && web === view && resources === current &&
            webOwner === activeOwner && resourceOwner === activeOwner && activeOwner.view === view
        scriptRelay = SandboxScriptRelay(main, current, view,
            publishEvent = pigeonHost::publish,
        ) { hostCurrent() && !projectionUpdating }
        val bridgeResult = NyxWebMessageBridge.install(
            view, "NyxSandboxMessages", current.sessionId, current.epoch, current.generation,
            setOf(current.origin), setOf("host.ready", "host.layout", "host.overscroll", "script.request", "script.cancel"),
            maxPerSecond = 1024,
            isSessionCurrent = { id, epoch, generation -> hostCurrent() &&
                current.sessionId == id && current.epoch == epoch && current.generation == generation },
            onRequest = { request, reply ->
                if (request.method == "host.ready") {
                    if (request.requestId != "ready-${current.surfaceMount}" ||
                        request.params.keys().asSequence().toSet() != setOf("mount") ||
                        runCatching { compatibilityInteger(request.params.get("mount"), 1) }.getOrNull() != current.surfaceMount) {
                        reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    } else {
                        if (canRun(current)) completeReady(current, view) else pendingHostReady = true
                        reply.success("{}")
                    }
                } else if (request.method == "host.layout") {
                    if (request.params.length() != 1 ||
                        runCatching { compatibilityInteger(request.params.get("mount"), 1) }.getOrNull() != current.surfaceMount) {
                        reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    } else {
                        if (ready && canRun(current)) {
                            if (sampling) layoutPending = true else sampleStatus(current)
                        }
                        reply.success("{}")
                    }
                } else if (request.method == "host.overscroll") {
                    val deltaY = (request.params.opt("deltaY") as? Number)?.toDouble()
                    if (deltaY != null && deltaY.isFinite() && kotlin.math.abs(deltaY) in 0.5..4096.0) {
                        pigeonHost.publish("state", current.scope + mapOf("state" to "overscroll", "deltaY" to deltaY))
                        reply.success("{}")
                    } else {
                        reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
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
                else -> throw SandboxRejection("unavailable")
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
        val promptInteraction = SandboxPromptInteraction(
            isCurrent = { it === view && hostCurrent() && view.url == current.page },
            page = current.page,
            readyPrompt = if (bridgeTransport == "prompt") current.hostReadyPrompt else "",
            onReady = { readyView ->
                if (!ready) {
                    if (canRun(current)) {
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
                if (v !== view || !hostCurrent() || !current.scriptsEnabled) {
                    result.cancel()
                    return true
                }
                return NyxWebDialogs.alert(v, message, result)
            }
            override fun onJsConfirm(v: WebView, url: String, message: String, result: JsResult): Boolean {
                if (v !== view || !hostCurrent() || !current.scriptsEnabled) {
                    result.cancel()
                    return true
                }
                return NyxWebDialogs.confirm(v, message, result)
            }
            override fun onJsPrompt(v: WebView, url: String, message: String, default: String?, result: JsPromptResult): Boolean =
                promptInteraction.handle(v, url, message, result)
            override fun onShowFileChooser(v: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                if (v !== view || !hostCurrent() || !current.scriptsEnabled) {
                    callback.onReceiveValue(null)
                    return true
                }
                return NyxWebFilePicker.show(v, callback, params)
            }
        }
        view.webViewClient = object : NyxWebViewCore.RendererAwareClient() {
            override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest): android.webkit.WebResourceResponse? {
                if (request.isForMainFrame && request.url.toString() == current.page && ready) {
                    main.post { requestHostReload(current, v) }
                }
                return current.serveOrPassthrough(request)
            }
            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean {
                val url = request.url.toString()
                if (request.isForMainFrame) {
                    if (url == current.page) requestHostReload(current, v)
                    return true
                }
                if (request.method != "GET") return true
                if (current.allowFrameNavigation(url)) return false
                // WebView 取消重复文档导航时没有后续 load；由可信父页标记当前 slot 并交 Dart 重建。
                if (hostCurrent() && ready && current.loadedFrameUrl(url)) {
                    val args = JSONObject().put("token", current.frameReloadToken)
                        .put("revision", current.revision).put("url", url)
                    v.evaluateJavascript("window.__nyxSandbox.dispatch('requestFrameReload',JSON.parse(" +
                        sandboxQuote(args.toString()) + "))", null)
                }
                return true
            }
            @Suppress("OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(v: WebView, url: String): Boolean {
                if (url == current.page) requestHostReload(current, v)
                return true
            }
            override fun onPageStarted(v: WebView, url: String, icon: Bitmap?) {
                if (v === web && resources === current && url == current.page && ready) {
                    requestHostReload(current, v)
                    v.stopLoading()
                }
                if (v === web && resources === current && url != current.page) {
                    fail()
                }
            }
            override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (v === web && resources === current && request.isForMainFrame && !reloadReported) {
                    fail()
                }
            }
            override fun onReceivedHttpError(v: WebView, request: WebResourceRequest, error: android.webkit.WebResourceResponse) {
                if (v === web && resources === current && request.isForMainFrame && !reloadReported) fail()
            }
            override fun onRendererGone(view: WebView, didCrash: Boolean) {
                if (view === web && resources === current) {
                    trace(SandboxLifecycleEvent.RENDERER_GONE, didCrash)
                    fail("renderer_gone", rendererGone = true, didCrash = didCrash)
                }
            }
        }
        // 不注册 addJavascriptInterface；没有可供任意子 frame 调用的原生桥。
        container.addView(view, FrameLayout.LayoutParams(-1, -1))
        activeOwner.setOffscreenExecutionAllowed(current.scriptsEnabled && current.backgroundRequested && backgroundWanted)
        activeOwner.setActive(canRun(current))
        val deadline = Runnable {
            if (web === view && resources === current && !ready) fail()
        }
        activationDeadline = deadline
        main.postDelayed(deadline, 15000)
        trace(SandboxLifecycleEvent.LOAD_STARTED)
        view.loadUrl(current.page)
    }

    private fun monitorStatus(current: SandboxResources, view: WebView) {
        statusMonitor?.let(main::removeCallbacks)
        val monitor = object : Runnable {
            override fun run() {
                if (!hostCurrent(current, view) || !ready) return
                sampleStatus(current)
                if (hostCurrent(current, view) && ready) main.postDelayed(this, 600)
            }
        }
        statusMonitor = monitor
        main.post(monitor)
    }

    private fun evaluate(current: SandboxResources, method: String, args: JSONObject,
                         result: MethodChannel.Result, onAccepted: (() -> Unit)? = null) {
        val view = web
        val expectedRevision = current.revision
        val synchronizing = method == "syncProjection" || method == "syncScriptState"
        val frameId = args.optString("id").takeIf { it.isNotEmpty() }
        val frameToken = frameId?.let { current.frameToken(it) }
        if (view == null || webOwner?.view !== view || resources !== current) {
            if (synchronizing && resources === current) fail()
            result.error("busy", "Sandbox operation unavailable", null)
            return
        }
        val deadline = Runnable {
            if (pending.remove(result) != null) {
                if (synchronizing && resources === current && web === view) fail()
                result.error("failed", "Sandbox operation timed out", null)
            }
        }
        pending[result] = deadline
        if (!main.postDelayed(deadline, 3000)) {
            pending.remove(result)
            if (synchronizing && resources === current) fail()
            result.error("unavailable", "Sandbox operation unavailable", null)
            return
        }
        try {
            val script = "window.__nyxSandbox.dispatch(${sandboxQuote(method)}," +
                "JSON.parse(${sandboxQuote(SandboxScriptProtocol.encode(args))}))"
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
                            else -> throw SandboxRejection("failed")
                        }
                        else -> throw SandboxRejection("failed")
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
                    result.error("failed", "Sandbox result rejected", null)
                }
            }
        } catch (_: Exception) {
            if (pending.remove(result) != null) {
                main.removeCallbacks(deadline)
                if (synchronizing && resources === current) fail()
                result.error("failed", "Sandbox operation failed", null)
            }
        }
    }

    private fun state(current: SandboxResources, value: String, didCrash: Boolean? = null) {
        val failed = value != "ready"
        val payload = current.scope + mapOf("state" to if (failed) "failed" else "ready", "reason" to value) +
            (didCrash?.let { mapOf("didCrash" to it) } ?: emptyMap())
        pigeonHost.publish("state", payload)
    }

    private fun sampleStatus(current: SandboxResources) {
        if (sampling || resources !== current || !ready) return
        val view = web?.takeIf { hostCurrent(current, it) } ?: return
        sampling = true
        val bounds = Rect()
        val args = JSONObject()
        val trustedBounds = flutterVisibleBounds?.takeIf { it.first === current }?.second
        if (trustedBounds != null) {
            // Hybrid composition 的 Android 裁剪不包含 Flutter RenderViewport，优先采用可信布局采样。
            args.put("visibleBounds", trustedBounds)
        } else if (view.getLocalVisibleRect(bounds) && bounds.width() > 0 && bounds.height() > 0) {
            args.put("visibleBounds", JSONObject().put("top", bounds.top)
                .put("height", bounds.height()).put("width", view.width))
        }
        val script = "window.__nyxSandbox.dispatch('readStatus',JSON.parse(" +
            sandboxQuote(args.toString()) + "))"
        try {
            view.evaluateJavascript(script) { raw ->
                if (!hostCurrent(current, view) || !ready) return@evaluateJavascript
                sampling = false
                if (layoutPending) {
                    layoutPending = false
                    if (canRun(current)) sampleStatus(current)
                }
                if (raw == null) return@evaluateJavascript
                try {
                    val decoded = JSONTokener(raw).nextValue()
                    if (decoded == JSONObject.NULL) return@evaluateJavascript
                    rejectUnless(decoded is JSONObject)
                    val status = decoded as JSONObject
                    rejectUnless(status.optLong("revision", -1) == current.revision)
                    status.optJSONObject("action")?.let { relayAction(current, it) }
                    val frames = status.optJSONArray("frames") ?: return@evaluateJavascript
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
                            .put("interactiveScroll", frame.optBoolean("interactiveScroll", false))
                        val height = frame.optDouble("height", Double.NaN)
                        if (height.isFinite() && height >= 1.0) entry.put("height", height)
                        if (current.scriptsEnabled && current.loadedFrameUrl(frame.optString("url")) &&
                            frame.has("reloadMount")) {
                            val mount = compatibilityInteger(frame.get("reloadMount"), 1)
                            scriptRelay?.revoke(code = "stale", frameId = id)
                            entry.put("reloadUrl", frame.getString("url")).put("reloadMount", mount)
                        }
                        reports.put(entry)
                    }
                    val dockHeight = status.optDouble("dockHeight", 0.0)
                        .takeIf { it.isFinite() && it in 0.0..4096.0 } ?: 0.0
                    val encoded = "${reports}|$dockHeight"
                    if (encoded != lastStatus) {
                        lastStatus = encoded
                        val payload = current.scope + mapOf(
                            "revision" to current.revision,
                            "frames" to reports.toString(),
                            "dockHeight" to dockHeight,
                        )
                        pigeonHost.publish("diagnostics", payload)
                    }
                } catch (_: Exception) {
                    // Diagnostic data is nonessential; reject malformed reports without UI-thread failure.
                }
            }
        } catch (_: Exception) { sampling = false }
    }

    private fun relayAction(current: SandboxResources, action: JSONObject) {
        if (current.scriptsEnabled) return
        val id = action.opt("id") as? String ?: return
        val url = action.opt("url") as? String ?: return
        if (current.frameUrl(id) != url) return
        val kind = action.opt("kind") as? String ?: return
        val text = action.opt("text") as? String
        when (kind) {
            "reply" -> if (text.isNullOrBlank() || '\u0000' in text) return
            "continue" -> if (text != null) return
            "clickHandler" -> if (!current.forwardStaticClickHandlers ||
                text.isNullOrBlank() || '\u0000' in text) return
            else -> return
        }
        val payload = current.scope + mapOf(
            "id" to id, "revision" to current.revision, "kind" to kind, "text" to text,
        )
        pigeonHost.publish("cardAction", payload)
    }

    private fun fail(reason: String = "failed", rendererGone: Boolean = false, didCrash: Boolean? = null) {
        val current = resources ?: return
        if (!rendererGone) trace(SandboxLifecycleEvent.LOAD_FAILED)
        stop()
        state(current, reason, didCrash)
    }

    private fun stop(releaseLease: Boolean = true) {
        activationDeadline?.let(main::removeCallbacks)
        activationDeadline = null
        statusMonitor?.let(main::removeCallbacks)
        statusMonitor = null
        layoutPending = false
        val previous = resources
        val view = web
        val retiringOwner = webOwner
        val retiringResourceOwner = resourceOwner
        stopSystemUiObservation?.invoke()
        stopSystemUiObservation = null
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
        if (view != null) trace(SandboxLifecycleEvent.DISPOSED)
        val retiringBridge = messageBridge
        messageBridge = null
        bridgeTransport = "prompt"
        if (retiringBridge != null) runCatching { retiringBridge.unbind() }
        // 先撤销身份和资源，再完成结果/调用 WebView；重入与迟到回调均不能碰到新一代。
        ready = false
        pendingHostReady = false
        pausedForVisibility = false
        sampling = false
        flutterVisibleBounds = null
        web = null
        webOwner = null
        resourceOwner = null
        surfaceScope = null
        resources = null
        previous?.close()
        scriptStateRevision = -1L
        scriptStateUpdating = false
        projectionUpdating = false
        if (releaseLease) {
            leaseKey?.let { SandboxLeases.release(it, this) }
            leaseKey = null
        }
        if (previous != null) {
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
        if (view != null) {
            NyxWebFilePicker.cancel(view)
            NyxWebDialogs.cancel(view)
            NyxWebSystemUi.cancel(view)
        }
        // renderer 回调内 owner 已封闭，dispose 幂等返回，最终仍由该 owner 的 finally 销毁。
        runCatching { retiringOwner?.dispose() }
        if (retiringResourceOwner !== retiringOwner) runCatching { retiringResourceOwner?.dispose() }
    }

    private fun trace(event: SandboxLifecycleEvent, didCrash: Boolean? = null) {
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
