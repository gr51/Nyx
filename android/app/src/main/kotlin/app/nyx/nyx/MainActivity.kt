// 承载 Flutter 主界面，注册独立平台能力并通知 Android 启动画面退出完成。
package app.nyx.nyx

import android.os.Build
import android.os.Bundle
import android.content.Context
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class MainActivity : FlutterActivity() {
    private val splashExitWaiters = mutableListOf<MethodChannel.Result>()
    private var splashExitComplete = Build.VERSION.SDK_INT < Build.VERSION_CODES.S
    private var splashChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { provider ->
                // Flutter holds the same opaque, static portrait underneath.
                // Do not cross-fade two differently masked or moving images.
                provider.remove()
                completeSplashExit()
            }
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(app.nyx.nyx.documents.LocalDocumentSavePlugin::class.java)) {
            flutterEngine.plugins.add(app.nyx.nyx.documents.LocalDocumentSavePlugin())
        }
        if (!flutterEngine.plugins.has(ActivityPlatformViews::class.java)) {
            flutterEngine.plugins.add(ActivityPlatformViews())
        }
        // Kernel 自行监听 Activity；卡片和插件工厂由上面的生命周期插件托管。
        app.nyx.nyx.kernel.KernelHostFactory.registerWith(flutterEngine)
        splashChannel?.setMethodCallHandler(null)
        splashChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method != WAIT_FOR_EXIT) {
                    result.notImplemented()
                } else if (splashExitComplete) {
                    result.success(null)
                } else {
                    splashExitWaiters.add(result)
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        splashChannel?.setMethodCallHandler(null)
        splashChannel = null
        // Activity 不再承载启动遮罩，完成旧等待者以释放其引擎回调。
        completeSplashExit()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun completeSplashExit() {
        splashExitComplete = true
        val waiters = splashExitWaiters.toList()
        splashExitWaiters.clear()
        waiters.forEach { it.success(null) }
    }

    private companion object {
        const val CHANNEL = "app.nyx/splash_handoff"
        const val WAIT_FOR_EXIT = "waitForExit"
    }
}

// 普通视图工厂也必须在缓存引擎失去 Activity 时销毁 WebView 和每视图通道。
private class ActivityPlatformViews : FlutterPlugin, ActivityAware {
    private val views = mutableSetOf<PlatformView>()
    private var attached = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        register(binding, app.nyx.nyx.plugins.LocalPluginViewFactory.TYPE,
            app.nyx.nyx.plugins.LocalPluginViewFactory(messenger))
        register(binding, app.nyx.nyx.compatibility.CompatibilitySurfaceFactory.TYPE,
            app.nyx.nyx.compatibility.CompatibilitySurfaceFactory(messenger))
    }

    private fun register(binding: FlutterPlugin.FlutterPluginBinding, type: String,
                         factory: PlatformViewFactory) {
        check(binding.platformViewRegistry.registerViewFactory(type,
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
                    check(attached) { "Platform view is unavailable" }
                    val view = factory.create(context, viewId, args)
                    val tracked = TrackedPlatformView(view) { views.remove(it) }
                    views.add(tracked)
                    return tracked
                }
            }))
    }

    private fun detach() {
        attached = false
        val previous = views.toList()
        views.clear()
        previous.forEach { it.dispose() }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) { attached = true }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }
    override fun onDetachedFromActivityForConfigChanges() = detach()
    override fun onDetachedFromActivity() = detach()
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = detach()
}

private class TrackedPlatformView(
    private var delegate: PlatformView?,
    private var onDisposed: ((PlatformView) -> Unit)?,
) : PlatformView {
    override fun getView(): View? = delegate?.view
    override fun onFlutterViewAttached(flutterView: View) { delegate?.onFlutterViewAttached(flutterView) }
    override fun onFlutterViewDetached() { delegate?.onFlutterViewDetached() }
    override fun onInputConnectionLocked() { delegate?.onInputConnectionLocked() }
    override fun onInputConnectionUnlocked() { delegate?.onInputConnectionUnlocked() }
    override fun dispose() {
        val previous = delegate ?: return
        delegate = null
        val callback = onDisposed
        onDisposed = null
        callback?.invoke(this)
        previous.dispose()
    }
}
