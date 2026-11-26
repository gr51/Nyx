// 为 Flutter 引擎注册独立内核视图，并随 Activity 及引擎解绑撤销运行与生命周期监听。
package app.nyx.nyx.kernel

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

internal class KernelHostFactory private constructor() :
    PlatformViewFactory(StandardMessageCodec.INSTANCE), FlutterPlugin, ActivityAware,
    Application.ActivityLifecycleCallbacks {
    private val hosts = mutableSetOf<KernelHostView>()
    private val gate = KernelActivityGate(false)
    private var messenger: BinaryMessenger? = null
    private var activity: Activity? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        check(binding.platformViewRegistry.registerViewFactory(TYPE, this))
        messenger = binding.binaryMessenger
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity()
        messenger = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        detachActivity()
        activity = binding.activity
        binding.activity.application.registerActivityLifecycleCallbacks(this)
        // 仅 resumed 回调开放启动门闩；注册或重绑本身不代表处于前台。
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = detachActivity()
    override fun onDetachedFromActivity() = detachActivity()

    private fun detachActivity() {
        gate.suspend()
        activity?.application?.unregisterActivityLifecycleCallbacks(this)
        activity = null
        hosts.toList().forEach { it.dispose() }
        hosts.clear()
    }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val owner = activity ?: throw KernelHostRejection("unavailable")
        val messages = messenger ?: throw KernelHostRejection("unavailable")
        val host = KernelHostView(owner, MethodChannel(messages, "$TYPE/$viewId"),
            isActive = { activity === owner && gate.isActive() }, onDisposed = { hosts.remove(it) })
        hosts.add(host)
        return host
    }

    override fun onActivityResumed(activity: Activity) {
        if (activity === this.activity) gate.resume()
    }
    override fun onActivityPaused(activity: Activity) {
        if (activity === this.activity) {
            gate.suspend()
            hosts.toList().forEach { it.suspend() }
        }
    }
    override fun onActivityStopped(activity: Activity) = onActivityPaused(activity)
    override fun onActivityDestroyed(activity: Activity) {
        if (activity === this.activity) detachActivity()
    }
    override fun onActivityCreated(activity: Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}

    companion object {
        const val TYPE = "app.nyx/kernel_host"
        val leases = KernelOwnerLeases()
        fun registerWith(engine: FlutterEngine) {
            if (!engine.plugins.has(KernelHostFactory::class.java)) {
                engine.plugins.add(KernelHostFactory())
            }
        }
    }
}
