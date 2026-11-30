// 复用 Android WebView 的实例级安全设置与 renderer 退出回调，不管理页面策略或会话资源。
package app.nyx.nyx.webview

import android.view.View
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient

internal object NyxWebViewCore {
    // 创建视图后、加载页面前调用；JS、图片和新窗口策略仍由各宿主配置。
    @Suppress("DEPRECATION")
    fun applyLockedSettings(view: WebView) {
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
        final override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            onRendererGone(view, detail.didCrash())
            return true
        }

        // 宿主负责处理该实例的撤权与销毁，不能复用已失效的 WebView。
        protected abstract fun onRendererGone(view: WebView, didCrash: Boolean)
    }
}
