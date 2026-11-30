// 通过统一 WebView owner、会话 Profile 和精确主帧消息桥承载本地插件，并保留能力及取消边界。
package app.nyx.nyx.plugins

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Message
import android.os.Handler
import android.os.Looper
import android.webkit.*
import android.widget.FrameLayout
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import app.nyx.nyx.webview.NyxWebHostView
import app.nyx.nyx.webview.NyxWebMessageBridge
import app.nyx.nyx.webview.NyxWebProfileLease
import app.nyx.nyx.webview.NyxWebViewCore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.*
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject

private const val maxGenerationText = 1024 * 1024
private const val maxHostMessageBytes = 8 * 1024 * 1024
private const val hostChunkUnits = 16 * 1024
private const val storageDeadlineMillis = 29_000L
private const val maxPluginJsonDepth = 64

private fun parsePluginJson(raw: String): JSONObject =
    NyxWebMessageBridge.parseObject(
        raw,
        maxBytes = maxHostMessageBytes,
        maxDepth = maxPluginJsonDepth,
        maxNodes = Int.MAX_VALUE,
    ) ?: throw IllegalArgumentException("invalid_plugin_json")

private class PluginStartFailure(val code: String) : IllegalStateException(code)

private class PluginStorageLease(val reply: NyxWebMessageBridge.Reply, val deadline: Runnable)

class LocalPluginViewFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        LocalPluginView(context, MethodChannel(messenger, "$TYPE/$viewId"))

    companion object {
        const val TYPE = "app.nyx/local_plugin"
        fun registerWith(engine: FlutterEngine) = engine.platformViewsController.registry.registerViewFactory(
            TYPE, LocalPluginViewFactory(engine.dartExecutor.binaryMessenger),
        )
    }
}

