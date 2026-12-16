// 跟踪 WebView 与所属 Activity 的系统交互，结果返回且窗口重新获焦点后才解除文档保留状态。
package app.nyx.nyx.webview

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.ContextWrapper
import android.os.Bundle
import android.os.Looper
import android.view.ViewTreeObserver
import android.webkit.WebView

internal object NyxWebSystemUi {
    private val activities = mutableMapOf<Activity, ActivityState>()
    private val observers = mutableMapOf<WebView, Observers>()

    fun observe(view: WebView, observer: (Boolean) -> Unit): () -> Unit {
        requireMainThread()
        val watched = observers.getOrPut(view) { Observers(isPending(view)) }
        watched.callbacks.add(observer)
        observer(isPending(view))
        return {
            requireMainThread()
            watched.callbacks.remove(observer)
            if (watched.callbacks.isEmpty() && observers[view] === watched) observers.remove(view)
        }
    }

    fun isPending(view: WebView): Boolean {
        val activity = nyxWebActivity(view.context)
        return activities.values.any { state ->
            state.requests.values.any { it.view === view || (it.view == null && state.activity === activity) }
        }
    }

    fun isPending(activity: Activity): Boolean = activities[activity]?.requests?.isNotEmpty() == true

    // 外部文档保存按 Activity 保护所属 WebView；返回值只结束本次交互。
    fun begin(activity: Activity): () -> Unit = begin(activity, null, {}) ?: {}

    // 必须先登记再打开窗口；销毁作用域时通过 onCancelled 结束尚未交付的原生回调。
    fun begin(view: WebView, onCancelled: () -> Unit): (() -> Unit)? =
        nyxWebActivity(view.context)?.let { begin(it, view, onCancelled) }

    fun cancel(view: WebView) {
        requireMainThread()
        activities.values.toList().forEach { state ->
            val removed = state.requests.filterValues { it.view === view }
            removed.keys.forEach(state.requests::remove)
            state.detachIfEmpty()
            removed.values.forEach { runCatching(it.onCancelled) }
        }
        publish()
    }

    private fun begin(activity: Activity, view: WebView?, onCancelled: () -> Unit): (() -> Unit)? {
        requireMainThread()
        if (activity.isFinishing || activity.isDestroyed) return null
        val state = activities.getOrPut(activity) { ActivityState(activity) }
        val token = Any()
        state.requests[token] = Request(view, onCancelled)
        state.attach()
        publish()
        return {
            requireMainThread()
            state.requests[token]?.let {
                it.completed = true
                state.releaseCompletedWhenFocused()
            }
        }
    }

    private fun publish() {
        observers.toList().forEach { (view, watched) ->
            if (observers[view] !== watched) return@forEach
            val active = isPending(view)
            if (watched.last != active) {
                watched.last = active
                watched.callbacks.toList().forEach { callback -> runCatching { callback(active) } }
            }
        }
    }

    private class Observers(var last: Boolean) {
        val callbacks = mutableSetOf<(Boolean) -> Unit>()
    }

    private class Request(val view: WebView?, val onCancelled: () -> Unit) {
        var completed = false
    }

    private class ActivityState(val activity: Activity) : Application.ActivityLifecycleCallbacks {
        val requests = mutableMapOf<Any, Request>()
        private var attached = false
        private var paused = false
        private var tree: ViewTreeObserver? = null
        private val focus = ViewTreeObserver.OnWindowFocusChangeListener { focused ->
            if (focused) releaseCompletedWhenFocused()
        }

        fun attach() {
            if (attached) return
            attached = true
            activity.application.registerActivityLifecycleCallbacks(this)
            tree = activity.window.decorView.viewTreeObserver.also {
                it.addOnWindowFocusChangeListener(focus)
            }
        }

        fun detachIfEmpty() {
            if (requests.isNotEmpty()) return
            tree?.takeIf { it.isAlive }?.removeOnWindowFocusChangeListener(focus)
            tree = null
            if (attached) activity.application.unregisterActivityLifecycleCallbacks(this)
            attached = false
            if (activities[activity] === this) activities.remove(activity)
        }

        fun releaseCompletedWhenFocused() {
            if (paused || activity.isFinishing || activity.isDestroyed ||
                !activity.window.decorView.hasWindowFocus()) return
            val completed = requests.filterValues { it.completed }.keys
            completed.forEach(requests::remove)
            detachIfEmpty()
            publish()
        }

        override fun onActivityResumed(target: Activity) {
            if (target !== activity) return
            paused = false
            releaseCompletedWhenFocused()
        }

        override fun onActivityPaused(target: Activity) {
            if (target === activity) paused = true
        }

        override fun onActivityStopped(target: Activity) {
            if (target === activity) paused = true
        }

        override fun onActivityDestroyed(target: Activity) {
            if (target !== activity) return
            val cancelled = requests.values.toList()
            requests.clear()
            detachIfEmpty()
            cancelled.forEach { runCatching(it.onCancelled) }
            publish()
        }

        override fun onActivityCreated(target: Activity, state: Bundle?) = Unit
        override fun onActivityStarted(target: Activity) = Unit
        override fun onActivitySaveInstanceState(target: Activity, state: Bundle) = Unit
    }

    private fun requireMainThread() {
        check(Looper.myLooper() == Looper.getMainLooper()) { "WebView system UI requires main thread" }
    }
}

// Flutter 平台视图可能包裹 MutableContextWrapper，窗口能力必须使用其真实 Activity。
internal fun nyxWebActivity(context: Context?): Activity? {
    var candidate = context
    val visited = mutableSetOf<Context>()
    while (candidate != null && visited.add(candidate)) {
        if (candidate is Activity) return candidate
        candidate = (candidate as? ContextWrapper)?.baseContext
    }
    return null
}
