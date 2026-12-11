// 由会话执行管理器持有本地插件文档，复用 WebView owner、Profile 与租约桥；可见 surface 仅临时挂载。
package app.nyx.nyx.plugins

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import android.os.Message
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.util.Log
import android.webkit.*
import android.widget.FrameLayout
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebViewCompat
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.StandardMessageCodec
import androidx.webkit.WebViewFeature
import app.nyx.nyx.webview.NyxWebHostView
import app.nyx.nyx.webview.NyxWebMessageBridge
import app.nyx.nyx.webview.NyxWebProfileLease
import app.nyx.nyx.webview.NyxPluginHostApi
import app.nyx.nyx.webview.NyxPluginHostCallbackApi
import app.nyx.nyx.webview.NyxWebViewCore
import app.nyx.nyx.webview.WebHostPigeonError
import app.nyx.nyx.webview.WebHostPluginStartMessage
import io.flutter.plugin.common.BinaryMessenger
import org.json.JSONObject
import org.json.JSONTokener

private const val maxGenerationText = 1024 * 1024
private const val maxHostMessageBytes = 32 * 1024 * 1024
// generationChunk 接收端在 PluginBootstrap 中固定上限 16384 码元，保持原值。
private const val hostChunkUnits = 16 * 1024
private const val sdkTransferThresholdUnits = 64 * 1024
private const val sdkTransferFallbackChunkBytes = 256 * 1024
private const val storageDeadlineMillis = 29_000L
private const val maxSdkResultUnits = 16 * 1024 * 1024
// 本地文档走一次性回执；预算只挡住异常超大负载。
private const val maxSdkResultBytes = 16 * 1024 * 1024
// 分块读写大角色卡二进制会连续触发数百次顺序 RPC，避免触发 64/s 静默限流。
private const val maxPluginMessagesPerSecond = 1024
private const val maxPluginJsonDepth = 64
private const val maxPluginJsonNodes = 262144
private val generationErrorCode = Regex("[a-z_]{1,64}")

private fun parsePluginJson(raw: String): JSONObject =
    NyxWebMessageBridge.parseObject(
        raw,
        maxBytes = maxHostMessageBytes,
        maxDepth = maxPluginJsonDepth,
        maxNodes = maxPluginJsonNodes,
    ) ?: throw IllegalArgumentException("invalid_plugin_json")

private class PluginStartFailure(val code: String) : IllegalStateException(code)

private class PluginPendingLease(
    val reply: NyxWebMessageBridge.Reply,
    val deadline: Runnable,
    val expiresAt: Long = Long.MAX_VALUE,
)

