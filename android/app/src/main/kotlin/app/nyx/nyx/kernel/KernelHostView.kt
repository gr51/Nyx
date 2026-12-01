// 承载可信内核专用运行，连接原始 RPC、权威快照握手及可等待的撤销和 WebView 回收。
package app.nyx.nyx.kernel

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.webkit.WebView
import app.nyx.nyx.webview.NyxWebHostView
import app.nyx.nyx.webview.NyxWebProfileLease
import android.widget.FrameLayout
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

internal class KernelHostView(context: Context, private val channel: MethodChannel,
    private val isActive: () -> Boolean, private val onDisposed: (KernelHostView) -> Unit,
) : PlatformView {
    private val container = FrameLayout(context)
    private val main = Handler(Looper.getMainLooper())
    // owner 可能已有排队的 dispose；独立 Handler 可在宿主清理业务队列后续接销毁等待。
    private val destructionWait = Handler(Looper.getMainLooper())
    private val history = KernelRunHistory()
    private var run: Run? = null
    private var retiring: Run? = null
    private var disposed = false
    private val debugLogging =
        (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    private val mount = serial.incrementAndGet()

    private enum class Event { CREATED, LOAD_STARTED, READY, CLOSE_REQUESTED, DESTROY_REQUESTED, RENDERER_GONE }
    private enum class CloseReason {
        DART_CLOSE, DISPOSE, ACTIVATION_TIMEOUT, SECURITY_REJECT,
        BRIDGE_FAILURE, RENDERER_GONE, BUSY, FAILURE,
    }

    // 仅调试包输出固定枚举、进程内序号与布尔值；不输出会话、epoch、frame、路径或正文。
    private fun trace(event: Event, reason: CloseReason? = null,
        didCrash: Boolean? = null, rendererGone: Boolean? = null) {
        if (!debugLogging) return
        runCatching {
            Log.i("NyxWebViewLifecycle", "kind=KERNEL mount=$mount event=${event.name}" +
                (reason?.let { " reason=${it.name}" } ?: "") +
                (didCrash?.let { " didCrash=$it" } ?: "") +
                (rendererGone?.let { " rendererGone=$it" } ?: ""))
        }
    }

    private companion object { val serial = AtomicLong() }

    // 原生回调、截止时间与关闭竞争时，每个 MethodChannel result 仍只完成一次。
    private class Reply(private val delegate: MethodChannel.Result) : MethodChannel.Result {
        private val completed = AtomicBoolean()
        override fun success(result: Any?) = finish { delegate.success(result) }
        override fun error(code: String, message: String?, details: Any?) =
            finish { delegate.error(code, message, details) }
        override fun notImplemented() = finish { delegate.notImplemented() }
        private fun finish(send: () -> Unit) {
            if (completed.compareAndSet(false, true)) {
                try { send() } catch (_: Exception) { /* 引擎已解绑时仍完成本地回收。 */ }
            }
        }
    }

    private class Run(val scope: KernelScope, val features: List<String>, val owner: NyxWebHostView,
        val web: WebView, val startResult: Reply) {
        val generation = serial.incrementAndGet()
        val document = KernelRootDocument()
        val sends = mutableMapOf<Reply, Runnable>()
        val closeWaiters = mutableListOf<Reply>()
        var bridge: KernelJsonBridge? = null
        var activationDeadline: Runnable? = null
        var disposalDeadline: Runnable? = null
        var ready = false
        var revoked = false
        var destroyed = false
        var reclaiming = false
        var destructionFailed = false
        var rendererGone = false
    }

    init {
        channel.setMethodCallHandler(::handle)
        trace(Event.CREATED)
    }

    private fun isCurrent(value: Run) = !disposed && run === value && !value.revoked &&
        value.document.isActive() && value.owner.view === value.web

    private fun handle(call: MethodCall, delegate: MethodChannel.Result) {
        val result = Reply(delegate)
        try {
            if (disposed) throw KernelHostRejection("unavailable")
            val input = call.arguments as? Map<*, *> ?: throw KernelHostRejection("invalid")
            when (call.method) {
                "start" -> start(input, result)
                "close" -> {
                    if (input.keys != setOf("sessionId", "epoch", "frameId")) throw KernelHostRejection("invalid")
                    val scope = KernelScope.parse(input)
                    val current = run ?: retiring
                    if (current != null && current.scope == scope) {
                        current.closeWaiters.add(result)
                        close(current, reason = CloseReason.DART_CLOSE)
                    } else result.success(null)
                }
                "send" -> send(input, result)
                else -> result.notImplemented()
            }
        } catch (error: KernelHostRejection) {
            result.error(error.code, "Kernel unavailable", null)
        } catch (_: Exception) {
            run?.let { close(it) }
            result.error("unavailable", "Kernel unavailable", null)
        }
    }

    private fun start(input: Map<*, *>, result: Reply) {
        if (!isActive() || Build.VERSION.SDK_INT < 26) throw KernelHostRejection("unavailable")
        if (run != null || retiring != null) throw KernelHostRejection("busy")
        if (input.keys != setOf("sessionId", "epoch", "frameId", "features")) throw KernelHostRejection("invalid")
        val scope = KernelScope.parse(input)
        val features = KernelAssetPolicy.capabilities(input["features"])
        history.accept(scope)
        val profile = if (NyxWebProfileLease.isSupported()) {
            NyxWebProfileLease.acquire("nyx-kernel-${UUID.randomUUID()}")
                ?: throw KernelHostRejection("unavailable")
        } else null
        // 无 Profile 的设备仍只运行随机源的 APK 白名单文档，禁用存储、网络并拒绝凭据请求。
        val owner = NyxWebHostView.create(container.context, profileLease = profile) {}
        val view = owner.view ?: throw KernelHostRejection("unavailable")
        val next = Run(scope, features, owner, view, result)
        if (!KernelHostFactory.leases.claim(scope.sessionId, next)) {
            trace(Event.CLOSE_REQUESTED, reason = CloseReason.BUSY)
            trace(Event.DESTROY_REQUESTED, rendererGone = false)
            owner.dispose()
            throw KernelHostRejection("busy")
        }
        run = next
        val configuration = JSONObject(mapOf("frameId" to scope.frameId, "features" to features)).toString()
        val bridge = KernelJsonBridge(main, scope.frameId,
            isDocumentCurrent = { next.document.isReady() && isCurrent(next) },
            receive = { raw, reply -> receive(next, raw, reply) },
            // 取消的 ack、已撤销订阅等可合法返回 false；JS 解码失败会自行 fail，不能据 false 伪判传输失败。
            send = { raw -> evaluate(next, raw) {} },
            configuration = { configuration },
            onReady = {
                if (isCurrent(next) && !next.ready) {
                    next.ready = true
                    next.activationDeadline?.let { main.removeCallbacks(it) }
                    next.activationDeadline = null
                    trace(Event.READY)
                    next.startResult.success(true)
                } else close(next)
            }, onFailure = { close(next, reason = CloseReason.BRIDGE_FAILURE) })
        next.bridge = bridge
        bridge.install(view, scope.sessionId, scope.epoch, next.generation,
            "https://${next.document.assets.host}", isRunCurrent = { isCurrent(next) })
        val bootstrap = if (bridge.modern) kernelBootstrapAdapter(scope, next.generation) else null
        configureKernelWebView(container.context, view, next.document, bootstrap) { rendererGone, didCrash ->
            if (rendererGone) trace(Event.RENDERER_GONE, didCrash = didCrash)
            val reason = if (rendererGone) CloseReason.RENDERER_GONE else CloseReason.SECURITY_REJECT
            if (Looper.myLooper() == main.looper) close(next, rendererGone, reason)
            else main.post { close(next, rendererGone, reason) }
        }
        // 不承载可见卡片；后台由 owner 暂停实例，运行资格随会话撤销或 Activity 销毁结束。
        container.addView(view, FrameLayout.LayoutParams(1, 1))
        view.alpha = 0f
        val deadline = Runnable { close(next, reason = CloseReason.ACTIVATION_TIMEOUT) }
        next.activationDeadline = deadline
        if (!main.postDelayed(deadline, 14000)) throw KernelHostRejection("unavailable")
        trace(Event.LOAD_STARTED)
        view.loadUrl(next.document.assets.page)
    }

    private fun send(input: Map<*, *>, result: Reply) {
        val current = run ?: throw KernelHostRejection("unavailable")
        if (!isCurrent(current) || !current.ready || !current.scope.matches(input) ||
            input.keys != setOf("sessionId", "epoch", "frameId", "raw")) throw KernelHostRejection("unavailable")
        val raw = input["raw"] as? String ?: throw KernelHostRejection("invalid")
        if (!KernelJsonBridge.bounded(raw) || current.sends.size >= 16) throw KernelHostRejection("limit")
        val deadline = Runnable {
            if (current.sends.remove(result) != null) {
                result.success(false)
                close(current)
            }
        }
        current.sends[result] = deadline
        if (!main.postDelayed(deadline, 10000)) {
            current.sends.remove(result)
            close(current)
            throw KernelHostRejection("unavailable")
        }
        evaluate(current, raw) { accepted ->
            current.sends.remove(result)?.let {
                main.removeCallbacks(it)
                result.success(accepted)
            }
        }
    }

    private fun receive(current: Run, raw: String, reply: (String) -> Unit) {
        if (!isCurrent(current)) {
            close(current)
            return
        }
        channel.invokeMethod("receive", current.scope.envelope() + mapOf("raw" to raw), object : MethodChannel.Result {
            override fun success(value: Any?) {
                if (!isCurrent(current)) {
                    close(current)
                    return
                }
                val input = value as? Map<*, *>
                val response = input?.get("raw") as? String
                if (input == null || input.keys != setOf("sessionId", "epoch", "frameId", "raw") ||
                    !current.scope.matches(input) || response == null || !KernelJsonBridge.bounded(response)) {
                    close(current)
                } else reply(response)
            }
            override fun error(code: String, message: String?, details: Any?) { close(current) }
            override fun notImplemented() { close(current) }
        })
    }

    private fun evaluate(current: Run, raw: String, complete: (Boolean) -> Unit) {
        if (!isCurrent(current)) {
            close(current)
            return
        }
        try {
            // 只将原始 JSON 包装为字符串字面量；不解析或重编码业务协议。
            val quoted = JSONObject.quote(raw).replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
            current.web.evaluateJavascript("window.__nyxKernelReceive($quoted)") { value ->
                if (!isCurrent(current)) return@evaluateJavascript
                if (value != "true" && value != "false") close(current)
                else complete(value == "true")
            }
        } catch (_: Exception) { close(current) }
    }

    private fun close(current: Run, rendererGone: Boolean = false,
        reason: CloseReason = CloseReason.FAILURE) {
        if (current.destroyed) return
        if (rendererGone) current.rendererGone = true
        if (current.revoked) {
            if (rendererGone || current.destructionFailed) reclaim(current)
            return
        }
        if (run !== current) return
        trace(Event.CLOSE_REQUESTED, reason = reason, rendererGone = rendererGone)
        current.revoked = true
        current.document.revoke()
        run = null
        retiring = current
        current.activationDeadline?.let { main.removeCallbacks(it) }
        current.activationDeadline = null
        val modernBridge = current.bridge?.modern == true
        current.bridge?.close()
        current.bridge = null
        current.startResult.error("unavailable", "Kernel unavailable", null)
        current.sends.toMap().forEach { (result, timer) ->
            main.removeCallbacks(timer)
            result.success(false)
        }
        current.sends.clear()
        // 先通知 Dart 撤销 adapter/写租约；不将 JS 销毁是否成功当作业务撤权条件。
        try { channel.invokeMethod("closed", current.scope.envelope()) } catch (_: Exception) {}
        if (rendererGone) {
            // 死亡 renderer 不再执行 JS、stopLoading 或 removeJavascriptInterface。
            reclaim(current)
            return
        }
        try {
            val deadline = Runnable { reclaim(current) }
            current.disposalDeadline = deadline
            if (!main.postDelayed(deadline, 250)) {
                reclaim(current)
                return
            }
            if (!modernBridge) current.web.removeJavascriptInterface("NyxKernelBridge")
            current.web.stopLoading()
            current.web.evaluateJavascript("window.__nyxKernelDispose && window.__nyxKernelDispose()") {
                reclaim(current)
            }
        } catch (_: Exception) { reclaim(current) }
    }

    private fun reclaim(current: Run) {
        if (current.destroyed || current.reclaiming) return
        current.reclaiming = true
        current.disposalDeadline?.let { main.removeCallbacks(it) }
        current.disposalDeadline = null
        // 业务撤权已经完成；只有底层销毁和 Profile 释放成功才归还内核会话所有权。
        trace(Event.DESTROY_REQUESTED, rendererGone = current.rendererGone)
        fun finish(success: Boolean) {
            current.reclaiming = false
            current.destructionFailed = !success
            if (success) {
                current.destroyed = true
                KernelHostFactory.leases.release(current.scope.sessionId, current)
                if (retiring === current) retiring = null
            }
            val waiters = current.closeWaiters.toList()
            current.closeWaiters.clear()
            waiters.forEach {
                if (success) it.success(null)
                else it.error("unavailable", "Kernel unavailable", null)
            }
        }
        try {
            current.owner.disposeAndWait { state ->
                if (state == NyxWebHostView.DestructionState.NOT_STARTED && !current.destroyed) {
                    // dispose 的 release 可能被 owner 的工作队列延迟；不要把尚未开始当作失败终态。
                    val retry = Runnable {
                        current.reclaiming = false
                        reclaim(current)
                    }
                    if (!destructionWait.postDelayed(retry, 16)) finish(false)
                } else {
                    finish(state == NyxWebHostView.DestructionState.DESTROYED)
                }
            }
        } catch (_: Exception) {
            finish(false)
        }
    }

    // Activity 暂停保留仍被消费的运行与桥；只完成此前已明确撤销的回收。
    fun suspend() { retiring?.let { reclaim(it) } }
    override fun getView(): View = container
    override fun dispose() {
        if (disposed) return
        run?.let { close(it, reason = CloseReason.DISPOSE) }
        disposed = true
        // 引擎/Activity 解绑不能留下依赖 UI 回调才能完成的回收。
        retiring?.let { reclaim(it) }
        main.removeCallbacksAndMessages(null)
        channel.setMethodCallHandler(null)
        onDisposed(this)
    }
}
