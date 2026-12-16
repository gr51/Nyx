// 按引擎与 Activity 管理插件执行实例和独占通道，surface 只借用实例而不拥有文档。
package app.nyx.nyx.plugins

import android.app.Activity
import android.os.Looper
import app.nyx.nyx.webview.NyxPluginRuntimeManagerApi
import app.nyx.nyx.webview.WebHostPigeonError
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import java.util.WeakHashMap

class LocalPluginRuntimeManager : FlutterPlugin, ActivityAware, NyxPluginRuntimeManagerApi {
    private var messenger: BinaryMessenger? = null
    private var activity: Activity? = null
    private val runtimes = mutableMapOf<String, LocalPluginRuntime>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        messenger = binding.binaryMessenger
        managers[binding.binaryMessenger] = this
        NyxPluginRuntimeManagerApi.setUp(binding.binaryMessenger, this)
    }

    override fun create(runtimeId: String) {
        requireMainThread()
        val target = activity
        val channel = messenger
        if (!runtimeId.matches(identity) || target == null || channel == null ||
            target.isFinishing || target.isDestroyed || runtimeId in runtimes) {
            throw WebHostPigeonError("runtime_unavailable", "Plugin execution is unavailable")
        }
        runtimes[runtimeId] = LocalPluginRuntime(target, channel, runtimeId)
    }

    override fun dispose(runtimeId: String) {
        requireMainThread()
        runtimes.remove(runtimeId)?.dispose()
    }

    private fun detach() {
        requireMainThread()
        activity = null
        val previous = runtimes.values.toList()
        runtimes.clear()
        previous.forEach { it.dispose(notifyDart = true) }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = detach()
    override fun onDetachedFromActivity() = detach()

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detach()
        NyxPluginRuntimeManagerApi.setUp(binding.binaryMessenger, null)
        managers.remove(binding.binaryMessenger)
        messenger = null
    }

    companion object {
        private val identity = Regex("[A-Za-z0-9_-]{1,128}")
        private val managers = WeakHashMap<BinaryMessenger, LocalPluginRuntimeManager>()

        internal fun resolve(messenger: BinaryMessenger, runtimeId: String): LocalPluginRuntime {
            requireMainThread()
            return managers[messenger]?.runtimes?.get(runtimeId)
                ?: throw WebHostPigeonError("runtime_unavailable", "Plugin execution is unavailable")
        }

        private fun requireMainThread() {
            check(Looper.myLooper() == Looper.getMainLooper()) { "Plugin execution requires main thread" }
        }
    }
}
