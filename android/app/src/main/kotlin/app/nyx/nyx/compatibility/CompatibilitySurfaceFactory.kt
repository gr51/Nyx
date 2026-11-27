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
import android.webkit.CookieManager
import android.webkit.GeolocationPermissions
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

class CompatibilitySurfaceFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        CompatibilityPlatformView(context, MethodChannel(messenger, "$TYPE/$viewId"))

    companion object {
        const val TYPE = "app.nyx/compatibility_surface"

        fun registerWith(engine: FlutterEngine) {
            StCompatWebViewFactory.registerWith(engine)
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

private class CompatibilityPlatformView(context: Context, private val channel: MethodChannel) : PlatformView {
    private val container = FrameLayout(context)
    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var resources: CompatibilityResources? = null
    private var ready = false
    private var disposed = false
    private val pending = mutableMapOf<MethodChannel.Result, Runnable>()
    private val activationDeadline = Runnable { fail() }
    private var sampling = false
    private var lastStatus: String? = null
    private val statusMonitor = object : Runnable {
        override fun run() {
            val current = resources ?: return
            if (!ready || disposed) return
            sampleStatus(current)
            main.postDelayed(this, 400)
        }
    }

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            rejectUnless(!disposed, "unavailable")
            val input = call.arguments as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
            when (call.method) {
                "start" -> {
                    rejectUnless(Build.VERSION.SDK_INT >= 26, "unavailable")
                    val next = CompatibilityResources(input)
                    val previous = resources
                    rejectUnless(previous == null || (previous.sessionId == next.sessionId &&
                        (previous.epoch < next.epoch ||
                            (previous.epoch == next.epoch && previous.generation < next.generation))))
                    rejectUnless(CompatibilityLeases.claim(next.sessionId, this), "busy")
                    stop(releaseLease = false)
                    resources = next
                    try {
                        start(next)
                    } catch (_: Exception) {
                        stop()
                        throw CompatibilityRejection("failed")
                    }
                    result.success(true)
                }
                "stop" -> {
                    if (resources?.matches(input) == true) {
                        stop()
                    }
                    result.success(null)
                }
                "syncProjection" -> {
                    val current = resources
                    if (current == null || !ready || !current.matches(input)) {
                        result.success(null)
                        return
                    }
                    rejectUnless(input.keys == setOf("sessionId", "epoch", "generation", "revision", "frames"))
                    rejectUnless(pending.size < 16, "busy")
                    val revision = compatibilityInteger(input["revision"], 2)
                    val config = current.replace(input["frames"], revision)
                    lastStatus = null
                    evaluate(current, "syncProjection", config, result)
                }
                "destroyFrame", "rebuildFrame", "measureFrame", "setViewportHeight" -> {
                    val current = resources
                    if (current == null || !ready || !current.matches(input)) {
                        result.success(null)
                        return
                    }
                    rejectUnless(pending.size < 16, "busy")
                    var args = JSONObject()
                    if (call.method == "setViewportHeight") {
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
                        if (call.method == "rebuildFrame") {
                            args = current.rebuildFrame(id)
                        } else if (call.method == "destroyFrame") {
                            current.revokeFrame(id)
                        }
                    }
                    evaluate(current, call.method, args, result)
                }
                else -> result.notImplemented()
            }
        } catch (error: CompatibilityRejection) {
            result.error(error.code, "Compatibility operation rejected", null)
        } catch (_: Exception) {
            result.error("failed", "Compatibility operation failed", null)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun start(current: CompatibilityResources) {
        sampling = false
        lastStatus = null
        val view = WebView(container.context)
        web = view
        view.settings.apply {
            javaScriptEnabled = true // 只运行本模块自写的 host.js；卡片响应禁止任何脚本。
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
            setSupportMultipleWindows(true)
            mediaPlaybackRequiresUserGesture = true
            saveFormData = false
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(view, false)
        view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        view.setBackgroundColor(0)
        view.isHorizontalScrollBarEnabled = false
        view.overScrollMode = View.OVER_SCROLL_NEVER
        view.settings.useWideViewPort = true
        view.settings.loadWithOverviewMode = true
        view.settings.setSupportZoom(false)
        view.isLongClickable = false
        view.setOnLongClickListener { true }
        view.setDownloadListener { _, _, _, _, _ -> }
        view.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) =
                callback.invoke(origin, false, false)
            override fun onConsoleMessage(message: ConsoleMessage) = true
            override fun onJsAlert(v: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onJsConfirm(v: WebView, url: String, message: String, result: JsResult): Boolean {
                result.cancel()
                return true
            }
            override fun onJsPrompt(v: WebView, url: String, message: String, default: String?, result: JsPromptResult): Boolean {
                result.cancel()
                return true
            }
            override fun onShowFileChooser(v: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                callback.onReceiveValue(null)
                return true
            }
        }
        view.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest) = current.serve(request)
            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean =
                request.isForMainFrame || request.method != "GET" ||
                    !current.allowFrameNavigation(request.url.toString())
            override fun shouldOverrideUrlLoading(v: WebView, url: String) = true
            override fun onPageStarted(v: WebView, url: String, icon: Bitmap?) {
                if (v === web && url != current.page) {
                    fail()
                }
            }
            override fun onPageFinished(v: WebView, url: String) {
                if (v !== web || resources !== current || ready || url != current.page) {
                    return
                }
                view.evaluateJavascript("Boolean(window.__nyxCompatibility)") { raw ->
                    if (v !== web || resources !== current || ready) {
                        return@evaluateJavascript
                    }
                    if (raw == "true") {
                        main.removeCallbacks(activationDeadline)
                        ready = true
                        state(current, "ready")
                        main.post(statusMonitor)
                    } else {
                        fail()
                    }
                }
            }
            override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (v === web && request.isForMainFrame) {
                    fail()
                }
            }
            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (v === web) {
                    fail("renderer_gone")
                }
                return true
            }
        }
        // 不注册 addJavascriptInterface；没有可供任意子 frame 调用的原生桥。
        container.addView(view, FrameLayout.LayoutParams(-1, -1))
        main.postDelayed(activationDeadline, 15000)
        view.loadUrl(current.page)
    }

    private fun evaluate(current: CompatibilityResources, method: String, args: JSONObject, result: MethodChannel.Result) {
        val view = web
        val frameId = args.optString("id").takeIf { it.isNotEmpty() }
        val frameToken = frameId?.let { current.frameToken(it) }
        if (view == null || pending.size >= 16) {
            result.error("busy", "Compatibility operation unavailable", null)
            return
        }
        val deadline = Runnable {
            if (pending.remove(result) != null) {
                result.error("failed", "Compatibility operation timed out", null)
            }
        }
        pending[result] = deadline
        main.postDelayed(deadline, 3000)
        val script = "window.__nyxCompatibility.dispatch(${compatibilityQuote(method)}," +
            "JSON.parse(${compatibilityQuote(args.toString())}))"
        try {
            view.evaluateJavascript(script) { raw ->
                if (pending.remove(result) == null) {
                    return@evaluateJavascript
                }
                main.removeCallbacks(deadline)
                if (view !== web || resources !== current || !ready ||
                    (frameId != null && current.frameToken(frameId) !== frameToken)) {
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
                    result.success(value)
                } catch (_: Exception) {
                    result.error("failed", "Compatibility result rejected", null)
                }
            }
        } catch (_: Exception) {
            if (pending.remove(result) != null) {
                main.removeCallbacks(deadline)
                result.error("failed", "Compatibility operation failed", null)
            }
        }
    }

    private fun state(current: CompatibilityResources, value: String) {
        val failed = value != "ready"
        channel.invokeMethod("state", current.scope + mapOf("state" to if (failed) "failed" else "ready", "reason" to value))
    }

    private fun sampleStatus(current: CompatibilityResources) {
        if (sampling || resources !== current || !ready) return
        val view = web ?: return
        sampling = true
        val script = "window.__nyxCompatibility.dispatch('readStatus',{})"
        try {
            view.evaluateJavascript(script) { raw ->
                sampling = false
                if (resources !== current || web !== view || !ready || raw == null || raw.length > 32768) return@evaluateJavascript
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
                            if (issue in setOf("missing_resource", "unsupported_document", "layout_overflow", "load_failed")) safeIssues.put(issue)
                        }
                        reports.put(JSONObject().put("id", id).put("issues", safeIssues))
                    }
                    val encoded = reports.toString()
                    if (encoded != lastStatus) {
                        lastStatus = encoded
                        channel.invokeMethod("diagnostics", current.scope + mapOf(
                            "revision" to current.revision,
                            "frames" to reports.toString(),
                        ))
                    }
                } catch (_: Exception) {
                    // Diagnostic data is nonessential; reject malformed reports without UI-thread failure.
                }
            }
        } catch (_: Exception) { sampling = false }
    }

    private fun relayAction(current: CompatibilityResources, action: JSONObject) {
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
        channel.invokeMethod("cardAction", current.scope + mapOf(
            "id" to id, "revision" to current.revision, "kind" to kind, "text" to text,
        ))
    }

    private fun fail(reason: String = "failed") {
        val current = resources ?: return
        main.removeCallbacks(statusMonitor)
        stop()
        state(current, reason)
    }

    private fun stop(releaseLease: Boolean = true) {
        main.removeCallbacks(activationDeadline)
        main.removeCallbacks(statusMonitor)
        for ((result, deadline) in pending.toMap()) {
            main.removeCallbacks(deadline)
            result.success(null)
        }
        pending.clear()
        val previous = resources
        previous?.close()
        val view = web
        ready = false
        web = null
        resources = null
        if (releaseLease && previous != null) {
            CompatibilityLeases.release(previous.sessionId, this)
        }
        if (view != null) {
            container.removeView(view)
            view.stopLoading()
            view.destroy()
        }
    }

    override fun getView() = container

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        stop()
    }
}
