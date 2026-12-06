// 仅挂载执行管理器拥有的插件 WebView，移除可见面时保持脚本与文档租约有效。
package app.nyx.nyx.plugins

import android.content.Context
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.platform.PlatformView

internal class LocalPluginView(
    context: Context,
    messenger: BinaryMessenger,
    args: Any?,
) : PlatformView {
    companion object {
        const val KIND = "plugin"
        fun matches(args: Any?) = (args as? Map<*, *>)?.get("kind") == KIND
    }

    private val frame = FrameLayout(context)
    private var runtime: LocalPluginRuntime? = LocalPluginRuntimeManager.resolve(
        messenger,
        (args as? Map<*, *>)?.get("runtimeId") as? String
            ?: error("Plugin runtime identity is required"),
    )

    init {
        checkNotNull(runtime).attachSurface(frame)
    }

    override fun getView() = frame

    override fun dispose() {
        runtime?.detachSurface(frame)
        runtime = null
    }
}
