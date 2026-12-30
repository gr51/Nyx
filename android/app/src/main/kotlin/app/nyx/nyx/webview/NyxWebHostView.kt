// 统一持有真实 WebView，管理实例级主线程、Activity 生命周期与不可复用的 renderer 退出状态。
package app.nyx.nyx.webview

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.ContextWrapper
import android.content.MutableContextWrapper
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.webkit.WebView
import java.lang.ref.WeakReference
import java.util.WeakHashMap
import java.util.concurrent.atomic.AtomicBoolean

internal class NyxWebHostView private constructor(
    initialView: WebView,
    private var profileLease: NyxWebProfileLease? = null,
) {
    private val main = Handler(Looper.getMainLooper())
    private val closing = AtomicBoolean(false)
    private val workLock = Any()
    private var rendererNotified = false
    @Volatile private var current: WebView? = initialView
    private var active = true
    private var allowOffscreen = false
    private var resumed: Boolean? = null
    private var paused: Boolean? = null
    private var attached = initialView.isAttachedToWindow
    private var activity: WeakReference<Activity>? = null
    private var activityBound = false
    private var observer: ViewTreeObserver? = null
    @Volatile private var destruction: ViewDestruction? = null
    @Volatile private var legacyDestructionDelegated = false
    @Volatile var generation: Long = 1
        private set

    internal enum class DestructionState {
        NOT_STARTED,
        PENDING,
        DESTROYED,
        DESTROY_FAILED_RETAINED,
        PROFILE_RELEASE_FAILED_RETAINED,
        LEGACY_DELEGATED,
    }

    // view 关闭只表示拒绝新工作；底层销毁、失败保留和遗留回调接管分别记录。
    val destructionState: DestructionState
        get() = destruction?.state ?: if (legacyDestructionDelegated) {
            DestructionState.LEGACY_DELEGATED
        } else {
            DestructionState.NOT_STARTED
        }

    // 关闭请求立即使实例不可取得；后台排队的工作还需在主线程重新通过身份检查。
    val view: WebView? get() = if (closing.get()) null else current

    private val focus = ViewTreeObserver.OnWindowFocusChangeListener { refresh() }
    private val layout = ViewTreeObserver.OnGlobalLayoutListener { refresh() }
    private val attachment = object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(view: View) {
            if (closing.get()) return
            attached = true
            observeActivity()
            observeTree()
            refresh()
        }
        override fun onViewDetachedFromWindow(view: View) {
            attached = false
            refresh()
            // 暂时离屏仍属于原 Activity；继续接收暂停和销毁，重挂时不丢失前台状态。
            stopObservingTree()
        }
    }
    private val lifecycle = ActivityCallbacks(this)

    // Application 只持有弱引用代理；owner 已回收时代理会自行注销。
    private class ActivityCallbacks(owner: NyxWebHostView) : Application.ActivityLifecycleCallbacks {
        private val reference = WeakReference(owner)
        private var application: WeakReference<Application>? = null
        fun register(target: Application) {
            unregister()
            application = WeakReference(target)
            target.registerActivityLifecycleCallbacks(this)
        }
        fun unregister() {
            val target = application?.get()
            application = null
            target?.unregisterActivityLifecycleCallbacks(this)
        }
        private fun owner(): NyxWebHostView? = reference.get().also {
            if (it == null) unregister()
        }
        private fun update(target: Activity, resumed: Boolean) {
            owner()?.let {
                if (!it.closing.get() && target === it.activity?.get()) {
                    it.resumed = resumed
                    it.refresh()
                }
            }
        }
        override fun onActivityResumed(target: Activity) = update(target, true)
        override fun onActivityPaused(target: Activity) = update(target, false)
        override fun onActivityStopped(target: Activity) = update(target, false)
        override fun onActivityDestroyed(target: Activity) {
            owner()?.let { if (target === it.activity?.get()) it.dispose() }
        }
        override fun onActivityCreated(target: Activity, state: Bundle?) = Unit
        override fun onActivityStarted(target: Activity) = Unit
        override fun onActivitySaveInstanceState(target: Activity, state: Bundle) = Unit
    }

    private fun install() {
        val target = current ?: return
        target.addOnAttachStateChangeListener(attachment)
        // 创建后尚未 attach 的视图同样必须随所属 Activity 销毁。
        observeActivity()
        if (attached) observeTree()
        refresh()
    }

    private fun observeActivity() {
        if (closing.get() || activity?.get() != null) return
        val target = findActivity(current?.context) ?: return
        attachActivity(target)
    }

    fun attachActivity(target: Activity, isResumed: Boolean? = null) {
        requireMainThread()
        check(!closing.get()) { "WebView owner already closed" }
        check(!target.isFinishing && !target.isDestroyed) { "Activity unavailable" }
        if (activity?.get() === target) {
            if (isResumed != null) { resumed = isResumed; refresh() }
            return
        }
        check(!activityBound) { "Dispose WebView before changing Activity" }
        lifecycle.unregister()
        activity = WeakReference(target)
        activityBound = true
        resumed = isResumed
        lifecycle.register(target.application)
        refresh()
    }

    // ActivityAware 的普通解绑和配置变更解绑均终止旧视图，重绑时创建新实例。
    fun detachActivity() = dispose()

    private fun observeTree() {
        val next = current?.viewTreeObserver ?: return
        if (observer === next || !next.isAlive) return
        stopObservingTree()
        observer = next
        next.addOnWindowFocusChangeListener(focus)
        next.addOnGlobalLayoutListener(layout)
    }

    private fun stopObservingTree() {
        observer?.takeIf { it.isAlive }?.let {
            it.removeOnWindowFocusChangeListener(focus)
            it.removeOnGlobalLayoutListener(layout)
        }
        observer = null
    }

    private fun stopObserving() {
        stopObservingTree()
        lifecycle.unregister()
        activity = null
        resumed = null
    }

    private fun refresh() {
        requireMainThread()
        val target = view ?: return
        // 注册不能证明 Activity 已 resumed；首次前台状态由窗口焦点确认。
        val foreground = resumed ?: target.hasWindowFocus()
        val nextPaused = !active || !foreground || (!allowOffscreen &&
            (!attached || target.windowVisibility != View.VISIBLE || !target.isShown))
        if (paused == nextPaused) return
        paused = nextPaused
        if (nextPaused) target.onPause() else target.onResume()
    }

    // 仅受信任宿主为无可见正文的脚本面启用；Activity 暂停和 active 撤销仍立即生效。
    fun setOffscreenExecutionAllowed(allowed: Boolean) {
        requireMainThread()
        if (closing.get()) return
        allowOffscreen = allowed
        if (allowed && resumed == null) resumed = activity?.get()?.window?.decorView?.hasWindowFocus() == true
        refresh()
    }

    fun setActive(active: Boolean) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            if (closing.get()) return
            this.active = active
            refresh()
        } else {
            postToView {
                this.active = active
                refresh()
            }
        }
    }

    // 同步操作必须在主线程执行；create 已绑定 Profile，configure 安装桥/资产策略后再首次 load。
    fun withView(action: (WebView) -> Unit): Boolean {
        requireMainThread()
        val target = view ?: return false
        action(target)
        return true
    }

    // true 仅表示已入队；关闭与入队互斥，执行前再检查终态，关闭时撤回尚未执行的任务。
    fun postToView(action: (WebView) -> Unit): Boolean {
        synchronized(workLock) {
            if (closing.get()) return false
            return main.post { if (!closing.get()) current?.let(action) }
        }
    }

    // 返回表示 owner 已封闭；底层销毁可能正在有界重试，完成结果读取 destructionState。
    fun dispose() {
        synchronized(workLock) {
            if (!closing.compareAndSet(false, true)) return
        }
        dispatch { release(rendererGone = false) }
    }

    // 内核关闭确认等待底层销毁和租约释放；监听终态不依赖业务 Handler 的存活。
    fun disposeAndWait(onComplete: (DestructionState) -> Unit) {
        requireMainThread()
        dispose()
        val pending = destruction
        if (pending != null) pending.whenComplete(onComplete)
        else onComplete(destructionState)
    }

    // 先关闭 owner 并撤回任务，再由原业务回调撤权；不在此处重建或重放旧文档。
    internal fun rendererGone(onGone: () -> Unit) {
        requireMainThread()
        synchronized(workLock) {
            if (rendererNotified || current == null) return
            rendererNotified = true
            // 后台 dispose 已封闭但尚未释放时，renderer 退出优先，不能再 stopLoading/onPause。
            closing.set(true)
        }
        val target = current
        release(
            rendererGone = true,
            beforeDestroy = onGone,
            legacyOwnsDestroy = target != null && target !is OwnedWebView,
        )
    }

    private fun release(
        rendererGone: Boolean,
        beforeDestroy: (() -> Unit)? = null,
        legacyOwnsDestroy: Boolean = false,
    ) {
        requireMainThread()
        closing.set(true)
        main.removeCallbacksAndMessages(null)
        val target = current
        current = null
        if (target != null) generation += 1
        if (target == null) {
            stopObserving()
            return
        }
        synchronized(owners) {
            terminalViews[target] = true
            owners[target] = WeakReference(this)
        }
        legacyDestructionDelegated = legacyOwnsDestroy
        val pendingDestruction = if (legacyOwnsDestroy) null else {
            ViewDestruction(target, profileLease, profileBound = profileLease != null).also {
                destruction = it
                profileLease = null
            }
        }
        try {
            target.removeOnAttachStateChangeListener(attachment)
            stopObserving()
            if (!legacyOwnsDestroy) (target.parent as? ViewGroup)?.removeView(target)
            if (!rendererGone && !legacyOwnsDestroy) {
                runCatching { target.stopLoading() }
                runCatching { target.onPause() }
            }
        } finally {
            try {
                beforeDestroy?.invoke()
            } finally {
                pendingDestruction?.start()
            }
        }
    }

    // 重试只执行底层 destroy；撤权、卸载监听、暂停和业务回调均已在 release 中执行一次。
    private class ViewDestruction(
        private var target: WebView?,
        private var lease: NyxWebProfileLease?,
        private val profileBound: Boolean,
    ) : Runnable {
        // 独立 Handler 不受 owner 撤回普通工作影响；所有尝试仍在 Android 主线程。
        private val handler = Handler(Looper.getMainLooper())
        private var attempts = 0
        @Volatile var state = DestructionState.PENDING
            private set
        private val listeners = mutableListOf<(DestructionState) -> Unit>()

        fun whenComplete(listener: (DestructionState) -> Unit) {
            requireMainThread()
            if (state == DestructionState.PENDING) listeners.add(listener)
            else listener(state)
        }

        private fun finish(result: DestructionState) {
            state = result
            val pending = listeners.toList()
            listeners.clear()
            pending.forEach { listener -> runCatching { listener(result) } }
        }

        fun start() {
            requireMainThread()
            if (attempts != 0 || state != DestructionState.PENDING) return
            // 即便重试无法入队或次数耗尽，也强持有视图和租约，保留仍在使用的 Profile 引用。
            retainedDestructions.add(this)
            run()
        }

        override fun run() {
            requireMainThread()
            if (state != DestructionState.PENDING) return
            val view = target ?: return
            attempts += 1
            val failure = try {
                if (view is OwnedWebView) {
                    check(view.destroyUnderlying()) { "WebView destruction already in progress" }
                } else {
                    view.destroy()
                }
                null
            } catch (failure: Exception) {
                failure
            }
            if (failure != null) {
                if (attempts < MAX_DESTROY_ATTEMPTS && handler.postDelayed(this, DESTROY_RETRY_DELAY_MS)) return
                Log.e("NyxWebHostView", "WebView destroy failed after $attempts attempts; retaining view and profile lease")
                finish(DestructionState.DESTROY_FAILED_RETAINED)
                return
            }

            // destroy 成功后不再触碰视图 API，也不因 Profile 删除失败再次 destroy。
            try {
                val released = if (profileBound) {
                    lease?.releaseAfterViewDestroyed(view) ?: true
                } else {
                    lease?.releaseUnbound() ?: true
                }
                if (!released) {
                    // Chromium destroy() 刚返回时 Profile 句柄可能延迟释放，NyxWebProfileLease 已安排退避重试。
                    Log.w("NyxWebHostView", "WebView destroyed; profile deletion deferred for retry")
                    // WebView 底层已销毁，立即断开对 WebView 的强引用，避免泄漏整个视图树和原生纹理。
                    target = null
                    retainedDestructions.remove(this)
                    finish(DestructionState.PROFILE_RELEASE_FAILED_RETAINED)
                    return
                }
            } catch (_: Throwable) {
                Log.e("NyxWebHostView", "WebView destroyed but profile lease release failed; retaining lease")
                target = null
                retainedDestructions.remove(this)
                finish(DestructionState.PROFILE_RELEASE_FAILED_RETAINED)
                return
            }
            lease = null
            target = null
            retainedDestructions.remove(this)
            finish(DestructionState.DESTROYED)
        }
    }

    private fun dispatch(action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) action()
        else check(main.post(action)) { "WebView main thread unavailable" }
    }

    // override 只进入 owner；底层销毁独立调用 super，既不递归也不重复触碰已死 renderer。
    private class OwnedWebView(context: Context) : WebView(context) {
        var owner: NyxWebHostView? = null
        private var destructionStarted = false
        private var destroyed = false
        override fun destroy() {
            val host = owner
            if (host != null) host.dispose() else { destroyUnderlying() }
        }
        fun destroyUnderlying(): Boolean {
            requireMainThread()
            if (destroyed) return true
            if (destructionStarted) return false
            destructionStarted = true
            try {
                super.destroy()
                destroyed = true
                return true
            } finally {
                // 底层抛错仍允许调度器再次尝试；成功后保持不可重复销毁。
                destructionStarted = false
            }
        }
    }

    companion object {
        private const val MAX_DESTROY_ATTEMPTS = 3
        private const val DESTROY_RETRY_DELAY_MS = 100L
        // 主线程维护；销毁失败的活视图不能随弱登记表回收后丢失 Profile 占用。
        private val retainedDestructions = mutableSetOf<ViewDestruction>()
        // 弱键和弱值防止遗留工厂直接 destroy 后，被共享登记表继续保留视图或 Activity。
        private val owners = WeakHashMap<WebView, WeakReference<NyxWebHostView>>()
        private val terminalViews = WeakHashMap<WebView, Boolean>()
        // 1 实例空闲预热池：应用空闲时提前拉起 Chromium WebView，消除首开与切卡时的冷启动卡顿。
        private var warmWebView: OwnedWebView? = null
        private var warmScheduled = false
        private var warmAppContext: Context? = null

        fun warmUp(appContext: Context) {
            val app = appContext.applicationContext
            warmAppContext = app
            if (Looper.myLooper() != Looper.getMainLooper()) {
                Handler(Looper.getMainLooper()).post { scheduleWarmUp() }
            } else {
                scheduleWarmUp()
            }
        }

        private fun scheduleWarmUp() {
            if (warmWebView != null || warmScheduled) return
            val app = warmAppContext ?: return
            warmScheduled = true
            Looper.myQueue().addIdleHandler {
                warmScheduled = false
                if (warmWebView == null) {
                    runCatching {
                        warmWebView = OwnedWebView(MutableContextWrapper(app))
                    }
                }
                false
            }
        }

        private fun obtainWebView(context: Context): OwnedWebView {
            warmAppContext = context.applicationContext
            val pooled = warmWebView
            if (pooled != null) {
                warmWebView = null
                (pooled.context as? MutableContextWrapper)?.baseContext = context
                scheduleWarmUp()
                return pooled
            }
            scheduleWarmUp()
            return OwnedWebView(MutableContextWrapper(context))
        }

        fun create(context: Context, configure: (WebView) -> Unit): NyxWebHostView =
            create(context, profileLease = null, configure = configure)

        // 租约所有权随调用转移；Profile 绑定早于 owner 构造中的任何视图状态读取。
        fun create(
            context: Context,
            profileLease: NyxWebProfileLease?,
            configure: (WebView) -> Unit,
        ): NyxWebHostView {
            requireMainThread()
            val target = try {
                obtainWebView(context)
            } catch (failure: Throwable) {
                runCatching { profileLease?.releaseUnbound() }
                throw failure
            }
            var owner: NyxWebHostView? = null
            var profileBound = false
            try {
                if (profileLease != null) {
                    check(profileLease.bindBeforeLoad(target)) { "WebView profile binding failed" }
                    profileBound = true
                }
                val created = NyxWebHostView(target, profileLease)
                owner = created
                target.owner = created
                owners[target] = WeakReference(created)
                created.install()
                NyxWebViewCore.applyLockedSettings(target)
                // 此回调安装 WebMessage 和各业务策略；本类绝不自动 load。
                configure(target)
                check(created.view === target) { "WebView closed during configuration" }
                return created
            } catch (failure: Throwable) {
                runCatching {
                    val failedOwner = owner
                    if (failedOwner != null) {
                        failedOwner.dispose()
                    } else {
                        terminalViews[target] = true
                        // owner 构造前的绑定/初始化失败也使用同一销毁重试与租约保留规则。
                        ViewDestruction(target, profileLease, profileBound).start()
                    }
                }
                throw failure
            }
        }

        // 仅主线程查询；关闭 owner 仍可返回以吸收迟到事件，可用性必须检查 owner.view。
        fun forView(view: WebView): NyxWebHostView? {
            requireMainThread()
            return synchronized(owners) { owners[view]?.get() }
        }

        // 未经 applyLockedSettings 的遗留视图也记录终态，重复 renderer 回调不重复撤权。
        internal fun handleRendererGone(view: WebView, onGone: () -> Unit) {
            requireMainThread()
            forView(view)?.let {
                it.rendererGone(onGone)
                return
            }
            if (terminalViews.containsKey(view)) return
            terminalViews[view] = true
            onGone()
        }

        internal fun adopt(view: WebView): NyxWebHostView {
            requireMainThread()
            synchronized(owners) {
                forView(view)?.let {
                    check(it.view === view) { "WebView owner already closed" }
                    return it
                }
                check(!terminalViews.containsKey(view)) { "Destroyed WebView cannot be adopted" }
                check(view !is OwnedWebView || view.owner == null) { "WebView owner already closed" }
                val owner = NyxWebHostView(view)
                owners[view] = WeakReference(owner)
                try {
                    owner.install()
                } catch (failure: Throwable) {
                    runCatching { owner.dispose() }
                    throw failure
                }
                return owner
            }
        }

        private fun findActivity(context: Context?): Activity? {
            var candidate = context
            val visited = mutableSetOf<Context>()
            while (candidate != null && visited.add(candidate)) {
                if (candidate is Activity) return candidate
                candidate = (candidate as? ContextWrapper)?.baseContext
            }
            return null
        }

        private fun requireMainThread() {
            check(Looper.myLooper() == Looper.getMainLooper()) { "WebView requires main thread" }
        }
    }
}
