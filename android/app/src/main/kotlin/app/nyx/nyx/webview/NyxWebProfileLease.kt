// 管理 AndroidX WebKit Profile 的加载前绑定与引用计数；临时 Profile 随视图删除，持久 Profile 只在显式清理时删除。
package app.nyx.nyx.webview

import android.os.Looper
import android.webkit.WebView
import androidx.webkit.Profile
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * 主线程使用的会话 Profile 租约，不持有 WebView 的销毁权。
 *
 * 工厂顺序：acquire → 创建 WebView → bindBeforeLoad → 安装 owner/设置/桥 → 首次加载。
 * 不支持 MULTI_PROFILE 或绑定失败时，必须拒绝依赖持久存储隔离的功能，不回落默认 Profile。
 *
 * 统一 owner 先撤销桥、任务和文档授权，再移除视图并执行底层 WebView.destroy；底层销毁
 * 成功返回后才调用 releaseAfterViewDestroyed。租约不会调用 destroy，避免重新进入 owner。
 */
internal class NyxWebProfileLease private constructor(
    private val profileName: String,
    private val persistent: Boolean = false,
) {
    private var boundView: WebView? = null
    private var released = false
    private var releaseResult = false

    /**
     * 新 WebView 的首个操作；早于 settings、owner 生命周期安装、脚本和导航。
     *
     * setProfile 本身按需创建 Profile。不要在此前或随后调用 getProfile/getOrCreateProfile：
     * ProfileStore 官方契约将显式加载到内存的 Profile 列为不可删除状态。
     * 返回 false 时当前租约已关闭，或仍绑定另一视图；调用方必须终止本次视图初始化。
     */
    fun bindBeforeLoad(view: WebView): Boolean {
        requireMainThread()
        if (released) return false
        boundView?.let { return it === view }
        if (!isSupported()) {
            releaseUnbound()
            return false
        }

        return try {
            WebViewCompat.setProfile(view, profileName)
            boundView = view
            true
        } catch (_: IllegalStateException) {
            releaseUnbound()
            false
        } catch (_: UnsupportedOperationException) {
            releaseUnbound()
            false
        }
    }

    /**
     * 仅供统一 owner 在底层 destroy 成功返回后调用；不再访问已销毁 WebView 的任何 API。
     *
     * 渲染进程退出、普通关闭、Activity 销毁均走同一收尾点。底层 destroy 失败时保留租约，
     * 不提前减少引用或删除仍可能被视图使用的 Profile。重复通知返回第一次释放结果。
     * 返回 false 表示定向删除因异常未完成；该名称会暂停复用，直到重试删除成功。
     */
    fun releaseAfterViewDestroyed(view: WebView): Boolean {
        requireMainThread()
        if (released) return releaseResult
        require(boundView === view) { "The WebView is not bound to this profile lease" }
        boundView = null
        return releaseReference()
    }

    /**
     * 创建 WebView 失败或尚未绑定时取消租约；已绑定的租约只能走 owner 的销毁后通知。
     */
    fun releaseUnbound(): Boolean {
        requireMainThread()
        if (released) return releaseResult
        check(boundView == null) { "Destroy the bound WebView before releasing its profile lease" }
        return releaseReference()
    }

    private fun releaseReference(): Boolean {
        // 先关闭本租约，重复/重入通知不会再次减少共享引用。
        released = true
        releaseResult = releaseProfile(profileName, persistent)
        return releaseResult
    }

    companion object {
        private const val MAX_PROFILE_NAME_LENGTH = 128
        private const val MAX_DELETE_RETRIES = 6
        private const val DELETE_RETRY_DELAY_MS = 150L
        private val main = android.os.Handler(Looper.getMainLooper())
        private val references = mutableMapOf<String, ProfileReference>()
        private val pendingDeletions = mutableMapOf<String, Int>()

        fun isSupported(): Boolean = runCatching {
            WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
        }.getOrDefault(false)

        /**
         * 同一会话的宿主复用相同 profileName；其他会话必须使用不同名称。
         *
         * 这里只探测 Store，不通过 getOrCreateProfile/getProfile 显式加载 Profile；实际创建
         * 交给 bindBeforeLoad 的 setProfile。能力不可用或上一次删除尚未成功时返回 null。
         */
        fun acquire(profileName: String): NyxWebProfileLease? {
            requireMainThread()
            requireValidProfileName(profileName)
            if (!isSupported()) return null

            val existing = references[profileName]
            if (existing != null && existing.count > 0) {
                check(!existing.persistent) { "WebView profile name is already used by a persistent lease" }
                existing.count += 1
                return NyxWebProfileLease(profileName)
            }
            // 零引用记录只表示删除失败，绝不把遗留持久状态静默交给下一轮会话。
            if (existing != null && !deleteUnusedProfile(profileName)) return null

            return try {
                ProfileStore.getInstance()
                references[profileName] = ProfileReference(count = 1)
                NyxWebProfileLease(profileName)
            } catch (_: UnsupportedOperationException) {
                null
            } catch (_: IllegalStateException) {
                null
            }
        }

        /**
         * 持久 Profile：同名租约共享引用计数；最后一个视图销毁后只归还租约，保留 localStorage 等用户数据。
         * 上一次显式删除失败留下的零引用记录必须先删除成功，才能重新签发。
         */
        fun acquirePersistent(profileName: String): NyxWebProfileLease? {
            requireMainThread()
            requireValidProfileName(profileName)
            if (!isSupported()) return null
            val existing = references[profileName]
            if (existing != null && existing.count > 0) {
                check(existing.persistent) { "WebView profile name is already used by a temporary lease" }
                existing.count += 1
                return NyxWebProfileLease(profileName, persistent = true)
            }
            if (existing != null && !deleteUnusedProfile(profileName)) return null
            return try {
                ProfileStore.getInstance()
                references[profileName] = ProfileReference(count = 1, persistent = true)
                NyxWebProfileLease(profileName, persistent = true)
            } catch (_: UnsupportedOperationException) {
                null
            } catch (_: IllegalStateException) {
                null
            }
        }

        /**
         * 删卡/删会话时显式删除持久 Profile。仍有视图持有租约时返回 false，调用方在视图关闭后重试；
         * 删除调用异常时保留零引用记录，阻止该名称复用直到重试成功。
         */
        fun deletePersistent(profileName: String): Boolean {
            requireMainThread()
            requireValidProfileName(profileName)
            if (!isSupported()) return false
            val existing = references[profileName]
            if (existing != null && existing.count > 0) return false
            references[profileName] = ProfileReference(count = 0, persistent = true)
            return deleteUnusedProfile(profileName)
        }

        private fun releaseProfile(profileName: String, persistent: Boolean): Boolean {
            requireMainThread()
            val reference = checkNotNull(references[profileName]) {
                "WebView profile reference is missing"
            }
            check(reference.count > 0) { "WebView profile reference count underflow" }
            reference.count -= 1
            if (reference.count > 0) return true
            if (persistent) {
                references.remove(profileName)
                return true
            }
            return deleteUnusedProfile(profileName)
        }

        private fun deleteUnusedProfile(profileName: String): Boolean {
            requireMainThread()
            check(references[profileName]?.count == 0) {
                "Cannot delete a WebView profile with active leases"
            }
            return try {
                // deleteProfile 返回 false 表示 Profile 不存在，已满足无遗留状态；
                // 仅删除调用异常时保留零引用记录，并延迟重试释放。
                ProfileStore.getInstance().deleteProfile(profileName)
                references.remove(profileName)
                pendingDeletions.remove(profileName)
                true
            } catch (_: UnsupportedOperationException) {
                false
            } catch (_: IllegalStateException) {
                // Chromium WebView.destroy() 刚返回时底层 AwContents/Profile 句柄可能尚未在原生层彻底摘除，
                // 延迟到后续主线程帧重试删除，避免临时 Profile 永久堆积在磁盘上。
                scheduleDeferredDelete(profileName)
                false
            }
        }

        private fun scheduleDeferredDelete(profileName: String) {
            val attempt = (pendingDeletions[profileName] ?: 0) + 1
            if (attempt > MAX_DELETE_RETRIES) return
            pendingDeletions[profileName] = attempt
            main.postDelayed({
                val ref = references[profileName]
                if (ref == null || ref.count > 0) {
                    pendingDeletions.remove(profileName)
                    return@postDelayed
                }
                deleteUnusedProfile(profileName)
            }, DELETE_RETRY_DELAY_MS * attempt)
        }

        /**
         * 清理历史遗留的临时插件 Profile（`nyx-plugin-*`），在无活跃租约时安全删除。
         */
        fun sweepOrphanedPluginProfiles() {
            requireMainThread()
            if (!isSupported()) return
            runCatching {
                val store = ProfileStore.getInstance()
                val names = store.allProfileNames
                for (name in names) {
                    if (!name.startsWith("nyx-plugin-")) continue
                    if (references.containsKey(name)) continue
                    runCatching { store.deleteProfile(name) }
                }
            }
        }

        private fun requireMainThread() {
            check(Looper.myLooper() === Looper.getMainLooper()) {
                "WebView profile leases require the Android main thread"
            }
        }

        private fun requireValidProfileName(profileName: String) {
            require(profileName != Profile.DEFAULT_PROFILE_NAME) {
                "The default WebView profile cannot provide session isolation"
            }
            require(profileName.isNotEmpty() && profileName.length <= MAX_PROFILE_NAME_LENGTH) {
                "WebView profile name must contain 1..$MAX_PROFILE_NAME_LENGTH characters"
            }
            require(profileName.all { it.isLetterOrDigit() || it == '_' || it == '-' || it == '.' }) {
                "WebView profile name contains unsupported characters"
            }
        }

        private data class ProfileReference(var count: Int, val persistent: Boolean = false)
    }
}
