// 注册酒馆运行页的平台视图，并随 Activity 前后台及引擎解绑管理原生宿主。
package app.nyx.nyx.compatibility

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class StCompatWebViewFactory private constructor() :
    PlatformViewFactory(StandardMessageCodec.INSTANCE), FlutterPlugin, ActivityAware,
    Application.ActivityLifecycleCallbacks {
    private val hosts = mutableSetOf<StCompatWebViewHost>()
    private var messenger: BinaryMessenger? = null
    private var activity: Activity? = null
    private var resumed = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        check(binding.platformViewRegistry.registerViewFactory(TYPE, this))
        messenger = binding.binaryMessenger
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detach(); messenger = null
    }
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        detach()
        activity = binding.activity
        resumed = binding.activity.hasWindowFocus()
        binding.activity.application.registerActivityLifecycleCallbacks(this)
    }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = detach()
    override fun onDetachedFromActivity() = detach()
    private fun detach() {
        resumed = false
        activity?.application?.unregisterActivityLifecycleCallbacks(this)
        activity = null
        hosts.toList().forEach { it.dispose() }
        hosts.clear()
    }
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        checkNotNull(activity)
        return StCompatWebViewHost(context, MethodChannel(checkNotNull(messenger), "$TYPE/$viewId"),
            activityResumed = { resumed }, onDisposed = { hosts.remove(it) }).also { hosts.add(it) }
    }
    override fun onActivityResumed(activity: Activity) {
        if (activity !== this.activity) return
        resumed = true
        hosts.toList().forEach { it.updateLifecycle() }
    }
    override fun onActivityPaused(activity: Activity) {
        if (activity !== this.activity) return
        resumed = false
        hosts.toList().forEach { it.updateLifecycle() }
    }
    override fun onActivityStopped(activity: Activity) = onActivityPaused(activity)
    override fun onActivityDestroyed(activity: Activity) { if (activity === this.activity) detach() }
    override fun onActivityCreated(activity: Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}

    companion object {
        const val TYPE = "app.nyx/st_compat_webview"
        private val owners = mutableMapOf<String, StCompatWebViewHost>()
        fun claim(id: String, host: StCompatWebViewHost): Boolean {
            if (owners[id] != null && owners[id] !== host) return false
            owners[id] = host
            return true
        }
        fun release(id: String, host: StCompatWebViewHost) { if (owners[id] === host) owners.remove(id) }
        fun registerWith(engine: FlutterEngine) {
            if (!engine.plugins.has(StCompatWebViewFactory::class.java)) engine.plugins.add(StCompatWebViewFactory())
        }
    }
}
