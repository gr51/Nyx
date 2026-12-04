// 为 WebView 文件输入启动 Android 系统文档选择器，隔离请求结果并回传获授权的内容 URI。
package app.nyx.nyx.webview

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.webkit.MimeTypeMap
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import java.util.Locale

internal class NyxWebFilePicker : FlutterPlugin, ActivityAware, PluginRegistry.ActivityResultListener {
    private var binding: ActivityPluginBinding? = null
    private var pending: Pick? = null
    private val launchedCodes = mutableSetOf<Int>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        detach()
        this.binding = binding
        binding.addActivityResultListener(this)
        pickers.add(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = detach()
    override fun onDetachedFromActivity() = detach()

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detach()
        reservedCodes.removeAll(launchedCodes)
        launchedCodes.clear()
    }

    private fun detach() {
        pickers.remove(this)
        binding?.removeActivityResultListener(this)
        binding = null
        pending?.let { complete(it, null) }
    }

    private fun open(view: WebView, callback: ValueCallback<Array<Uri>>,
                     params: WebChromeClient.FileChooserParams) {
        val activity = binding?.activity
        val code = allocateRequestCode()
        if (activity == null || activity.isFinishing || activity.isDestroyed ||
            (params.mode != WebChromeClient.FileChooserParams.MODE_OPEN &&
                params.mode != WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE) || code == null) {
            if (code != null) reservedCodes.remove(code)
            pending?.let { complete(it, null) }
            callback.onReceiveValue(null)
            return
        }
        val request = Pick(code, view,
            params.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE, callback)
        val previous = pending
        pending = request
        request.protect(NyxWebSystemUi.begin(view) { complete(request, null) })
        previous?.let { complete(it, null) }
        if (pending !== request) return
        if (!request.isProtected || binding?.activity !== activity) {
            complete(request, null)
            return
        }
        try {
            val types = acceptMimeTypes(params.acceptTypes.orEmpty())
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                type = if (types.size == 1) types.single() else "*/*"
                if (types.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, request.multiple)
            }
            request.launched = true
            launchedCodes.add(code)
            activity.startActivityForResult(intent, code)
        } catch (_: Exception) {
            launchedCodes.remove(code)
            reservedCodes.remove(code)
            request.launched = false
            complete(request, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (!launchedCodes.remove(requestCode)) return false
        reservedCodes.remove(requestCode)
        // 旧选择器迟到的结果只消耗自己的请求码，不能完成替换后的新回调。
        val request = pending?.takeIf { it.code == requestCode } ?: return true
        val activity = binding?.activity
        val uris = if (resultCode == Activity.RESULT_OK && data != null && activity != null) {
            runCatching {
                val selected = linkedSetOf<Uri>()
                data.data?.let(selected::add)
                data.clipData?.let { clip ->
                    for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let(selected::add)
                }
                val candidates = if (request.multiple) selected.toList() else selected.take(1)
                val granted = data.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0
                candidates.takeIf { values -> granted && values.isNotEmpty() && values.all { uri ->
                    uri.scheme == "content" && !uri.authority.isNullOrEmpty() &&
                        activity.checkUriPermission(uri, Process.myPid(), Process.myUid(),
                            Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED
                } }?.toTypedArray()
            }.getOrNull()
        } else null
        complete(request, uris)
        return true
    }

    private fun complete(request: Pick, uris: Array<Uri>?) {
        if (pending === request) pending = null
        if (!request.launched) reservedCodes.remove(request.code)
        request.finish(uris)
    }

    private class Pick(val code: Int, val view: WebView, val multiple: Boolean,
                       private var callback: ValueCallback<Array<Uri>>?) {
        var launched = false
        private var endSystemUi: (() -> Unit)? = null
        val isProtected: Boolean get() = endSystemUi != null

        fun protect(end: (() -> Unit)?) {
            if (callback == null) end?.invoke() else endSystemUi = end
        }

        fun finish(uris: Array<Uri>?) {
            val reply = callback ?: return
            callback = null
            val end = endSystemUi
            endSystemUi = null
            try {
                runCatching { reply.onReceiveValue(uris) }
            } finally {
                end?.invoke()
            }
        }
    }

    companion object {
        private const val FIRST_REQUEST_CODE = 0x3000
        private const val LAST_REQUEST_CODE = 0x4dff
        private var nextRequestCode = FIRST_REQUEST_CODE
        private val reservedCodes = mutableSetOf<Int>()
        private val pickers = mutableSetOf<NyxWebFilePicker>()

        fun show(view: WebView, callback: ValueCallback<Array<Uri>>,
                 params: WebChromeClient.FileChooserParams): Boolean {
            val activity = nyxWebActivity(view.context)
            val picker = pickers.firstOrNull { it.binding?.activity === activity }
            if (picker == null) callback.onReceiveValue(null) else picker.open(view, callback, params)
            return true
        }

        fun cancel(view: WebView) {
            pickers.toList().forEach { picker ->
                picker.pending?.takeIf { it.view === view }?.let { picker.complete(it, null) }
            }
        }

        private fun allocateRequestCode(): Int? {
            repeat(LAST_REQUEST_CODE - FIRST_REQUEST_CODE + 1) {
                val code = nextRequestCode
                nextRequestCode = if (code == LAST_REQUEST_CODE) FIRST_REQUEST_CODE else code + 1
                if (reservedCodes.add(code)) return code
            }
            return null
        }

        private fun acceptMimeTypes(acceptTypes: Array<out String>): List<String> {
            val types = linkedSetOf<String>()
            for (raw in acceptTypes) {
                for (part in raw.split(',')) {
                    val accepted = part.trim().lowercase(Locale.ROOT).substringBefore(';')
                    if (accepted.isEmpty()) continue
                    val type = when {
                        accepted.startsWith('.') || accepted.startsWith("*.") -> {
                            val extension = accepted.substringAfterLast('.')
                            // JSONL 在文档提供器中没有统一 MIME，保留系统手选，避免把有效记录隐藏。
                            when (extension) {
                                "jsonl", "ndjson" -> return listOf("*/*")
                                "json" -> "application/json"
                                "png" -> "image/png"
                                else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                                    ?: return listOf("*/*")
                            }
                        }
                        accepted in JSON_LINES_MIME_TYPES -> return listOf("*/*")
                        MIME_TYPE.matches(accepted) -> accepted
                        else -> return listOf("*/*")
                    }
                    if (type == "*/*") return listOf(type)
                    types.add(type)
                }
            }
            return types.toList().ifEmpty { listOf("*/*") }
        }

        private val JSON_LINES_MIME_TYPES = setOf(
            "application/jsonl", "application/jsonlines", "application/x-jsonlines",
            "application/ndjson", "application/x-ndjson", "text/jsonl", "text/x-jsonl"
        )
        private val MIME_TYPE = Regex("(?:[a-z0-9!#$&^_.+-]+|\\*)/(?:[a-z0-9!#$&^_.+-]+|\\*)")
    }
}
