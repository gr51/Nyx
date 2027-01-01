// 承载 Flutter 主界面，注册独立平台能力并通知 Android 启动画面退出完成。
package app.nyx.nyx

import android.content.Context
import android.net.ConnectivityManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.webkit.WebView
import androidx.core.view.WindowCompat
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicBoolean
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
    private var proxyChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        installNativeCrashHandler(applicationContext)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { provider ->
                // Flutter holds the same opaque, static portrait underneath.
                // Do not cross-fade two differently masked or moving images.
                provider.remove()
                completeSplashExit()
            }
        }
        super.onCreate(savedInstanceState)
        app.nyx.nyx.sandbox.SandboxResources.initAssetManager(applicationContext.assets)
        app.nyx.nyx.sandbox.sweepOrphanedInitialDataFiles(applicationContext.cacheDir)
        app.nyx.nyx.webview.NyxWebAssetRouter.initDiskCache(applicationContext.cacheDir)
        app.nyx.nyx.webview.NyxWebProfileLease.sweepOrphanedPluginProfiles()
        app.nyx.nyx.webview.NyxWebHostView.warmUp(applicationContext)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(app.nyx.nyx.documents.LocalDocumentSavePlugin::class.java)) {
            flutterEngine.plugins.add(app.nyx.nyx.documents.LocalDocumentSavePlugin())
        }
        if (!flutterEngine.plugins.has(app.nyx.nyx.webview.NyxWebFilePicker::class.java)) {
            flutterEngine.plugins.add(app.nyx.nyx.webview.NyxWebFilePicker())
        }
        if (!flutterEngine.plugins.has(app.nyx.nyx.plugins.LocalPluginRuntimeManager::class.java)) {
            flutterEngine.plugins.add(app.nyx.nyx.plugins.LocalPluginRuntimeManager())
        }
        if (!flutterEngine.plugins.has(ActivityPlatformViews::class.java)) {
            flutterEngine.plugins.add(ActivityPlatformViews())
        }
        if (!flutterEngine.plugins.has(app.nyx.nyx.AppUpdateInstaller::class.java)) {
            flutterEngine.plugins.add(app.nyx.nyx.AppUpdateInstaller())
        }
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
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PROXY_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == GET_HTTP_PROXY) {
                    result.success(readSystemHttpProxy())
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    private fun readSystemHttpProxy(): String? {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val linkProxy = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            runCatching { cm?.getLinkProperties(cm.activeNetwork)?.httpProxy }.getOrNull()
        } else {
            null
        }
        @Suppress("DEPRECATION")
        val info = linkProxy ?: runCatching { cm?.defaultProxy }.getOrNull()
        if (info != null && !info.host.isNullOrBlank() && info.port > 0) {
            return "${info.host}:${info.port}"
        }
        val globalProxy = runCatching {
            Settings.Global.getString(contentResolver, Settings.Global.HTTP_PROXY)
        }.getOrNull()?.trim()
        if (!globalProxy.isNullOrEmpty() && globalProxy != ":0") {
            return globalProxy
        }
        val host = System.getProperty("http.proxyHost")?.trim()
        val port = System.getProperty("http.proxyPort")?.trim()?.toIntOrNull()
        if (!host.isNullOrEmpty() && port != null && port > 0) {
            return "$host:$port"
        }
        return null
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        splashChannel?.setMethodCallHandler(null)
        splashChannel = null
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = null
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
        const val PROXY_CHANNEL = "app.nyx/network_proxy"
        const val GET_HTTP_PROXY = "getHttpProxy"
        const val MAX_CRASH_LOG_BYTES = 64 * 1024
        val crashHandlerInstalled = AtomicBoolean(false)

        fun installNativeCrashHandler(appContext: Context) {
            if (!crashHandlerInstalled.compareAndSet(false, true)) return
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                runCatching {
                    val dir = File(appContext.filesDir, "diagnostics")
                    if (!dir.exists()) dir.mkdirs()
                    val file = File(dir, "android-crash-v1.log")
                    val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                        timeZone = TimeZone.getTimeZone("UTC")
                    }
                    val trace = StringWriter().also { sw ->
                        throwable.printStackTrace(PrintWriter(sw))
                    }.toString()
                    val entry = "=== [${fmt.format(Date())}] AndroidUncaught (${thread.name}) ===\n$trace\n"
                    if (file.exists() && file.length() + entry.length > MAX_CRASH_LOG_BYTES) {
                        file.writeText(entry, Charsets.UTF_8)
                    } else {
                        file.appendText(entry, Charsets.UTF_8)
                    }
                }
                previous?.uncaughtException(thread, throwable)
            }
        }
    }
}

// 普通视图工厂也必须在缓存引擎失去 Activity 时销毁 WebView 和每视图通道。
private class ActivityPlatformViews : FlutterPlugin, ActivityAware {
    private val views = mutableSetOf<PlatformView>()
    private var attached = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        register(binding, app.nyx.nyx.sandbox.SandboxSurfaceFactory.TYPE,
            app.nyx.nyx.sandbox.SandboxSurfaceFactory(messenger))
        register(binding, app.nyx.nyx.plugins.SandboxHtmlViewFactory.TYPE,
            app.nyx.nyx.plugins.SandboxHtmlViewFactory(messenger))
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
