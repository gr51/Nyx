// 承载真实酒馆兼容 WebView，隔离本地资源、脚本桥接、软键盘、导航与页面生命周期。
package app.nyx.nyx.compatibility

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.webkit.*
import android.widget.FrameLayout
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

internal class StCompatWebViewHost(
    private val context: Context,
    private val channel: MethodChannel,
    private val activityResumed: () -> Boolean,
    private val onDisposed: (StCompatWebViewHost) -> Unit,
) : PlatformView {
    private val container = FrameLayout(context)
    private val main = Handler(Looper.getMainLooper())
    private val origin = "https://st-${UUID.randomUUID()}.invalid"
    private val promptPrefix = "nyx-${UUID.randomUUID()}:"
    @Volatile private var web: WebView? = null
    @Volatile private var router: StCompatPathRouter? = null
    @Volatile private var disposed = false
    @Volatile private var active = false
    @Volatile private var documentId: String? = null
    private var sessionId: String? = null
    private var foreground = false
    private var needsReload = false
    private var route = "/"
    private val pending = mutableMapOf<Long, Runnable>()

    init { channel.setMethodCallHandler(::handle) }
    override fun getView(): View = container

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            check(!disposed)
            val input = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
            when (call.method) {
                "start" -> {
                    check(web == null)
                    start(input)
                    result.success(null)
                }
                "setForeground" -> {
                    foreground = input["foreground"] == true
                    updateLifecycle()
                    result.success(null)
                }
                "goBack" -> {
                    val current = web
                    if (current == null || !active) result.success(false)
                    else {
                        val visible = Rect()
                        current.getWindowVisibleDisplayFrame(visible)
                        val keyboardVisible = current.rootView.height - visible.bottom > 100 * context.resources.displayMetrics.density
                        hideKeyboard()
                        val consumed = keyboardVisible || current.canGoBack()
                        if (consumed && !keyboardVisible) {
                            invalidateDocument(); notify("navigating")
                            current.goBack()
                        }
                        result.success(consumed)
                    }
                }
                "hideKeyboard" -> { hideKeyboard(); result.success(null) }
                "push" -> {
                    check(input["documentId"] == documentId && active)
                    val method = input["method"] as? String
                    val value = JSONObject.wrap(input["value"]).toString()
                    val operation = when (method) {
                        "state.reset" -> "bridge.reset(value)"
                        "events.dispatch" -> "bridge.dispatch(value.event,value.args).catch(()=>{})"
                        else -> error("invalid")
                    }
                    evaluateChecked(input["documentId"] as String,
                        "const value=$value;$operation;return true;", result)
                }
                "httpChunk" -> {
                    val document = input["documentId"] as? String ?: error("invalid")
                    check(document == documentId && active)
                    val id = JSONObject.quote(input["requestId"] as? String ?: error("invalid"))
                    val body = input["body"] as? String ?: error("invalid")
                    require(body.length <= 90000)
                    evaluateChecked(document, "return bridge.httpChunk(${JSONObject.quote(document)},$id," +
                        "${JSONObject.quote(body)},${input["done"] == true},${input["error"] == true});", result)
                }
                "dispose" -> { dispose(); result.success(null) }
                else -> result.notImplemented()
            }
        } catch (_: Exception) { result.error("unavailable", "Compatibility host unavailable", null) }
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun start(input: Map<*, *>) {
        val id = input["sessionId"] as? String ?: error("invalid")
        require(id.isNotBlank() && id.length <= 256)
        val entry = input["entryHtmlPath"] as? String ?: error("invalid")
        fun root(key: String): File {
            val directory = File(input[key] as? String ?: error("invalid")).canonicalFile
            val privateRoot = context.filesDir.canonicalFile
            require(directory.isDirectory && directory.path.startsWith(privateRoot.path + File.separator))
            return directory
        }
        fun ids(key: String): Set<String> = (input[key] as? List<*>)?.map {
            it as? String ?: error("invalid")
        }?.toSet() ?: emptySet()
        val remotes = (input["remoteAllowlist"] as? Map<*, *>)?.entries?.associate {
            (it.key as? String ?: error("invalid")) to (it.value as? String ?: error("invalid"))
        } ?: emptyMap()
        router = StCompatPathRouter(origin, root("publicRoot"), entry,
            enabledThirdPartyExtensions = ids("thirdPartyExtensions"),
            dependencyRoot = if (input["dependencyRoot"] == null) null else root("dependencyRoot"),
            remoteAllowlist = remotes, enabledSystemExtensions = ids("systemExtensions"))
        val initial = input["initialRoute"] as? String ?: "/"
        require(safeRoute(initial))
        check(StCompatWebViewFactory.claim(id, this))
        sessionId = id
        route = initial
        foreground = input["foreground"] == true
        val current = WebView(context)
        web = current
        current.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            allowFileAccessFromFileURLs = false
            allowUniversalAccessFromFileURLs = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            cacheMode = WebSettings.LOAD_NO_CACHE
            blockNetworkLoads = true
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(true)
            setGeolocationEnabled(false)
            mediaPlaybackRequiresUserGesture = true
            saveFormData = false
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(current, false)
        if (Build.VERSION.SDK_INT >= 26) {
            current.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
        current.isFocusableInTouchMode = true
        current.webChromeClient = chromeClient()
        current.webViewClient = client()
        current.setDownloadListener { _, _, _, _, _ -> notify("downloadDenied") }
        container.addView(current, FrameLayout.LayoutParams(-1, -1))
        needsReload = true
        updateLifecycle()
    }

    fun updateLifecycle() {
        val current = web ?: return
        val next = foreground && activityResumed() && !disposed
        if (next == active) return
        active = next
        if (next) {
            current.onResume()
            // 仍用同一个 WebView，恢复时重新读取权威快照，丢弃暂停前的迟到结果。
            if (needsReload) { needsReload = false; current.loadUrl(origin + route) }
        } else {
            current.stopLoading()
            invalidateDocument()
            current.onPause()
            hideKeyboard()
            needsReload = true
            notify("suspended")
        }
    }

    private fun client() = object : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val denied = !local(request.url) || request.method != "GET" ||
                !safeRoute(request.url.encodedPath ?: "/") || request.url.encodedQuery != null
            if (!denied && request.isForMainFrame) {
                invalidateDocument(); notify("navigating")
            }
            return denied
        }

        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
            if (!active || disposed) return response(503)
            val path = request.url.encodedPath ?: "/"
            if (local(request.url) && (path == "/api" || path.startsWith("/api/") || path == "/csrf-token")) {
                // WebResourceRequest 不提供请求体；fetch 在文档起始处转入 MethodChannel。
                return backendResource(request)
            }
            val resource = router?.serve(request) ?: return response(503)
            if (resource.statusCode != 200 || resource.mimeType != "text/html" || request.method != "GET") return resource
            return try {
                val html = resource.data.use { it.readBytes() }.toString(Charsets.UTF_8)
                val script = if (request.isForMainFrame) prepareDocument() ?: return response(503)
                    else "parent.__nyxCompatBridge.attachFrame(window);" +
                        "window.fetch=(input,init)=>parent.fetch(typeof input==='string'||input instanceof URL?" +
                        "new URL(input,location.href).href:input,init);parent.__nyxCompatBridge.installXhr(window);"
                val injected = "<script>" + script.replace(Regex("</script", RegexOption.IGNORE_CASE), "<\\/script") + "</script>"
                val head = Regex("<head(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE).find(html)
                val position = head?.range?.last?.plus(1) ?:
                    Regex("^\\s*<!doctype[^>]*>", RegexOption.IGNORE_CASE).find(html)?.range?.last?.plus(1) ?: 0
                val bytes = (html.substring(0, position) + injected + html.substring(position)).toByteArray(Charsets.UTF_8)
                WebResourceResponse("text/html", "UTF-8", 200, "OK",
                    resource.responseHeaders.filterKeys { !it.equals("Content-Length", true) }, ByteArrayInputStream(bytes))
            } catch (_: Exception) { response(503) }
        }

        override fun onPageStarted(view: WebView, url: String, icon: Bitmap?) {
            if (!local(Uri.parse(url))) { view.stopLoading(); notify("loadFailed") }
        }
        override fun doUpdateVisitedHistory(view: WebView, url: String, reload: Boolean) {
            val uri = Uri.parse(url)
            if (local(uri) && safeRoute(uri.encodedPath ?: "/")) {
                route = uri.encodedPath ?: "/"
                notify("routeChanged", mapOf("route" to route))
            }
        }
        override fun onPageFinished(view: WebView, url: String) {
            val document = documentId ?: return
            if (!active || !local(Uri.parse(url))) return
            view.evaluateJavascript("Boolean(window.__nyxCompatBridge?.abi===1 && " +
                "window.__nyxCompatBridge?.transportDocumentId===${JSONObject.quote(document)})") { value ->
                if (active && documentId == document) notify(if (value == "true") "ready" else "loadFailed")
            }
        }
        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame && active) notify("loadFailed")
        }
        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, error: WebResourceResponse) {
            if (request.isForMainFrame && active) notify("loadFailed")
        }
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            active = false
            invalidateDocument()
            notify("rendererGone")
            dispose()
            return true
        }
    }

    // 图片等元素无法经过 fetch 补丁；无请求体的 API 仍经同一会话后端读取。
    private fun backendResource(request: WebResourceRequest): WebResourceResponse {
        if (request.method !in setOf("GET", "HEAD") || request.isForMainFrame) return response(405)
        val document = documentId ?: return response(503)
        val id = "resource-${UUID.randomUUID()}"
        val latch = CountDownLatch(1)
        var received: Map<*, *>? = null
        val params = mapOf("requestId" to id, "method" to request.method,
            "target" to ((request.url.encodedPath ?: "/") + (request.url.encodedQuery?.let { "?$it" } ?: "")),
            "headers" to request.requestHeaders, "body" to null, "avatarForm" to null)
        main.post {
            if (!active || documentId != document) { latch.countDown(); return@post }
            channel.invokeMethod("request", mapOf("sessionId" to sessionId, "documentId" to document,
                "method" to "http.request", "params" to params), object : MethodChannel.Result {
                override fun success(result: Any?) { received = result as? Map<*, *>; latch.countDown() }
                override fun error(code: String, message: String?, details: Any?) { latch.countDown() }
                override fun notImplemented() { latch.countDown() }
            })
        }
        if (!latch.await(15, TimeUnit.SECONDS) || !active || documentId != document) {
            main.post { cancelHttp(document, id) }
            return response(503)
        }
        val value = received ?: return response(503)
        if (value["stream"] == true) { main.post { cancelHttp(document, id) }; return response(503) }
        return try {
            val status = (value["status"] as Number).toInt()
            val headers = (value["headers"] as Map<*, *>).entries.associate { it.key as String to it.value as String }
            val type = headers.entries.firstOrNull { it.key.equals("content-type", true) }?.value ?: "application/octet-stream"
            val bytes = Base64.decode(value["body"] as String, Base64.DEFAULT)
            WebResourceResponse(type.substringBefore(';'), if (type.contains("charset=utf-8", true)) "UTF-8" else null,
                status, "Response", headers, ByteArrayInputStream(bytes))
        } catch (_: Exception) { response(503) }
    }

    private fun cancelHttp(document: String, id: String) {
        if (!active || documentId != document) return
        channel.invokeMethod("request", mapOf("sessionId" to sessionId, "documentId" to document,
            "method" to "http.cancel", "params" to mapOf("requestId" to id)))
    }

    // WebView 的拦截器运行于 IO 线程；只等待有界的 Flutter 快照，不阻塞 Android UI。
    private fun prepareDocument(): String? {
        val latch = CountDownLatch(1)
        val next = UUID.randomUUID().toString()
        var generated: String? = null
        main.post {
            if (!active || disposed) { latch.countDown(); return@post }
            invalidateDocument()
            documentId = next
            channel.invokeMethod("prepareDocument", mapOf("sessionId" to sessionId, "documentId" to next),
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (active && documentId == next && result is String && result.length <= 16 * 1024 * 1024) {
                            generated = StCompatTransportScript.create(promptPrefix, next) + "\n" + result
                        }
                        latch.countDown()
                    }
                    override fun error(code: String, message: String?, details: Any?) { latch.countDown() }
                    override fun notImplemented() { latch.countDown() }
                })
        }
        if (latch.await(15, TimeUnit.SECONDS) && active && documentId == next && generated != null) return generated
        main.post { if (documentId == next) { invalidateDocument(); notify("loadFailed") } }
        return null
    }

    private fun chromeClient() = object : WebChromeClient() {
        override fun onJsPrompt(view: WebView, url: String, text: String, default: String?, result: JsPromptResult): Boolean {
            if (!active || !local(Uri.parse(url)) || !text.startsWith(promptPrefix) || text.length > 12 * 1024 * 1024) {
                result.cancel(); return true
            }
            try {
                val input = JSONObject(text.removePrefix(promptPrefix))
                val document = input.getString("documentId")
                val id = input.getLong("id")
                val method = input.getString("method")
                require(document == documentId && id > 0 && !pending.containsKey(id) && pending.size < 128)
                require(method in methods)
                val params = input.getJSONObject("params")
                lateinit var deadline: Runnable
                deadline = Runnable {
                    if (documentId == document && pending[id] === deadline) {
                        pending.remove(id)
                        settle(document,id,null,"timeout")
                        // 无法确认写入结果时撤销整份文档，避免后续操作基于未知状态继续提交。
                        invalidateDocument(); notify("loadFailed")
                    }
                }
                pending[id] = deadline
                main.postDelayed(deadline, if (method.startsWith("generate.") || method == "http.request") 600000 else 30000)
                result.confirm("accepted")
                channel.invokeMethod("request", mapOf("sessionId" to sessionId, "documentId" to document,
                    "method" to method, "params" to jsonMap(params)), object : MethodChannel.Result {
                    private fun complete(value: Any?, error: String?) {
                        if (documentId != document || pending[id] !== deadline) return
                        pending.remove(id)
                        main.removeCallbacks(deadline)
                        if (active && documentId == document) settle(document,id,value,error)
                    }
                    override fun success(result: Any?) = complete(result,null)
                    override fun error(code: String, message: String?, details: Any?) = complete(null,code)
                    override fun notImplemented() = complete(null,"unavailable")
                })
            } catch (_: Exception) { result.cancel() }
            return true
        }
        override fun onPermissionRequest(request: PermissionRequest) = request.deny()
        override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) = callback.invoke(origin,false,false)
        override fun onJsAlert(view: WebView, url: String, text: String, result: JsResult): Boolean { result.cancel(); return true }
        override fun onJsConfirm(view: WebView, url: String, text: String, result: JsResult): Boolean { result.cancel(); return true }
        override fun onCreateWindow(view: WebView, dialog: Boolean, gesture: Boolean, message: android.os.Message) = false
        override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
            callback.onReceiveValue(null); return true
        }
    }

    private fun settle(document: String, id: Long, value: Any?, error: String?) {
        evaluate("window.__nyxCompatBridge?.settle(${JSONObject.quote(document)},$id," +
            "${JSONObject.wrap(value)},${if (error == null) "null" else JSONObject.quote(error)})")
    }
    private fun evaluate(script: String) { web?.evaluateJavascript(script, null) }
    private fun evaluateChecked(document: String, operation: String, result: MethodChannel.Result) {
        val current = web ?: error("unavailable")
        current.evaluateJavascript("(()=>{try{const bridge=window.__nyxCompatBridge;" +
            "if(bridge?.transportDocumentId!==${JSONObject.quote(document)})return false;" +
            operation + "}catch(_){return false;}})()") { value ->
            if (active && documentId == document && value == "true") result.success(null)
            else result.error("stale", "Compatibility document unavailable", null)
        }
    }
    private fun invalidateDocument() {
        val document = documentId
        if (document != null) pending.keys.toList().forEach { settle(document,it,null,"unavailable") }
        pending.values.forEach(main::removeCallbacks)
        pending.clear()
        documentId = null
    }
    private fun local(uri: Uri): Boolean = uri.scheme == "https" && uri.encodedAuthority == Uri.parse(origin).encodedAuthority
    private fun notify(event: String, extra: Map<String, Any?> = emptyMap()) {
        if (!disposed) channel.invokeMethod("event", mapOf("event" to event, "sessionId" to sessionId) + extra)
    }
    private fun hideKeyboard() {
        val current = web ?: return
        (context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).hideSoftInputFromWindow(current.windowToken,0)
        current.clearFocus()
    }
    override fun dispose() {
        if (disposed) return
        invalidateDocument()
        notify("disposed")
        disposed = true; active = false
        channel.setMethodCallHandler(null)
        hideKeyboard()
        web?.let { current ->
            current.stopLoading(); current.onPause(); container.removeView(current)
            current.webChromeClient = WebChromeClient(); current.webViewClient = WebViewClient()
            current.destroy()
        }
        web = null; router = null
        sessionId?.let { StCompatWebViewFactory.release(it,this) }
        onDisposed(this)
    }

    companion object {
        private val methods = setOf("state.flush", "chat.set", "chat.create", "chat.delete", "chat.rotate", "vars.set",
            "events.emit", "generate.start", "generate.raw", "generate.cancel", "slash.trigger",
            "worldbook.entries", "worldbook.settings", "worldbook.character", "http.request", "http.cancel")
        private fun safeRoute(route: String): Boolean {
            if (!route.startsWith('/') || route.startsWith("//") || route.length > 1024) return false
            if (route == "/") return true
            return route.substring(1).split('/').all { segment ->
                val decoded = Uri.decode(segment)
                decoded.isNotEmpty() && !decoded.startsWith('.') &&
                    decoded.none { it in "/\\:%?#" || Character.isISOControl(it) }
            }
        }
        private fun response(status: Int) = WebResourceResponse("text/plain","UTF-8",status,"Unavailable",
            mapOf("Cache-Control" to "no-store"), ByteArrayInputStream(byteArrayOf()))
        private fun jsonMap(value: JSONObject): Map<String, Any?> = value.keys().asSequence().associateWith { key ->
            fun convert(item: Any?): Any? = when (item) {
                JSONObject.NULL -> null
                is JSONObject -> jsonMap(item)
                is org.json.JSONArray -> (0 until item.length()).map { convert(item.get(it)) }
                else -> item
            }
            convert(value.get(key))
        }
    }
}
