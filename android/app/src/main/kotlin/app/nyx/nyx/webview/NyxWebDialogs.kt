// 使用 WebView 真实 Activity 显示原生提示与确认框，并在窗口关闭或文档销毁时完成 JavaScript 回调。
package app.nyx.nyx.webview

import android.app.AlertDialog
import android.webkit.JsResult
import android.webkit.WebView

internal object NyxWebDialogs {
    private val pending = mutableMapOf<WebView, Request>()

    fun alert(view: WebView, message: String, result: JsResult): Boolean =
        show(view, message, result, confirmation = false)

    fun confirm(view: WebView, message: String, result: JsResult): Boolean =
        show(view, message, result, confirmation = true)

    fun cancel(view: WebView) {
        pending[view]?.finish(false)
    }

    private fun show(view: WebView, message: String, result: JsResult, confirmation: Boolean): Boolean {
        val activity = nyxWebActivity(view.context)
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            result.cancel()
            return true
        }
        val request = Request(view, result)
        val previous = pending.put(view, request)
        request.protect(NyxWebSystemUi.begin(view) { request.finish(false) })
        previous?.finish(false)
        if (pending[view] !== request) return true
        if (!request.isProtected) {
            request.finish(false)
            return true
        }
        try {
            val builder = AlertDialog.Builder(activity)
                .setMessage(message)
                .setPositiveButton(android.R.string.ok) { _, _ -> request.finish(true) }
                .setOnCancelListener { request.finish(!confirmation) }
            if (confirmation) {
                builder.setNegativeButton(android.R.string.cancel) { _, _ -> request.finish(false) }
            }
            val dialog = builder.create()
            request.dialog = dialog
            dialog.setOnDismissListener { request.finish(!confirmation) }
            dialog.show()
        } catch (_: Exception) {
            request.finish(false)
        }
        return true
    }

    private class Request(val view: WebView, private var result: JsResult?) {
        var dialog: AlertDialog? = null
        private var endSystemUi: (() -> Unit)? = null
        val isProtected: Boolean get() = endSystemUi != null

        fun protect(end: (() -> Unit)?) {
            if (result == null) end?.invoke() else endSystemUi = end
        }

        fun finish(confirmed: Boolean) {
            val reply = result ?: return
            result = null
            if (pending[view] === this) pending.remove(view)
            val window = dialog
            dialog = null
            val end = endSystemUi
            endSystemUi = null
            try {
                runCatching { window?.dismiss() }
                runCatching { if (confirmed) reply.confirm() else reply.cancel() }
            } finally {
                end?.invoke()
            }
        }
    }
}
