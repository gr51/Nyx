// 将插件只读 HTML 放入无脚本、无网络和无宿主桥的独立展示面，复用统一 WebView 生命周期。
package app.nyx.nyx.plugins

import android.content.Context
import android.graphics.Color
import android.view.View
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import app.nyx.nyx.webview.NyxWebHostView
import app.nyx.nyx.webview.NyxWebViewCore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class SandboxHtmlViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        SandboxHtmlView(context, messenger, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())

    companion object {
        const val TYPE = "app.nyx/plugin_html"
    }
}

private class SandboxHtmlView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    args: Map<*, *>,
) : PlatformView {
    private val channel = MethodChannel(messenger, "app.nyx/plugin_html/$viewId")
    private var closed = false
    private val owner = NyxWebHostView.create(context) { view ->
        view.setBackgroundColor(Color.TRANSPARENT)
        view.settings.apply {
            javaScriptEnabled = false
            blockNetworkLoads = true
            blockNetworkImage = true
            loadsImagesAutomatically = true
        }
        view.webViewClient = object : NyxWebViewCore.RendererAwareClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            @Suppress("OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(view: WebView, url: String) = true
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse =
                WebResourceResponse("text/plain", "utf-8", 403, "Forbidden",
                    mapOf("Cache-Control" to "no-store"), byteArrayOf().inputStream())

            override fun onPageFinished(view: WebView, url: String) {
                view.post {
                    if (!closed) channel.invokeMethod("height", view.contentHeight.coerceIn(40, 960))
                }
            }

            override fun onRendererGone(view: WebView, didCrash: Boolean) {
                if (!closed) channel.invokeMethod("unavailable", null)
            }
        }
        val html = args["html"] as? String ?: ""
        val foreground = if (args["dark"] == true) "#eeeeee" else "#202124"
        val document = """<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
<style>html,body{margin:0;padding:0;background:transparent;color:$foreground;font:14px sans-serif;overflow-wrap:anywhere}img,table{max-width:100%}pre{white-space:pre-wrap}*{box-sizing:border-box}</style></head><body>$html</body></html>"""
        view.loadDataWithBaseURL("https://plugin-content.invalid/", document, "text/html", "utf-8", null)
    }

    override fun getView(): View? = owner.view

    override fun dispose() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        owner.dispose()
    }
}
