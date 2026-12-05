// 以精确虚拟源和安全相对路径限制插件资产请求，撤销后拒绝全部资源。
package app.nyx.nyx.plugins

import java.net.URI
import java.util.concurrent.atomic.AtomicBoolean

internal class PluginAssetPolicy(private val host: String) {
    val origin = "https://$host"
    val page = "$origin/panel"
    private val active = AtomicBoolean(true)
    private val served = AtomicBoolean()
    private val started = AtomicBoolean()

    fun revoke() { active.set(false) }
    fun isReady() = resourceAllowed() && started.get()
    fun resourceAllowed() = active.get() && served.get()
    fun start(url: String) = active.get() && url == page && started.compareAndSet(false, true)

    fun asset(url: String, method: String, mainFrame: Boolean, hasCookie: Boolean): String? {
        if (!active.get() || method != "GET" || hasCookie || url.length > 512) return null
        val uri = try { URI(url) } catch (_: Exception) { return null }
        if (uri.scheme != "https" || uri.rawAuthority != host || uri.host != host ||
            uri.rawUserInfo != null || uri.port != -1 || uri.rawQuery != null || uri.rawFragment != null) return null
        if (mainFrame) {
            return if (url == page && served.compareAndSet(false, true)) "panel" else null
        }
        if (!served.get()) return null
        val path = uri.rawPath?.takeIf { it.startsWith(ASSET_PREFIX) }?.removePrefix(ASSET_PREFIX) ?: return null
        if (path == "boot.js") return path
        if (path == HOST_SDK) return path
        val name = path.takeIf { it.startsWith("pkg/") }?.removePrefix("pkg/") ?: return null
        return if (validPath(name)) "pkg/$name" else null
    }

    companion object {
        const val ASSET_PREFIX = "/nyx-assets/"
        const val HOST_SDK = "host/nyx-sdk.js"
        const val MAX_FILE_BYTES = 4 * 1024 * 1024
        // 与共享资源路由的单段 240 字符上限一致，避免包校验通过但入口无法分发。
        private val path = Regex("[A-Za-z0-9_-][A-Za-z0-9_.-]{0,239}(/[A-Za-z0-9_-][A-Za-z0-9_.-]{0,239})*")
        fun validPath(name: String) = name.length in 1..256 && path.matches(name)
    }
}
