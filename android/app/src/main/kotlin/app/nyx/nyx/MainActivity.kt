// 承载 Flutter 主界面，注册独立平台能力并通知 Android 启动画面退出完成。
package app.nyx.nyx

import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val splashExitWaiters = mutableListOf<MethodChannel.Result>()
    private var splashExitComplete = Build.VERSION.SDK_INT < Build.VERSION_CODES.S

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
        app.nyx.nyx.plugins.LocalPluginViewFactory.registerWith(flutterEngine)
        app.nyx.nyx.compatibility.CompatibilitySurfaceFactory.registerWith(flutterEngine)
        app.nyx.nyx.kernel.KernelHostFactory.registerWith(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != WAIT_FOR_EXIT) {
                    result.notImplemented()
                } else if (splashExitComplete) {
                    result.success(null)
                } else {
                    splashExitWaiters.add(result)
                }
            }
    }

    private fun completeSplashExit() {
        splashExitComplete = true
        splashExitWaiters.forEach { it.success(null) }
        splashExitWaiters.clear()
    }

    private companion object {
        const val CHANNEL = "app.nyx/splash_handoff"
        const val WAIT_FOR_EXIT = "waitForExit"
    }
}
