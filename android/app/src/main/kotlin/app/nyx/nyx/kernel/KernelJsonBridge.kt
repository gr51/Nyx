// 在可信根文档内提供一次性启动握手与有界原始 JSON 桥，撤销时清空队列并丢弃迟到回包。
package app.nyx.nyx.kernel

import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.WebView
import app.nyx.nyx.webview.NyxWebMessageBridge
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

internal class KernelJsonBridge(
    private val main: Handler,
    private val frameId: String,
    private val isDocumentCurrent: () -> Boolean,
    private val receive: (String, (String) -> Unit) -> Unit,
    private val send: (String) -> Unit,
    private val configuration: () -> String,
    private val onReady: () -> Unit,
    private val onFailure: () -> Unit,
) {
    private val active = AtomicBoolean(true)
    private val configured = AtomicBoolean()
    private val signalled = AtomicBoolean()
    private val failurePosted = AtomicBoolean()
    private val tasks = KernelReplyRegistry<Pending>(MAX_QUEUED)
    // 每桥私有 Handler；关闭可以移除本桥全部回调，不影响宿主或其他 WebView。
    private val queue = Handler(main.looper)
    private val lifecycle = Any()
    private var shared: NyxWebMessageBridge? = null
    @Volatile var modern = false
        private set

    // 固定 APK bootstrap 通过适配模块消费共享桥；仅设备不支持时使用原有独立内核通道。
    fun install(view: WebView, sessionId: String, epoch: Long, generation: Long, origin: String,
        isRunCurrent: () -> Boolean) {
        check(Looper.myLooper() == main.looper)
        val installed = NyxWebMessageBridge.install(view, "NyxKernelMessages", sessionId, epoch, generation,
            setOf(origin), setOf("kernel.configuration", "kernel.ready", "kernel.fail", "kernel.post"),
            isSessionCurrent = { session, currentEpoch, currentGeneration ->
                active.get() && isRunCurrent() && session == sessionId && currentEpoch == epoch &&
                    currentGeneration == generation
            }, onRequest = { request, reply -> receiveShared(request, reply) })
        when (installed) {
            is NyxWebMessageBridge.InstallResult.Installed -> {
                shared = installed.bridge
                modern = true
            }
            is NyxWebMessageBridge.InstallResult.Failed -> {
                if (installed.reason != NyxWebMessageBridge.InstallFailure.UNSUPPORTED) {
                    throw KernelHostRejection("unavailable")
                }
                view.addJavascriptInterface(this, "NyxKernelBridge")
            }
        }
    }

    private fun receiveShared(request: NyxWebMessageBridge.Request, reply: NyxWebMessageBridge.Reply) {
        if (!available()) {
            reply.fail(NyxWebMessageBridge.ReplyError.UNAVAILABLE)
            failClosed()
            return
        }
        val params = request.params
        when (request.method) {
            "kernel.configuration" -> {
                if (params.length() != 0) { failClosed(); return }
                val value = this.configuration() ?: return
                if (!reply.success(JSONObject().put("raw", value).toString())) failClosed()
            }
            "kernel.ready", "kernel.fail" -> {
                if (params.keys().asSequence().toSet() != setOf("frameId") ||
                    params.opt("frameId") != frameId) { failClosed(); return }
                if (request.method == "kernel.ready") ready(frameId) else fail(frameId)
                reply.success("{}")
            }
            "kernel.post" -> {
                val raw = params.opt("raw") as? String
                if (params.keys().asSequence().toSet() != setOf("raw") || raw == null ||
                    !configured.get() || !bounded(raw)) { failClosed(); return }
                // 原始 RPC 字符串完整保留；Dart 仍独占协议、业务能力和写租约校验。
                dispatch(raw) { response ->
                    if (!reply.isCurrent() || !reply.success(JSONObject().put("raw", response).toString())) failClosed()
                }
            }
            else -> { reply.fail(NyxWebMessageBridge.ReplyError.FORBIDDEN); failClosed() }
        }
    }

    // 入队与关闭共用门闩，防止 close 清理之后又排入持有宿主的迟到闭包。
    private fun enqueue(task: Runnable, delay: Long = 0): Boolean = synchronized(lifecycle) {
        active.get() && queue.postDelayed(task, delay)
    }

    private class Pending {
        lateinit var dispatch: Runnable
        lateinit var deadline: Runnable
    }

    private fun available() = active.get() && !failurePosted.get() && isDocumentCurrent()

    private fun failClosed() {
        if (active.get() && failurePosted.compareAndSet(false, true)) {
            enqueue(Runnable { if (active.get()) onFailure() })
        }
    }

    @JavascriptInterface
    fun configuration(): String? {
        if (!available() || !configured.compareAndSet(false, true)) {
            failClosed()
            return null
        }
        return try { configuration.invoke() } catch (_: Exception) {
            failClosed()
            null
        }
    }

    @JavascriptInterface
    fun ready(frame: String?) {
        if (!available() || !configured.get() || frame != frameId ||
            !signalled.compareAndSet(false, true)) {
            failClosed()
            return
        }
        enqueue(Runnable { if (available()) onReady() else failClosed() })
    }

    @JavascriptInterface
    fun fail(frame: String?) {
        // 错误帧也不能维持原生 owner；参数仅作定向握手，不当作权限凭据。
        failClosed()
    }

    @JavascriptInterface
    fun post(raw: String?) {
        dispatch(raw, send)
    }

    private fun dispatch(raw: String?, completeReply: (String) -> Unit) {
        if (!available() || !configured.get() || raw == null || !bounded(raw)) {
            failClosed()
            return
        }
        val task = Pending()
        task.deadline = Runnable {
            if (tasks.take(task) != null) failClosed()
        }
        task.dispatch = Runnable {
            if (!available()) {
                tasks.take(task)
                failClosed()
                return@Runnable
            }
            if (!enqueue(task.deadline, TIMEOUT_MS)) {
                tasks.take(task)
                failClosed()
                return@Runnable
            }
            try {
                // 原样转发，重复键、深度、字段与业务权限由现有 Dart adapter 校验。
                val replied = AtomicBoolean()
                receive(raw) { reply ->
                    if (active.get() && replied.compareAndSet(false, true)) {
                        val complete = Runnable {
                            if (tasks.take(task) != null) {
                                queue.removeCallbacks(task.deadline)
                                if (!available() || !bounded(reply)) {
                                    failClosed()
                                } else {
                                    try { completeReply(reply) } catch (_: Exception) { failClosed() }
                                }
                            }
                        }
                        if (Looper.myLooper() == main.looper) complete.run()
                        else if (!enqueue(complete)) failClosed()
                    }
                }
            } catch (_: Exception) {
                tasks.take(task)
                queue.removeCallbacks(task.deadline)
                failClosed()
            }
        }
        // 从 JavascriptInterface 线程入队前占槽，避免主线程尚未处理时无界堆积。
        if (!tasks.add(task, task)) {
            failClosed()
            return
        }
        if (!enqueue(task.dispatch)) {
            tasks.take(task)
            failClosed()
        }
    }

    // 仅 UI 线程调用；不依赖 JS dispose 成功即可同步撤销原生任务。
    fun close(): Unit = synchronized(lifecycle) {
        if (!active.getAndSet(false)) return
        tasks.drain()
        queue.removeCallbacksAndMessages(null)
        shared?.revoke()
        shared = null
    }

    companion object {
        private const val MAX_QUEUED = 32 // 16 个业务槽之外保留取消消息容量。
        private const val TIMEOUT_MS = 10000L
        fun bounded(raw: String) = raw.length <= 262144 && raw.toByteArray(Charsets.UTF_8).size <= 262144
    }
}