/** 执行不依赖 PlatformView；管理器分配独占通道并负责最终关闭。 */
internal class LocalPluginRuntime(
    private val context: Context,
    private val messenger: BinaryMessenger,
    private val binding: String,
) : NyxPluginHostApi {

    private val callbacks = NyxPluginHostCallbackApi(messenger, binding)
    // 直接持有 sdk 通道，空回复按失败处理，避免生成代码在空值上强转。
    private val sdkChannel = BasicMessageChannel<Any?>(
        messenger,
        "dev.flutter.pigeon.nyx.NyxPluginHostCallbackApi.sdk.$binding",
        StandardMessageCodec.INSTANCE,
    )
    private var surface: FrameLayout? = null
    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var owner: NyxWebHostView? = null
    private var resources: PluginResources? = null
    private var bridge: NyxWebMessageBridge? = null
    private var disposed = false
    private var ready = false
    private val pending = mutableMapOf<Int, PluginPendingLease>()
    private var generationId: Int? = null
    private var lastRequestId = 0
    private var hostMessageId = 0L
    private val deadline = Runnable { fail("activation_timeout") }

    init {
        NyxPluginHostApi.setUp(messenger, this, binding)
    }

    private fun <T> command(block: () -> T): T {
        if (disposed) throw WebHostPigeonError("runtime_rejected", "Plugin host rejected operation")
        return try {
            block()
        } catch (failure: Exception) {
            throw WebHostPigeonError((failure as? PluginStartFailure)?.code ?: "runtime_rejected",
                "Plugin host rejected operation")
        }
    }

    override fun start(request: WebHostPluginStartMessage) {
        try {
            command {
                stop()
                val sdk = if (request.capabilities.contains("sdk.invoke")) {
                    runCatching {
                        context.assets.open("flutter_assets/assets/plugins/nyx-sdk.js").use { it.readBytes() }
                    }.getOrNull() ?: throw PluginStartFailure("sdk_unavailable")
                } else null
                start(PluginResources(mapOf(
                    "instanceId" to request.instanceId,
                    "sessionId" to request.sessionId,
                    "sessionEpoch" to request.sessionEpoch,
                    "run" to request.run,
                    "entry" to request.entry,
                    "css" to request.css,
                    "files" to request.files,
                    "capabilities" to request.capabilities,
                    "contextJson" to request.contextJson,
                    "initialState" to request.initialState,
                ), sdk))
            }
        } catch (failure: WebHostPigeonError) {
            if (!disposed) stop()
            throw failure
        }
    }

    override fun event(messageJson: String) = command {
        val m = parsePluginJson(messageJson)
        val r = resources ?: error("inactive")
        val capability = m.getString("capability")
        val name = m.getString("name")
        require(current(r) && r.matches(m) && capability in r.capabilities)
        val payload = m.getJSONObject("payload")
        when (capability) {
            "chat.read" -> {
                require(ready && name in setOf("draft.changed", "turn.saved", "reply.completed"))
                require(payload.toString().length <= 262144)
                if (name == "draft.changed") require(payload.length() == 1 && payload.opt("text") is String)
            }
            "sdk.invoke" -> {
                // activate 中的注册与读取可同步产生事件；仍须绑定当前文档全部身份字段。
                require(r.isDocumentReady() && r.matchesDocument(m) && name == "sdk.event")
                val json = payload.toString()
                require(json.length <= maxSdkResultUnits && json.toByteArray(Charsets.UTF_8).size <= maxSdkResultBytes)
            }
            else -> error("invalid_plugin_event")
        }
        if (!postPluginPayload(r, m.put("kind", "event"))) {
            fail("load_failed")
            throw PluginStartFailure("load_failed")
        }
    }

    override fun generationDelta(messageJson: String) = command {
        val m = parsePluginJson(messageJson)
        val r = resources ?: error("inactive")
        val id = m.opt("id") as? Int
        val text = m.opt("text") as? String ?: error("invalid_generation_text")
        if (current(r) && ready && r.matches(m) && "chat.generate" in r.capabilities &&
            id != null && generationId == id && text.length <= maxGenerationText) {
            if (!postPluginPayload(r, JSONObject().put("kind", "generationDelta")
                    .put("id", id).put("text", text))) fail("load_failed")
        }
    }

    override fun stop(scopeJson: String) = command {
        if (resources?.matches(parsePluginJson(scopeJson)) == true) stop()
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    private fun start(r: PluginResources) {
        resources = r
        if (Build.VERSION.SDK_INT < 26) throw PluginStartFailure("renderer_unsupported")
        val messaging = runCatching {
            WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
                WebViewFeature.isFeatureSupported(WebViewFeature.POST_WEB_MESSAGE)
        }.getOrDefault(false)
        if (!messaging) throw PluginStartFailure("web_message_unsupported")
        val lease = NyxWebProfileLease.acquire("nyx-plugin-${r.documentLeaseId}")
            ?: throw PluginStartFailure("web_profile_unavailable")
        // 租约在 owner 安装设置和生命周期前绑定；创建失败也由该唯一 owner 完成底层销毁。
        val host = NyxWebHostView.create(context, lease) { view -> configure(r, view) }
        owner = host
        r.bindHost { host.view != null }
        val view = checkNotNull(host.view)
        surface?.addView(view)
        // 脚本文档始终允许离屏执行，Activity 暂停仍由共享 owner 统一暂停。
        host.setOffscreenExecutionAllowed(true)
        host.setActive(true)
        check(main.postDelayed(deadline, 15000))
        view.loadUrl(r.page)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun configure(r: PluginResources, view: WebView) {
        fun rejectNavigation() { if (web === view) fail("navigation_denied") }
        web = view
        view.settings.apply {
            javaScriptEnabled = true
            setSupportMultipleWindows(true) // 新窗口只到 onCreateWindow，默认拒绝。
        }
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
            override fun onConsoleMessage(message: ConsoleMessage): Boolean {
                val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
                if (debuggable) {
                    Log.w("NyxPluginConsole", "${r.scope.getString("instanceId")}: ${message.message()} @${message.sourceId()}:${message.lineNumber()}")
                }
                return true
            }
            override fun onShowCustomView(view: android.view.View, callback: CustomViewCallback) {
                callback.onCustomViewHidden()
            }
        }
        view.webViewClient = object : NyxWebViewCore.RendererAwareClient() {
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
            override fun onRendererGone(view: WebView, didCrash: Boolean) {
                if (view === web) fail("renderer_gone", rendererGone = true)
            }
        }
        when (val installed = NyxWebMessageBridge.install(
            view = view,
            jsObjectName = "NyxBridge",
            sessionId = r.sessionId,
            epoch = r.epoch,
            generation = r.generation,
            allowedOrigins = setOf(r.origin),
            allowedMethods = r.methods,
            maxPerSecond = maxPluginMessagesPerSecond,
            isSessionCurrent = { sessionId, epoch, generation ->
                !disposed && resources === r && web === view &&
                    NyxWebHostView.forView(view)?.view === view &&
                    sessionId == r.sessionId && epoch == r.epoch && generation == r.generation
            },
            onRequest = { request, reply ->
                // sdk 承载卡脚本文档与插件之间的完整往返（含世界书、资源与回调结果），
                // 与 SDK 结果上限保持同一个 16MB 帧额度；其余控制消息维持短消息上限。
                val isSdk = request.params.optString("method") == "sdk"
                val maxParamsBytes = if (isSdk) maxSdkResultBytes else 65536
                if (current(r) && r.isDocumentReady() && request.sourceOrigin == r.origin &&
                    request.method == "plugin.request" && r.matchesDocument(request.params) &&
                    request.params.toString().toByteArray(Charsets.UTF_8).size <= maxParamsBytes) {
                    incoming(r, request.params, reply)
                } else reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            },
        )) {
            is NyxWebMessageBridge.InstallResult.Installed -> bridge = installed.bridge
            is NyxWebMessageBridge.InstallResult.Failed -> throw PluginStartFailure(
                if (installed.reason == NyxWebMessageBridge.InstallFailure.UNSUPPORTED) "web_message_unsupported"
                else "web_message_unavailable",
            )
        }
    }

    private fun current(r: PluginResources) = !disposed && resources === r && web != null && owner?.view === web

    private fun incoming(r: PluginResources, m: JSONObject, transport: NyxWebMessageBridge.Reply) {
        val method = m.optString("method")
        val capability = when (method) {
            "ready", "failed" -> "runtime.lifecycle"
            "get", "set" -> "storage.local"
            "sdk" -> "sdk.invoke"
            "generate", "generateRaw", "stopGeneration" -> "chat.generate"
            else -> null
        }
        if (capability == null || (capability != "runtime.lifecycle" && capability !in r.capabilities) || m.opt("capability") != capability) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (method in setOf("get", "set", "sdk", "generate", "generateRaw")) {
            val id = m.opt("id") as? Int
            if (id == null || id <= lastRequestId || id in pending || id == generationId) {
                transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                return
            }
            lastRequestId = id
        }
        when (method) {
            "ready" -> {
                if (!transport.success(acknowledgement(r))) return
                if (!ready) {
                    main.removeCallbacks(deadline)
                    ready = true
                    state(r, "ready")
                }
            }
            "failed" -> {
                transport.success(acknowledgement(r))
                fail("plugin_failed")
            }
            "sdk" -> sdk(r, m, transport)
            "generate", "generateRaw" -> generate(r, m, transport)
            "stopGeneration" -> {
                val id = m.opt("id") as? Int
                if (id == null || !ready || id != generationId) {
                    transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    return
                }
                if (transport.success(acknowledgement(r))) callbacks.generation(r.transportMessage(m).toString()) {}
            }
            "get", "set" -> {
                val id = m.opt("id") as? Int
                val key = m.opt("key") as? String
                val value = m.opt("value") as? String
                if (id == null || !ready || key == null || !PluginResources.kvKey.matches(key) ||
                    (method == "set" && (value == null || value.length > 8192))) {
                    transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
                    return
                }
                if (pending.size >= 16 || id == generationId) {
                    transport.fail(NyxWebMessageBridge.ReplyError.BUSY)
                    return
                }
                val deadline = Runnable {
                    val lease = pending.remove(id) ?: return@Runnable
                    lease.reply.fail(NyxWebMessageBridge.ReplyError.TIMEOUT)
                }
                pending[id] = PluginPendingLease(transport, deadline)
                if (!main.postDelayed(deadline, storageDeadlineMillis)) {
                    pending.remove(id)
                    transport.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
                    return
                }
                try {
                    callbacks.storage(r.transportMessage(m).toString()) { outcome ->
                        // run 切换后旧回调不能按复用的业务 id 移除新文档的租约。
                        if (!current(r)) return@storage
                        val lease = pending.remove(id) ?: return@storage
                        main.removeCallbacks(lease.deadline)
                        val result = outcome.getOrNull()
                        val ok = outcome.isSuccess && (result == null || result.length <= 8192)
                        val wire = JSONObject().put("kind", "reply").put("id", id).put("ok", ok)
                            .put("value", if (ok) result ?: JSONObject.NULL else JSONObject.NULL)
                        if (!ok) wire.put("error", "storage_unavailable")
                        lease.reply.success(wire.toString())
                    }
                } catch (_: Exception) {
                    pending.remove(id)?.let { main.removeCallbacks(it.deadline); it.reply.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE) }
                }
            }
        }
    }

    private fun sdk(r: PluginResources, request: JSONObject, transport: NyxWebMessageBridge.Reply) {
        val id = request.opt("id") as? Int
        val operation = request.opt("operation") as? String
        if (id == null || operation == null || request.opt("arguments") !is JSONObject) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        // 文档已取得租约即可进入通用传输；业务写入的活跃语义交由 Dart 裁决。
        if (!current(r) || !r.isDocumentReady() || !r.matchesDocument(request)) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (operation == "transfer.read") {
            val args = request.optJSONObject("arguments")
            val token = args?.opt("token") as? String
            val offset = args?.opt("offset") as? Int
            val wire = JSONObject().put("kind", "reply").put("id", id).put("ok", false)
            val chunk = if (token != null && offset != null) {
                r.readTransferChunk(token, offset, sdkTransferFallbackChunkBytes)
            } else null
            if (chunk == null) {
                wire.put("error", if (token == null || offset == null) "invalid_arguments" else "invalid_response")
            } else {
                wire.put("ok", true).put(
                    "value",
                    JSONObject()
                        .put("data", Base64.encodeToString(chunk.bytes, Base64.NO_WRAP))
                        .put("offset", chunk.nextOffset)
                        .put("done", chunk.done),
                )
            }
            transport.success(wire.toString())
            return
        }
        if (pending.size >= 16) {
            transport.fail(NyxWebMessageBridge.ReplyError.BUSY)
            return
        }
        lateinit var lease: PluginPendingLease
        val timeout = Runnable {
            if (!current(r) || pending[id] !== lease) return@Runnable
            pending.remove(id)
            lease.reply.fail(NyxWebMessageBridge.ReplyError.TIMEOUT)
        }
        lease = PluginPendingLease(transport, timeout, SystemClock.elapsedRealtime() + storageDeadlineMillis)
        pending[id] = lease
        if (!main.postDelayed(timeout, storageDeadlineMillis)) {
            pending.remove(id)
            transport.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
            return
        }
        try {
            sdkChannel.send(listOf<Any?>(r.transportMessage(request).toString())) { reply ->
                val outcome: Result<String> = when {
                    reply is List<*> && reply.size > 1 -> Result.failure(
                        WebHostPigeonError(
                            reply[0] as? String ?: "error",
                            reply[1] as? String ?: "error",
                            reply.getOrNull(2) as? String,
                        ),
                    )
                    reply is List<*> && reply.isNotEmpty() && reply[0] is String ->
                        Result.success(reply[0] as String)
                    else -> Result.failure(
                        WebHostPigeonError("null_reply", "Plugin SDK callback returned no value", ""),
                    )
                }
                if (Looper.myLooper() == Looper.getMainLooper()) completeSdk(r, id, lease, outcome)
                else main.post { completeSdk(r, id, lease, outcome) }
            }
        } catch (_: Exception) {
            if (current(r) && pending[id] === lease) {
                pending.remove(id)
                main.removeCallbacks(timeout)
                transport.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
            }
        }
    }

    private fun completeSdk(r: PluginResources, id: Int, lease: PluginPendingLease, outcome: Result<String>) {
        if (!current(r) || !r.isDocumentReady() || pending[id] !== lease) return
        pending.remove(id)
        main.removeCallbacks(lease.deadline)
        if (SystemClock.elapsedRealtime() >= lease.expiresAt) {
            lease.reply.fail(NyxWebMessageBridge.ReplyError.TIMEOUT)
            return
        }
        val wire = JSONObject().put("kind", "reply").put("id", id).put("ok", false)
        val raw = outcome.getOrNull()
        val rawBytes = raw?.toByteArray(Charsets.UTF_8)
        when {
            outcome.isFailure -> wire.put("error", sdkFailureCode(outcome.exceptionOrNull()))
            raw == null || rawBytes == null || raw.isEmpty() -> wire.put("error", "invalid_response")
            raw.length > maxSdkResultUnits || rawBytes.size > maxSdkResultBytes ->
                wire.put("error", "response_too_large")
            raw.length > sdkTransferThresholdUnits -> {
                val transfer = r.registerTransfer(rawBytes)
                if (transfer != null) {
                    wire.put("ok", true).put(
                        "value",
                        JSONObject().put(
                            "\$nyxTransfer",
                            JSONObject()
                                .put("url", transfer.second)
                                .put("token", transfer.first)
                                .put("length", rawBytes.size),
                        ),
                    )
                } else {
                    val value = parseInlineSdkValue(raw)
                    if (value == null) wire.put("error", "invalid_response")
                    else wire.put("ok", true).put("value", value)
                }
            }
            else -> {
                val value = parseInlineSdkValue(raw)
                if (value == null) wire.put("error", "invalid_response")
                else wire.put("ok", true).put("value", value)
            }
        }
        val json = wire.toString()
        if (SystemClock.elapsedRealtime() >= lease.expiresAt) lease.reply.fail(NyxWebMessageBridge.ReplyError.TIMEOUT)
        else if (current(r) && r.isDocumentReady()) lease.reply.success(json)
    }

    private fun parseInlineSdkValue(raw: String): Any? {
        // 用固定单字段对象复用严格扫描器，使标量、数组与 JSON null 同样接受完整语法校验。
        // 深度和节点预留外层传输信封，不扩大共享桥原有上限。
        val parsed = NyxWebMessageBridge.parseObject(
            "{\"value\":$raw}",
            maxBytes = maxSdkResultBytes + 10,
            maxDepth = maxPluginJsonDepth - 1,
            maxNodes = maxPluginJsonNodes - 32,
        )
        if (parsed == null || parsed.length() != 1 || !parsed.has("value")) return null
        // 单字段包装仍须恰好包含一个根值，不能由原始文本闭合包装后追加成员。
        val tokener = JSONTokener(raw)
        return runCatching {
            val decoded = tokener.nextValue()
            if (tokener.nextClean() != '\u0000') null else decoded
        }.getOrNull()
    }

    private fun sdkFailureCode(error: Throwable?): String =
        (error as? WebHostPigeonError)?.code?.takeIf { it.matches(generationErrorCode) } ?: "sdk_unavailable"

    private fun acknowledgement(r: PluginResources) = "{\"accepted\":true,\"sessionId\":${JSONObject.quote(r.sessionId)},\"epoch\":${r.epoch},\"generation\":${r.generation},\"documentLeaseId\":${JSONObject.quote(r.documentLeaseId)}}"

    private fun generate(r: PluginResources, request: JSONObject, transport: NyxWebMessageBridge.Reply) {
        val id = request.opt("id") as? Int ?: return
        if (id <= 0 || id == generationId || id in pending) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (!ready) {
            transport.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
            return
        }
        val config = request.optJSONObject("config")
        if (config == null || config.toString().toByteArray(Charsets.UTF_8).size > 262144) {
            transport.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN)
            return
        }
        if (generationId != null) {
            transport.fail(NyxWebMessageBridge.ReplyError.BUSY)
            return
        }
        generationId = id
        if (!transport.success(acknowledgement(r))) { generationId = null; return }
        val outbound = r.transportMessage(request).toString()
        if (outbound.toByteArray(Charsets.UTF_8).size > maxHostMessageBytes) {
            generationId = null
            sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                .put("error", "request_too_large"))
            return
        }
        try {
            callbacks.generation(outbound) { outcome ->
                if (!current(r) || generationId != id) return@generation
                generationId = null
                val text = outcome.getOrNull()
                when {
                    outcome.isFailure -> sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                        .put("error", generationFailureCode(outcome.exceptionOrNull())))
                    text == null || text.length > maxGenerationText ->
                        sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                            .put("error", "response_too_large"))
                    else -> sendPluginText(id, text)
                }
            }
        } catch (_: Exception) {
            if (current(r) && generationId == id) {
                generationId = null
                sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", false)
                    .put("error", "generation_unavailable"))
            }
        }
    }

    // Dart 以固定码拒绝时原样转交插件；通道断开等其他失败统一为不可用。
    private fun generationFailureCode(error: Throwable?): String =
        (error as? WebHostPigeonError)?.code?.takeIf { it.matches(generationErrorCode) } ?: "generation_unavailable"

    private fun sendPluginText(id: Int, text: String) {
        val chunks = text.chunked(hostChunkUnits)
        if (chunks.isEmpty()) { sendPluginMessage(JSONObject().put("kind", "reply").put("id", id).put("ok", true).put("value", "")); return }
        val transfer = ++hostMessageId
        chunks.forEachIndexed { index, chunk ->
            val message = JSONObject().put("kind", "generationChunk").put("id", id)
                .put("transfer", transfer).put("index", index).put("value", chunk)
                .put("final", index == chunks.lastIndex)
            if (!sendPluginMessage(message)) { fail("load_failed"); return }
        }
    }

    private fun sendPluginMessage(message: JSONObject): Boolean {
        val active = resources ?: return false
        return postPluginPayload(active, message)
    }

    private fun postPluginPayload(r: PluginResources, payload: JSONObject): Boolean {
        val currentView = web ?: return false
        if (!current(r) || !r.isDocumentReady() || currentView.url != r.page || hostMessageId == Long.MAX_VALUE) return false
        val wire = JSONObject().put("sessionId", r.sessionId).put("epoch", r.epoch)
            .put("generation", r.generation).put("documentLeaseId", r.documentLeaseId)
            .put("requestId", "host-${++hostMessageId}").put("payload", payload)
        val json = wire.toString()
        if (json.toByteArray(Charsets.UTF_8).size > maxHostMessageBytes) return false
        return try {
            WebViewCompat.postWebMessage(currentView, WebMessageCompat(json), Uri.parse(r.origin))
            true
        } catch (_: RuntimeException) { false }
    }
    private fun state(r: PluginResources, status: String) {
        try {
            val payload = JSONObject(r.transportMessage(JSONObject().put("state", status)
                .put("capability", "runtime.lifecycle")).toString())
            callbacks.state(JSONObject().apply {
                put("sessionId", r.sessionId)
                put("instanceId", r.scope.getString("instanceId"))
                put("sessionEpoch", r.epoch)
                put("run", r.generation)
                put("epoch", r.epoch)
                put("generation", r.generation)
                put("documentLeaseId", r.documentLeaseId)
                put("capability", "runtime.lifecycle")
                put("state", status)
                put("payload", payload)
            }.toString()) {}
        } catch (_: Exception) { }
    }
    private fun fail(reason: String, rendererGone: Boolean = false) {
        val r = resources ?: return
        stop(rendererGone)
        try { state(r, reason) } catch (_: Exception) { /* 引擎已解绑时仍完成原生回收。 */ }
    }
    private fun stop(rendererGone: Boolean = false) {
        main.removeCallbacksAndMessages(null)
        val activeResources = resources
        val host = owner
        val view = web
        activeResources?.revoke()
        bridge?.unbind()
        bridge = null
        resources = null
        web = null
        owner = null
        ready = false
        pending.values.forEach { it.reply.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE) }
        pending.clear()
        generationId = null
        lastRequestId = 0
        try {
            // configure 中途失败时 owner 已回收视图；只对仍归活 owner 所有的实例卸载业务回调。
            if (view != null && !rendererGone && host?.view === view) {
                try { view.webChromeClient = null } catch (_: Exception) {}
                try { view.webViewClient = WebViewClient() } catch (_: Exception) {}
                try { view.setDownloadListener(null) } catch (_: Exception) {}
                try { view.setOnLongClickListener(null) } catch (_: Exception) {}
            }
        } finally {
            // 视图移除、底层销毁和 Profile 释放均由唯一 owner 执行。
            host?.dispose()
        }
    }
    fun attachSurface(frame: FrameLayout) {
        check(!disposed) { "Plugin execution is unavailable" }
        check(resources?.capabilities?.contains("ui.render") == true) { "Plugin has no surface capability" }
        val view = web ?: error("Plugin document is unavailable")
        if (surface === frame) return
        (view.parent as? android.view.ViewGroup)?.removeView(view)
        surface = frame
        frame.addView(view)
    }

    fun detachSurface(frame: FrameLayout) {
        if (surface !== frame) return
        val view = web
        if (view?.parent === frame) frame.removeView(view)
        surface = null
    }

    fun dispose(notifyDart: Boolean = false) {
        if (disposed) return
        disposed = true
        // Activity/引擎解绑不是 Dart 主动关闭；同步封闭原生文档并通知会话撤销迟到回调。
        val previous = resources
        if (notifyDart && previous != null) state(previous, "load_failed")
        NyxPluginHostApi.setUp(messenger, null, binding)
        stop()
        surface = null
    }
}