private class LocalPluginView(context: Context, private val channel: MethodChannel) : PlatformView {
    private val frame = FrameLayout(context)
    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var owner: NyxWebHostView? = null
    private var resources: PluginResources? = null
    private var bridge: NyxWebMessageBridge? = null
    private var disposed = false
    private var ready = false
    private val pending = mutableMapOf<Int, PluginStorageLease>()
    private var generationId: Int? = null
    private var lastRequestId = 0
    private var hostMessageId = 0L
    private val deadline = Runnable { fail("activation_timeout") }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                check(!disposed)
                when (call.method) {
                    "start" -> {
                        stop()
                        start(PluginResources(call.arguments as Map<*, *>))
                    }
                    "event" -> {
                        val m = parsePluginJson(call.arguments as? String ?: error("invalid_plugin_json"))
                        val r = resources ?: error("inactive")
                        require(current(r) && ready && r.matches(m) && m.optString("capability") == "chat.read" && "chat.read" in r.capabilities)
                        require(m.getString("name") in setOf("draft.changed", "turn.saved", "reply.completed"))
                        val payload = m.getJSONObject("payload")
                        require(payload.toString().length <= 262144)
                        if (m.getString("name") == "draft.changed") require(payload.length() == 1 && payload.opt("text") is String)
                        if (!postPluginPayload(r, m.put("kind", "event"))) {
                            fail("load_failed")
                            throw PluginStartFailure("load_failed")
                        }
                    }
                    "generationDelta" -> {
                        val m = parsePluginJson(call.arguments as? String ?: error("invalid_plugin_json"))
                        val r = resources ?: error("inactive")
                        val id = m.opt("id") as? Int
                        val text = m.getString("text")
                        if (current(r) && ready && r.matches(m) && "chat.generate" in r.capabilities &&
                            id != null && generationId == id && text.length <= maxGenerationText) {
                            if (!postPluginPayload(r, JSONObject().put("kind", "generationDelta")
                                    .put("id", id).put("text", text))) fail("load_failed")
                        }
                    }
                    "stop" -> {
                        val raw = call.arguments as? String ?: error("invalid_plugin_json")
                        if (resources?.matches(parsePluginJson(raw)) == true) stop()
                    }
                    else -> { result.notImplemented(); return@setMethodCallHandler }
                }
                result.success(null)
            } catch (failure: Exception) {
                if (call.method == "start") stop()
                result.error((failure as? PluginStartFailure)?.code ?: "runtime_rejected",
                    "Plugin host rejected operation", null)
            }
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun start(r: PluginResources) {
        resources = r
        if (Build.VERSION.SDK_INT < 26) throw PluginStartFailure("renderer_unsupported")
        val messaging = runCatching {
            WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
                WebViewFeature.isFeatureSupported(WebViewFeature.POST_WEB_MESSAGE)
        }.getOrDefault(false)
        if (!messaging) throw PluginStartFailure("web_message_unsupported")
        val lease = NyxWebProfileLease.acquire("nyx-plugin-${r.documentLeaseId}")
            ?: throw PluginStartFailure("web_profile_unavailable")
        // 租约在 owner 安装设置和生命周期前绑定；创建失败也由该唯一 owner 完成底层销毁。
        val host = NyxWebHostView.create(frame.context, lease) { view -> configure(r, view) }
        owner = host
        r.bindHost { host.view != null }
        val view = checkNotNull(host.view)
        frame.addView(view)
        host.setActive(true)
        check(main.postDelayed(deadline, 15000))
        view.loadUrl(r.page)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun configure(r: PluginResources, view: WebView) {
        fun rejectNavigation() { if (web === view) fail("navigation_denied") }
        web = view
        view.settings.apply {
            javaScriptEnabled = true
            setSupportMultipleWindows(true) // 新窗口只到 onCreateWindow，默认拒绝。
        }
        view.setBackgroundColor(0) // 透出会话面板底色，插件按上下文主题自行着色。
        view.isLongClickable = false
        view.setOnLongClickListener { true }
        view.setDownloadListener { _, _, _, _, _ -> rejectNavigation() }
        view.webChromeClient = object : WebChromeClient() {
            override fun onCreateWindow(v: WebView, dialog: Boolean, gesture: Boolean, result: Message): Boolean {
                rejectNavigation(); return false
            }
            override fun onCloseWindow(window: WebView) { rejectNavigation() }
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) =
                callback.invoke(origin, false, false)
            override fun onJsAlert(v: WebView, u: String, msg: String, res: JsResult): Boolean { res.cancel(); return true }
            override fun onJsConfirm(v: WebView, u: String, msg: String, res: JsResult): Boolean { res.cancel(); return true }
            override fun onJsPrompt(v: WebView, u: String, msg: String, d: String?, res: JsPromptResult): Boolean { res.cancel(); return true }
            override fun onShowFileChooser(v: WebView, cb: ValueCallback<Array<android.net.Uri>>, p: FileChooserParams): Boolean {
                cb.onReceiveValue(null); return true
            }
            override fun onConsoleMessage(message: ConsoleMessage) = true
            override fun onShowCustomView(view: android.view.View, callback: CustomViewCallback) {
                callback.onCustomViewHidden()
            }
        }
        view.webViewClient = object : NyxWebViewCore.RendererAwareClient() {
            override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest) = r.serve(request)
            // 无主帧及 header 信息的旧回调一律拒绝，不回退到系统网络栈。
            @Suppress("OVERRIDE_DEPRECATION")
            override fun shouldInterceptRequest(v: WebView, url: String) = r.denied()
            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean {
                if (v === web) fail("navigation_denied")
                return true
            }
            @Suppress("OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(v: WebView, url: String): Boolean {
                if (v === web) fail("navigation_denied")
                return true
            }
            override fun onPageStarted(v: WebView, url: String, icon: android.graphics.Bitmap?) {
                if (v === web && !r.startDocument(url)) fail("navigation_denied")
            }
            override fun doUpdateVisitedHistory(v: WebView, url: String, isReload: Boolean) {
                if (v === web && (url != r.page || isReload)) fail("navigation_denied")
            }
            override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (v === web && request.isForMainFrame) fail("load_failed")
            }
            override fun onReceivedHttpError(v: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (v === web && request.isForMainFrame) fail("load_failed")
            }
            override fun onReceivedSslError(v: WebView, handler: SslErrorHandler, error: android.net.http.SslError) {
                handler.cancel()
                if (v === web) fail("load_failed")
            }
            override fun onReceivedHttpAuthRequest(v: WebView, handler: HttpAuthHandler, host: String, realm: String) {
                handler.cancel()
                if (v === web) fail("load_failed")
            }
            override fun onReceivedClientCertRequest(v: WebView, request: ClientCertRequest) {
                request.cancel()
                if (v === web) fail("load_failed")
            }
            override fun onRendererGone(view: WebView, didCrash: Boolean) {
                if (view === web) fail("renderer_gone", rendererGone = true)
            }
        }
        when (val installed = NyxWebMessageBridge.install(
            view = view,
            jsObjectName = "NyxBridge",
            sessionId = r.sessionId,
            epoch = r.epoch,
            generation = r.generation,
            allowedOrigins = setOf(r.origin),
            allowedMethods = r.methods,
            isSessionCurrent = { sessionId, epoch, generation ->
                !disposed && resources === r && web === view &&
                    NyxWebHostView.forView(view)?.view === view &&
                    sessionId == r.sessionId && epoch == r.epoch && generation == r.generation
            },
            onRequest = { request, reply ->
                if (current(r) && r.isDocumentReady() && request.sourceOrigin == r.origin &&
                    request.method == "plugin.request" && r.matchesDocument(request.params) &&
                    request.params.toString().toByteArray(Charsets.UTF_8).size <= 65536) {
                    incoming(r, request.params, reply)
                } else reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            },
        )) {
            is NyxWebMessageBridge.InstallResult.Installed -> bridge = installed.bridge
            is NyxWebMessageBridge.InstallResult.Failed -> throw PluginStartFailure(
                if (installed.reason == NyxWebMessageBridge.InstallFailure.UNSUPPORTED) "web_message_unsupported"
                else "web_message_unavailable",
            )
        }
    }

    private fun current(r: PluginResources) = !disposed && resources === r && web != null && owner?.view === web

    private fun incoming(r: PluginResources, m: JSONObject, transport: NyxWebMessageBridge.Reply) {
        val method = m.optString("method")
        val capability = when (method) {
            "ready", "failed" -> "ui.render"
            "get", "set" -> "storage.local"
            "generate", "generateRaw", "stopGeneration" -> "chat.generate"
            else -> null
        }
        if (capability == null || capability !in r.capabilities || m.opt("capability") != capability) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (method in setOf("get", "set", "generate", "generateRaw")) {
            val id = m.opt("id") as? Int
            if (id == null || id <= lastRequestId || id in pending || id == generationId) {
                transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                return
            }
            lastRequestId = id
        }
        when (method) {
            "ready" -> {
                if (!transport.success(acknowledgement(r))) return
                if (!ready) {
                    main.removeCallbacks(deadline)
                    ready = true
                    state(r, "ready")
                }
            }
            "failed" -> {
                transport.success(acknowledgement(r))
                fail("plugin_failed")
            }
            "generate", "generateRaw" -> generate(r, m, transport)
            "stopGeneration" -> {
                val id = m.opt("id") as? Int
                if (id == null || !ready || id != generationId) {
                    transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    return
                }
                if (transport.success(acknowledgement(r))) channel.invokeMethod("generation", r.transportMessage(m).toString())
            }
            "get", "set" -> {
                val id = m.opt("id") as? Int
                val key = m.opt("key") as? String
                val value = m.opt("value") as? String
                if (id == null || !ready || key == null || !PluginResources.kvKey.matches(key) ||
                    (method == "set" && (value == null || value.length > 8192))) {
                    transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    return
                }
                if (pending.size >= 16 || id == generationId) {
                    transport.fail(NyxWebMessageBridge.ReplyError.BUSY)
                    return
                }
                val deadline = Runnable {
                    val lease = pending.remove(id) ?: return@Runnable
                    lease.reply.fail(NyxWebMessageBridge.ReplyError.TIMEOUT)
                }
                pending[id] = PluginStorageLease(transport, deadline)
                if (!main.postDelayed(deadline, storageDeadlineMillis)) {
                    pending.remove(id)
                    transport.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
                    return
                }
                try {
                    channel.invokeMethod("storage", r.transportMessage(m).toString(), object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            // run 切换后旧回调不能按复用的业务 id 移除新文档的租约。
                            if (!current(r)) return
                            val lease = pending.remove(id) ?: return
                            main.removeCallbacks(lease.deadline)
                            val ok = result == null || (result is String && result.length <= 8192)
                            val wire = JSONObject().put("kind", "reply").put("id", id).put("ok", ok)
                                .put("value", if (ok) result ?: JSONObject.NULL else JSONObject.NULL)
                            if (!ok) wire.put("error", "storage_unavailable")
                            lease.reply.success(wire.toString())
                        }
                        override fun error(code: String, message: String?, details: Any?) {
                            if (!current(r)) return
                            val lease = pending.remove(id) ?: return
                            main.removeCallbacks(lease.deadline)
                            lease.reply.success("{\"kind\":\"reply\",\"id\":$id,\"ok\":false,\"value\":null,\"error\":\"storage_unavailable\"}")
                        }
                        override fun notImplemented() = error("unavailable", null, null)
                    })
                } catch (_: Exception) {
                    pending.remove(id)?.let { main.removeCallbacks(it.deadline); it.reply.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE) }
                }
            }
        }
    }

    private fun acknowledgement(r: PluginResources) = "{\"accepted\":true,\"sessionId\":${JSONObject.quote(r.sessionId)},\"epoch\":${r.epoch},\"generation\":${r.generation},\"documentLeaseId\":${JSONObject.quote(r.documentLeaseId)}}"

    private fun generate(r: PluginResources, request: JSONObject, transport: NyxWebMessageBridge.Reply) {
        val id = request.opt("id") as? Int ?: return
        if (id <= 0 || id == generationId || id in pending) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (!ready) {
            transport.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
            return
        }
        val config = request.optJSONObject("config")
        if (config == null || config.toString().toByteArray(Charsets.UTF_8).size > 262144) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (generationId != null) {
            transport.fail(NyxWebMessageBridge.ReplyError.BUSY)
            return
        }
        generationId = id
        if (!transport.success(acknowledgement(r))) { generationId = null; return }
        val outbound = r.transportMessage(request).toString()
        if (outbound.toByteArray(Charsets.UTF_8).size > maxHostMessageBytes) {
            generationId = null
            sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                .put("error", "request_too_large"))
            return
        }
        try {
            channel.invokeMethod("generation", outbound, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (!current(r) || generationId != id) return
                    generationId = null
                    val text = result as? String
                    if (text == null || text.length > maxGenerationText) {
                        sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                            .put("error", "response_too_large"))
                    } else sendPluginText(id, text)
                }
                override fun error(code: String, message: String?, details: Any?) {
                    if (!current(r) || generationId != id) return
                    generationId = null
                    sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false).put("error", code))
                }
                override fun notImplemented() = error("generation_unavailable", null, null)
            })
        } catch (_: Exception) {
            if (current(r) && generationId == id) {
                generationId = null
                sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                    .put("error", "generation_unavailable"))
            }
        }
    }

    private fun sendPluginText(id: Int, text: String) {
        val chunks = text.chunked(hostChunkUnits)
        if (chunks.isEmpty()) { sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", true).put("value", "")); return }
        val transfer = ++hostMessageId
        chunks.forEachIndexed { index, chunk ->
            val message = JSONObject().put("kind", "generationChunk").put("id", id)
                .put("transfer", transfer).put("index", index).put("value", chunk)
                .put("final", index == chunks.lastIndex)
            if (!sendPluginMessage(message)) { fail("load_failed"); return }
        }
    }

    private fun sendPluginMessage(message: JSONObject): Boolean {
        val active = resources ?: return false
        return postPluginPayload(active, message)
    }

    private fun postPluginPayload(r: PluginResources, payload: JSONObject): Boolean {
        val currentView = web ?: return false
        if (!current(r) || !r.isDocumentReady() || currentView.url != r.page || hostMessageId == Long.MAX_VALUE) return false
        val wire = JSONObject().put("sessionId", r.sessionId).put("epoch", r.epoch)
            .put("generation", r.generation).put("documentLeaseId", r.documentLeaseId)
            .put("requestId", "host-${++hostMessageId}").put("payload", payload)
        val json = wire.toString()
        if (json.toByteArray(Charsets.UTF_8).size > maxHostMessageBytes) return false
        return try {
            WebViewCompat.postWebMessage(currentView, WebMessageCompat(json), Uri.parse(r.origin))
            true
        } catch (_: RuntimeException) { false }
    }
    private fun state(r: PluginResources, status: String) {
        try {
            val payload = JSONObject(r.transportMessage(JSONObject().put("state", status)
                .put("capability", "ui.render")).toString())
            channel.invokeMethod("state", JSONObject().apply {
                put("sessionId", r.sessionId)
                put("instanceId", r.scope.getString("instanceId"))
                put("sessionEpoch", r.epoch)
                put("run", r.generation)
                put("epoch", r.epoch)
                put("generation", r.generation)
                put("documentLeaseId", r.documentLeaseId)
                put("capability", "ui.render")
                put("state", status)
                put("payload", payload)
            }.toString())
        } catch (_: Exception) { }
    }
    private fun fail(reason: String, rendererGone: Boolean = false) {
        val r = resources ?: return
        stop(rendererGone)
        try { state(r, reason) } catch (_: Exception) { /* 引擎已解绑时仍完成原生回收。 */ }
    }
    private fun stop(rendererGone: Boolean = false) {
        main.removeCallbacksAndMessages(null)
        val activeResources = resources
        val host = owner
        val view = web
        activeResources?.revoke()
        bridge?.unbind()
        bridge = null
        resources = null
        web = null
        owner = null
        ready = false
        pending.values.forEach { it.reply.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE) }
        pending.clear()
        generationId = null
        lastRequestId = 0
        try {
            // configure 中途失败时 owner 已回收视图；只对仍归活 owner 所有的实例卸载业务回调。
            if (view != null && !rendererGone && host?.view === view) {
                try { view.webChromeClient = null } catch (_: Exception) {}
                try { view.webViewClient = WebViewClient() } catch (_: Exception) {}
                try { view.setDownloadListener(null) } catch (_: Exception) {}
                try { view.setOnLongClickListener(null) } catch (_: Exception) {}
            }
        } finally {
            // 视图移除、底层销毁和 Profile 释放均由唯一 owner 执行。
            host?.dispose()
        }
    }
    override fun getView() = frame
    override fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        stop()
    }
}

