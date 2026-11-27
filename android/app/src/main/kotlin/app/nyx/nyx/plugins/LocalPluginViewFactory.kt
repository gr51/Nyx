// 注册每面板独占的平台视图，限制 WebView 设置、权限、导航及窗口行为。
package app.nyx.nyx.plugins

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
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
    private var ready = false
    private val pending = mutableSetOf<Int>()
    private var generationId: Int? = null
    private val deadline = Runnable { fail("activation_timeout") }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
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
        view.importantForAutofill = android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        view.setBackgroundColor(0) // 透出会话面板底色，插件按上下文主题自行着色。
        view.isLongClickable = false
        view.setOnLongClickListener { true }
        view.setDownloadListener { _, _, _, _, _ -> }
        view.webChromeClient = object : WebChromeClient() {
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
        }
        view.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest) = r.serve(request)
            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest) = true
            override fun shouldOverrideUrlLoading(v: WebView, url: String) = true
            override fun onPageStarted(v: WebView, url: String, icon: android.graphics.Bitmap?) {
                if (v === web && url != r.page) fail("navigation_denied")
            }
            override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (v === web && request.isForMainFrame) fail("load_failed")
            }
            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (v === web) fail("renderer_gone")
                return true
            }
        }
        view.addJavascriptInterface(PluginJsonBridge(main) { m -> if (web === view) incoming(r, m) }, "NyxBridge")
        frame.addView(view)
        main.postDelayed(deadline, 15000)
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
                        reply(id, ok, if (ok) result as? String else null)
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
        web?.evaluateJavascript("window.__nyxReceive(JSON.parse(${jsString(m.toString())}))", null)
    }
    private fun state(r: PluginResources, status: String) {
        channel.invokeMethod("state", JSONObject(r.scope.toString()).put("state", status).put("capability", "ui.render").toString())
    }
    private fun fail(reason: String) {
        val r = resources ?: return
        stop(); state(r, reason)
    }
    private fun stop() {
        main.removeCallbacks(deadline)
        val view = web
        resources = null; web = null; ready = false; pending.clear(); generationId = null
        if (view != null) {
            frame.removeView(view)
            view.removeJavascriptInterface("NyxBridge")
            view.destroy()
        }
    }
    override fun getView() = frame
    override fun dispose() { channel.setMethodCallHandler(null); stop() }
}

private class PluginJsonBridge(private val main: Handler, private val receive: (JSONObject) -> Unit) {
    private val queued = java.util.concurrent.atomic.AtomicInteger()
    @JavascriptInterface fun post(raw: String?) {
        if (raw == null || raw.length > 65536) return
        if (queued.incrementAndGet() > 32) { queued.decrementAndGet(); return }
        main.post {
            try { receive(JSONObject(raw)) } catch (_: org.json.JSONException) { /* 拒绝畸形消息，不记录正文。 */ }
            finally { queued.decrementAndGet() }
        }
    }
}
