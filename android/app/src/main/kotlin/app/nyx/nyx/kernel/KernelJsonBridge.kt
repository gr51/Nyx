// 提供独立于插件 ABI 的有界、定向、生命周期可撤销内核 JSON 桥。
package app.nyx.nyx.kernel

import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

// 仅供未来独立、禁止导航/子帧/外网的本地内核宿主使用，不能挂到任意网页。
// onClose 必须撤销对应 Dart adapter；JS 尚存活时同时调用 controller.dispose()。
// renderer gone/导航/stop 时宿主必须调用 close，桥对象只交给可信内核引导层。
internal class KernelJsonBridge(
    private val main: Handler = Handler(Looper.getMainLooper()),
    private val receive: (String, (String) -> Unit) -> Unit,
    private val send: (String) -> Unit,
    private val onClose: () -> Unit,
) {
    private val inFlight = AtomicInteger()
    @Volatile private var active = true

    @JavascriptInterface
    fun post(raw: String?) {
        if (!active || raw == null || raw.length > MAX_CHARS || raw.toByteArray(Charsets.UTF_8).size > MAX_BYTES) {
            return
        }
        if (inFlight.incrementAndGet() > MAX_QUEUED) {
            inFlight.decrementAndGet()
            return
        }
        val completed = AtomicBoolean()
        val timeout = Runnable {
            if (completed.compareAndSet(false, true)) {
                inFlight.decrementAndGet()
            }
            // JS 与 Dart 各自的 10 秒截止时间返回 unavailable；此处只回收原生槽。
        }
        val accepted = main.post {
            if (!active) {
                if (completed.compareAndSet(false, true)) {
                    inFlight.decrementAndGet()
                }
                return@post
            }
            main.postDelayed(timeout, TIMEOUT_MS)
            try {
                // 原样传递，禁止 JSONObject 重编码吞掉重复键；Dart 做有界严格校验。
                receive(raw) { reply ->
                    if (completed.compareAndSet(false, true)) {
                        inFlight.decrementAndGet()
                        main.removeCallbacks(timeout)
                        if (active && reply.length <= MAX_CHARS &&
                            reply.toByteArray(Charsets.UTF_8).size <= MAX_BYTES) {
                            main.post {
                                if (active) {
                                    send(reply)
                                }
                            }
                        }
                    }
                }
            } catch (_: Exception) {
                if (completed.compareAndSet(false, true)) {
                    inFlight.decrementAndGet()
                }
                main.removeCallbacks(timeout)
                // 不记录正文或异常；JS 请求截止时间负责拒绝。
            }
        }
        if (!accepted && completed.compareAndSet(false, true)) {
            inFlight.decrementAndGet()
        }
    }

    @Synchronized
    fun close() {
        if (!active) {
            return
        }
        active = false
        if (Looper.myLooper() == main.looper) {
            onClose()
        } else {
            main.post { onClose() }
        }
    }

    companion object {
        private const val MAX_CHARS = 262144
        private const val MAX_BYTES = 262144
        // 16 个业务请求之外保留取消控制消息空间；Dart 执行槽仍严格限制为 16。
        private const val MAX_QUEUED = 32
        private const val TIMEOUT_MS = 10000L
    }
}
