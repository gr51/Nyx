// 为三条 WebView 路径接入实例生命周期 owner、安全设置与 renderer 撤销，保留各自页面和授权策略。
package app.nyx.nyx.webview

import android.view.View
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient

internal object NyxWebViewCore {
    // 创建视图后、加载页面前调用；JS、图片和新窗口策略仍由各宿主配置。
    @Suppress("DEPRECATION")
    fun applyLockedSettings(view: WebView) {
        // adopt 在主线程复用原 owner；重复设置不重复注册 Activity 回调。
        NyxWebHostView.adopt(view)
        view.settings.apply {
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
            mediaPlaybackRequiresUserGesture = true
            saveFormData = false
        }
        // 不清理或改变其他 WebView 的全局 cookie、缓存、timer 或调试设置。
        CookieManager.getInstance().setAcceptThirdPartyCookies(view, false)
        view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
    }

    abstract class RendererAwareClient : WebViewClient() {
        // 旧回调没有主帧、方法或 header，不能交给依赖完整请求身份的资源策略。
        @Suppress("OVERRIDE_DEPRECATION")
        override fun shouldInterceptRequest(view: WebView, url: String): WebResourceResponse =
            WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", mapOf("Cache-Control" to "no-store"),
                byteArrayOf().inputStream())

        final override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            // 终态由共享 owner 登记，换 client 或弱引用回收后也不重复撤权。
            NyxWebHostView.handleRendererGone(view) { onRendererGone(view, detail.didCrash()) }
            return true
        }

        // owner 先封闭实例事件，再由业务撤权；遗留工厂仍负责销毁原始 WebView。
        protected abstract fun onRendererGone(view: WebView, didCrash: Boolean)
    }
}
