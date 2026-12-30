// 为兼容卡片 WebView 提供可见性门禁、有界启动和代次隔离。
package app.nyx.nyx.sandbox

import android.content.Context
import android.os.SystemClock
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import java.util.concurrent.atomic.AtomicLong

internal class SandboxViewContainer(context: Context) : FrameLayout(context) {
    var lifecycleChanged: (() -> Unit)? = null
    private var attached = false
    private var lastActiveTouch: MotionEvent? = null
    @Volatile var visibleForRendering = false
        private set
    private var wasForegroundForScripts = false

    private fun clearPendingTouch() {
        val pending = lastActiveTouch ?: return
        lastActiveTouch = null
        val cancel = MotionEvent.obtain(pending)
        pending.recycle()
        cancel.action = MotionEvent.ACTION_CANCEL
        super.dispatchTouchEvent(cancel)
        cancel.recycle()
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val action = ev.actionMasked
        // Flutter PlatformView 手势竞争撤回或重建时，偶发漏发 ACTION_UP/CANCEL，
        // 导致 Chromium 残留一只未抬起的触点（后续点击出现 touches=2、不再合成 click）。
        // 在新 ACTION_DOWN 到达但上一序列未闭合时，使用上一序列原始事件（保持 downTime 与 pointerId 一致）补发 ACTION_CANCEL。
        if (action == MotionEvent.ACTION_DOWN && lastActiveTouch != null) {
            clearPendingTouch()
        }
        val handled = super.dispatchTouchEvent(ev)
        when (action) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_MOVE,
            MotionEvent.ACTION_POINTER_UP -> {
                lastActiveTouch?.recycle()
                lastActiveTouch = MotionEvent.obtain(ev)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                lastActiveTouch?.recycle()
                lastActiveTouch = null
            }
        }
        return handled
    }
    val foregroundForScripts: Boolean
        get() {
            // 纯后台面没有可见区域，前台资格仍须来自真实 Activity 窗口焦点。
            val activity = generateSequence(context) { (it as? android.content.ContextWrapper)?.baseContext }
                .firstOrNull { it is android.app.Activity } as? android.app.Activity
            return activity != null && !activity.isFinishing && !activity.isDestroyed &&
                activity.window.decorView.hasWindowFocus() && activity.window.decorView.windowVisibility == View.VISIBLE
        }

    private fun changed() {
        val foreground = foregroundForScripts
        val visible = attached && windowVisibility == View.VISIBLE && isShown
        if (visible == visibleForRendering && foreground == wasForegroundForScripts) return
        visibleForRendering = visible
        wasForegroundForScripts = foreground
        lifecycleChanged?.invoke()
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus); changed()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow(); attached = true; changed()
    }
    override fun onDetachedFromWindow() {
        // Android 在这个回调之后才清空 attachInfo，不能依赖此时的 isAttachedToWindow。
        lastActiveTouch?.recycle()
        lastActiveTouch = null
        attached = false; changed(); super.onDetachedFromWindow()
    }
    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        changed()
    }
    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        changed()
    }
}

// 仅限制调用方请求的启动；不安排计时重试、不创建隐藏 WebView。成功也不清空窗口，防止 ready/crash 循环。
internal class SandboxStartBudget(
    private val now: () -> Long,
    private val limit: Int = 3,
    private val windowMs: Long = 60_000,
    private val capacity: Int = 64,
) {
    private val starts = mutableMapOf<String, MutableList<Long>>()

    @Synchronized fun acquire(key: String): Boolean {
        val time = now()
        starts.values.forEach { times -> times.removeAll { time - it >= windowMs } }
        starts.entries.removeAll { it.value.isEmpty() }
        // 不驱逐仍受限的会话，避免轮换 key 绕过窗口。
        val times = starts[key] ?: if (starts.size < capacity) {
            mutableListOf<Long>().also { starts[key] = it }
        } else return false
        if (times.size >= limit) return false
        times.add(time)
        return true
    }
}

internal object SandboxNativeStarts {
    private val budget = SandboxStartBudget(SystemClock::elapsedRealtime, limit = 16)
    fun acquire(kind: SandboxHostKind, sessionId: String) = budget.acquire("${kind.name}:$sessionId")
}

internal enum class SandboxHostKind { CARD }
internal enum class SandboxLifecycleEvent {
    CREATED, START_ACCEPTED, LOAD_STARTED, READY, SUSPENDED,
    LOAD_FAILED, RENDERER_GONE, START_BLOCKED, DISPOSED,
}

// 只有固定枚举、进程内序号、数值/布尔字段；不记录会话、源、路径、JS 内容或异常文本。
internal class SandboxLifecycleDiagnostics(private val kind: SandboxHostKind) {
    private val mount = serial.incrementAndGet()
    fun record(event: SandboxLifecycleEvent, generation: Long, visible: Boolean,
               didCrash: Boolean? = null) {
        Log.i("NyxWebViewLifecycle", "kind=${kind.name} mount=$mount event=${event.name}" +
            " generation=$generation visible=$visible" +
            (didCrash?.let { " didCrash=$it" } ?: ""))
    }
    companion object { private val serial = AtomicLong() }
}

// 同一个平台视图 stop 后仍拒绝旧代次；新会话由调用方创建新的平台视图。
internal class SandboxGenerationFence {
    private var session: String? = null
    private var epoch = -1L
    private var generation = -1L
    fun allows(id: String, nextEpoch: Long, nextGeneration: Long): Boolean =
        session == null || (session == id &&
            (nextEpoch > epoch || (nextEpoch == epoch && nextGeneration > generation)))
    fun accept(id: String, nextEpoch: Long, nextGeneration: Long) {
        check(allows(id, nextEpoch, nextGeneration))
        session = id; epoch = nextEpoch; generation = nextGeneration
    }
}
