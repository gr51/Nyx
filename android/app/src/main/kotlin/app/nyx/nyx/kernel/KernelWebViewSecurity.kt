// 将内核 WebView 锁定到一次性自有根文档和精确模块白名单，拒绝导航、网络及所有页面权限。
package app.nyx.nyx.kernel

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslError
import android.os.Message
import android.view.View
import android.webkit.*
import java.io.ByteArrayInputStream
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class KernelRootDocument {
    val assets = KernelAssetPolicy("k-${UUID.randomUUID()}.invalid")
    private val active = AtomicBoolean(true)
    private val served = AtomicBoolean()
    private val started = AtomicBoolean()
    fun isActive() = active.get()
    fun isReady() = isActive() && served.get() && started.get()
    fun revoke() = active.getAndSet(false)
    fun start(url: String) = isActive() && url == assets.page && started.compareAndSet(false, true)
    fun asset(request: WebResourceRequest): String? {
        if (!isActive()) return null
        val name = assets.asset(request.url.toString(), request.method, request.isForMainFrame,
            request.requestHeaders.keys.any { it.equals("cookie", ignoreCase = true) }) ?: return null
        return if (name == "bootstrap.html") {
            if (served.compareAndSet(false, true)) name else null
        } else if (served.get()) name else null
    }
}

@SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
@Suppress("DEPRECATION")
internal fun configureKernelWebView(context: Context, view: WebView, document: KernelRootDocument,
    bridge: KernelJsonBridge, onFailure: (Boolean, Boolean?) -> Unit,
) {
    fun reject(rendererGone: Boolean = false, didCrash: Boolean? = null) {
        // 拦截回调可能在 IO 线程：先同步撤销桥的文档资格，再让宿主在 UI 线程销毁。
        if (document.revoke() || rendererGone) onFailure(rendererGone, didCrash)
    }
    view.settings.apply {
        javaScriptEnabled = true // 仅运行本 APK 的固定 ES modules，不加载卡片或扩展源码。
        allowFileAccess = false
        allowContentAccess = false
        allowFileAccessFromFileURLs = false
        allowUniversalAccessFromFileURLs = false
        blockNetworkLoads = true
        blockNetworkImage = true
        loadsImagesAutomatically = false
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
    // 不清理或改变其他 WebView 的全局 cookie、缓存、timer 或调试设置。
    CookieManager.getInstance().setAcceptThirdPartyCookies(view, false)
    view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
    view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    view.isFocusable = false
    view.isLongClickable = false
    view.setOnLongClickListener { true }
    view.setOnTouchListener { _, _ -> true }
    view.setDownloadListener { _, _, _, _, _ -> reject() }
    view.webChromeClient = object : WebChromeClient() {
        override fun onConsoleMessage(message: ConsoleMessage) = true
        override fun onPermissionRequest(request: PermissionRequest) = request.deny()
        override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) =
            callback.invoke(origin, false, false)
        override fun onCreateWindow(v: WebView, dialog: Boolean, gesture: Boolean, result: Message): Boolean {
            reject(); return false
        }
        override fun onCloseWindow(window: WebView) { reject() }
        override fun onJsAlert(v: WebView, url: String, message: String, result: JsResult): Boolean {
            result.cancel(); return true
        }
        override fun onJsConfirm(v: WebView, url: String, message: String, result: JsResult): Boolean {
            result.cancel(); return true
        }
        override fun onJsPrompt(v: WebView, url: String, message: String, default: String?, result: JsPromptResult): Boolean {
            result.cancel(); return true
        }
        override fun onShowFileChooser(v: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
            callback.onReceiveValue(null); return true
        }
        override fun onShowCustomView(view: View, callback: CustomViewCallback) { callback.onCustomViewHidden() }
    }
    view.webViewClient = object : WebViewClient() {
        override fun shouldInterceptRequest(v: WebView, request: WebResourceRequest): WebResourceResponse {
            val name = document.asset(request)
            if (name == null) {
                reject()
                return deniedKernelResource()
            }
            return try {
                val bytes = context.assets.open("tavern_kernel/$name").use(::readKernelAsset)
                if (!document.isActive()) return deniedKernelResource()
                WebResourceResponse(if (name == "bootstrap.html") "text/html" else "text/javascript", "utf-8",
                    200, "OK", mapOf("Content-Security-Policy" to KernelAssetPolicy.CSP,
                        "Cache-Control" to "no-store", "X-Content-Type-Options" to "nosniff",
                        "Referrer-Policy" to "no-referrer", "X-Frame-Options" to "DENY",
                        "Cross-Origin-Resource-Policy" to "same-origin",
                        "Content-Length" to bytes.size.toString(),
                        "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), payment=(), usb=()"), bytes.inputStream())
            } catch (_: Exception) {
                reject()
                deniedKernelResource()
            }
        }
        // 最低 API 26；旧重载缺少主帧与 header 信息，不能靠 URL 猜测后放行。
        @Suppress("OVERRIDE_DEPRECATION")
        override fun shouldInterceptRequest(v: WebView, url: String): WebResourceResponse {
            reject(); return deniedKernelResource()
        }
        override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean {
            reject(); return true
        }
        @Suppress("OVERRIDE_DEPRECATION")
        override fun shouldOverrideUrlLoading(v: WebView, url: String): Boolean { reject(); return true }
        override fun onPageStarted(v: WebView, url: String, icon: Bitmap?) {
            if (!document.start(url)) reject()
        }
        override fun doUpdateVisitedHistory(v: WebView, url: String, isReload: Boolean) {
            if (url != document.assets.page || isReload) reject()
        }
        override fun onPageFinished(v: WebView, url: String) {
            if (url != document.assets.page || !document.isReady()) reject()
        }
        override fun onReceivedError(v: WebView, request: WebResourceRequest, error: WebResourceError) { reject() }
        override fun onReceivedHttpError(v: WebView, request: WebResourceRequest, response: WebResourceResponse) { reject() }
        override fun onReceivedSslError(v: WebView, handler: SslErrorHandler, error: SslError) {
            handler.cancel(); reject()
        }
        override fun onReceivedHttpAuthRequest(v: WebView, handler: HttpAuthHandler, host: String, realm: String) {
            handler.cancel(); reject()
        }
        override fun onReceivedClientCertRequest(v: WebView, request: ClientCertRequest) { request.cancel(); reject() }
        override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
            reject(rendererGone = true, didCrash = detail.didCrash()); return true
        }
    }
    // 此桥绝不复用到卡片 surface、iframe 或插件 WebView。
    view.addJavascriptInterface(bridge, "NyxKernelBridge")
}

private fun deniedKernelResource() = WebResourceResponse("text/plain", "utf-8", 403, "Forbidden",
    mapOf("Cache-Control" to "no-store", "Content-Security-Policy" to "default-src 'none'"),
    ByteArrayInputStream(ByteArray(0)))
