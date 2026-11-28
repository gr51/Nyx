// 注册每面板独占的平台视图，限制 WebView 设置、权限、导航及窗口行为。
package app.nyx.nyx.plugins

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.webkit.*
import android.widget.FrameLayout
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.*
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject

private const val maxGenerationText = 1024 * 1024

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
    private var resources: PluginResources? = null
    private var bridge: PluginJsonBridge? = null
    private var disposed = false
    private var ready = false
    private val pending = mutableSetOf<Int>()
    private var generationId: Int? = null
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
                        val m = JSONObject(call.arguments as String)
                        val r = resources ?: error("inactive")
                        require(ready && r.matches(m) && m.optString("capability") == "chat.read" && "chat.read" in r.capabilities)
                        require(m.getString("name") in setOf("draft.changed", "turn.saved", "reply.completed"))
                        val payload = m.getJSONObject("payload")
                        require(payload.toString().length <= 262144)
                        if (m.getString("name") == "draft.changed") require(payload.length() == 1 && payload.opt("text") is String)
                        deliver(m.put("kind", "event"))
                    }
                    "generationDelta" -> {
                        val m = JSONObject(call.arguments as String)
                        val r = resources ?: error("inactive")
                        val id = m.opt("id") as? Int
                        val text = m.getString("text")
                        if (ready && r.matches(m) && "chat.generate" in r.capabilities &&
                            id != null && generationId == id && text.length <= maxGenerationText) {
                            deliver(JSONObject().put("kind", "generationDelta")
                                .put("id", id).put("text", text))
                        }
                    }
                    "stop" -> {
                        if (resources?.matches(JSONObject(call.arguments as String)) == true) stop()
                    }
                    else -> { result.notImplemented(); return@setMethodCallHandler }
                }
                result.success(null)
            } catch (_: Exception) {
                if (call.method == "start") stop()
                result.error("runtime_rejected", "Plugin host rejected operation", null)
            }
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
    @Suppress("DEPRECATION")
    private fun start(r: PluginResources) {
        // 依赖 renderer 消亡回调；旧平台拒绝启动，而非降级隔离。
        require(Build.VERSION.SDK_INT >= 26)
        val view = WebView(frame.context)
        fun rejectNavigation() { if (web === view) fail("navigation_denied") }
        resources = r
        web = view
        view.settings.apply {
            javaScriptEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            allowFileAccessFromFileURLs = false
            allowUniversalAccessFromFileURLs = false
            blockNetworkLoads = true
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            cacheMode = WebSettings.LOAD_NO_CACHE
            domStorageEnabled = false
            databaseEnabled = false
            setGeolocationEnabled(false)
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(true) // 新窗口只到 onCreateWindow，默认拒绝。
            mediaPlaybackRequiresUserGesture = true
            saveFormData = false
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(view, false)
        view.importantForAutofill = android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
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
        view.webViewClient = object : WebViewClient() {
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
            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (v === web) fail("renderer_gone", rendererGone = true)
                return true
            }
        }
        val messages = PluginJsonBridge(main) { m ->
            if (web === view && r.isDocumentReady()) incoming(r, m)
        }
        bridge = messages
        view.addJavascriptInterface(messages, "NyxBridge")
        frame.addView(view)
        check(main.postDelayed(deadline, 15000))
        view.loadUrl(r.page)
    }

    private fun incoming(r: PluginResources, m: JSONObject) {
        if (!r.matches(m)) return
        val cap = m.opt("capability")
        if (cap !in r.capabilities) return
        when (m.optString("method")) {
            "ready" -> if (cap == "ui.render" && !ready) {
                main.removeCallbacks(deadline); ready = true; state(r, "ready")
            }
            "failed" -> if (cap == "ui.render") fail("plugin_failed")
            "generate", "generateRaw" -> {
                if (cap == "chat.generate") generate(r, m)
            }
            "stopGeneration" -> {
                val id = m.opt("id") as? Int ?: return
                if (cap == "chat.generate" && ready && id == generationId) {
                    channel.invokeMethod("generation", m.toString())
                }
            }
            "get", "set" -> {
                val id = m.opt("id") as? Int ?: return
                if (cap != "storage.local" || id <= 0 || id in pending || id == generationId) return
                val key = m.opt("key") as? String
                val value = m.opt("value") as? String
                if (pending.size >= 16 || key == null || !PluginResources.kvKey.matches(key) ||
                    (m.getString("method") == "set" && (value == null || value.length > 8192))) {
                    reply(id, false, null); return
                }
                pending.add(id)
                channel.invokeMethod("storage", m.toString(), object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (resources !== r || !pending.remove(id)) return
                        val ok = result == null || (result is String && result.length <= 8192)
                        reply(id, ok, if (ok) result else null)
                    }
                    override fun error(code: String, message: String?, details: Any?) {
                        if (resources === r && pending.remove(id)) reply(id, false, null)
                    }
                    override fun notImplemented() = error("unavailable", null, null)
                })
            }
        }
    }

    private fun generate(r: PluginResources, request: JSONObject) {
        val id = request.opt("id") as? Int ?: return
        if (id <= 0 || id == generationId || id in pending) return
        if (!ready) {
            reply(id, false, null, "generation_not_ready")
            return
        }
        if (request.optJSONObject("config") == null) {
            reply(id, false, null, "invalid_parameters")
            return
        }
        if (generationId != null) {
            reply(id, false, null, "generation_busy")
            return
        }
        generationId = id
        channel.invokeMethod("generation", request.toString(), object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (resources !== r || generationId != id) return
                generationId = null
                val text = result as? String
                val ok = text != null && text.length <= maxGenerationText
                reply(id, ok, if (ok) text else null)
            }
            override fun error(code: String, message: String?, details: Any?) {
                if (resources !== r || generationId != id) return
                generationId = null
                reply(id, false, null, code)
            }
            override fun notImplemented() = error("generation_unavailable", null, null)
        })
    }

    private fun reply(id: Int, ok: Boolean, value: String?, error: String? = null) = deliver(JSONObject().apply {
        put("kind", "reply"); put("id", id); put("ok", ok); put("value", value ?: JSONObject.NULL)
        if (error != null) put("error", error)
    })
    private fun deliver(m: JSONObject) {
        try {
            web?.evaluateJavascript("window.__nyxReceive(JSON.parse(${jsString(m.toString())}))", null)
        } catch (_: Exception) { fail("load_failed") }
    }
    private fun state(r: PluginResources, status: String) {
        channel.invokeMethod("state", JSONObject(r.scope.toString()).put("state", status).put("capability", "ui.render").toString())
    }
    private fun fail(reason: String, rendererGone: Boolean = false) {
        val r = resources ?: return
        stop(rendererGone)
        try { state(r, reason) } catch (_: Exception) { /* 引擎已解绑时仍完成原生回收。 */ }
    }
    private fun stop(rendererGone: Boolean = false) {
        main.removeCallbacksAndMessages(null)
        val view = web
        resources?.revoke()
        bridge?.close()
        bridge = null
        resources = null; web = null; ready = false; pending.clear(); generationId = null
        if (view != null) {
            // renderer 已死亡时只移除并销毁，不再调用页面或桥 API。
            if (!rendererGone) {
                try { view.evaluateJavascript("window.__nyxDispose && window.__nyxDispose()", null) } catch (_: Exception) {}
                try { view.removeJavascriptInterface("NyxBridge") } catch (_: Exception) {}
                try { view.stopLoading() } catch (_: Exception) {}
                try {
                    view.webChromeClient = null
                    view.webViewClient = WebViewClient()
                    view.setDownloadListener(null)
                    view.setOnLongClickListener(null)
                } catch (_: Exception) {}
            }
            try { frame.removeView(view) } catch (_: Exception) {}
            try { view.destroy() } catch (_: Exception) {}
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

private class PluginJsonBridge(main: Handler, receive: (JSONObject) -> Unit) {
    private val queue = Handler(main.looper)
    private val lock = Any()
    private var receive: ((JSONObject) -> Unit)? = receive
    private var queued = 0
    @JavascriptInterface fun post(raw: String?) {
        if (raw == null || raw.length > 65536 || raw.toByteArray(Charsets.UTF_8).size > 65536) return
        synchronized(lock) {
            if (receive == null || queued >= 32) return
            queued++
            if (!queue.post {
                synchronized(lock) {
                    try { receive?.invoke(JSONObject(raw)) }
                    catch (_: Exception) { /* 拒绝畸形或迟到消息，不记录正文。 */ }
                    finally { queued-- }
                }
            }) queued--
        }
    }
    fun close() = synchronized(lock) {
        receive = null
        queue.removeCallbacksAndMessages(null)
    }
}
