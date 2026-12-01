// 由卡片与会话标识派生稳定、字符安全的持久 WebView Profile 名，并提供删卡/删会话时的显式清理入口。
package app.nyx.nyx.compatibility

import app.nyx.nyx.webview.NyxWebProfileLease
import java.security.MessageDigest

internal object CompatibilityProfiles {
    private const val PREFIX = "nyx-card-"

    /**
     * 名称只含小写十六进制摘要，长度固定 73，不泄漏原始标识也不受最长会话 ID 影响。
     * cardId 为空时只按会话派生；同一会话始终绑定同一张卡，名称在重开后保持不变。
     */
    fun name(cardId: String?, sessionId: String): String {
        rejectUnless(CompatibilityResources.identifier.matches(sessionId))
        if (cardId != null) rejectUnless(cardId.isNotEmpty() && cardId.length <= 256)
        val source = "nyx-card-profile:v1:${cardId ?: ""}:$sessionId"
        val digest = MessageDigest.getInstance("SHA-256").digest(source.toByteArray(Charsets.UTF_8))
        return PREFIX + digest.joinToString("") { "%02x".format(it) }
    }

    /**
     * 删卡或删会话后调用，主线程执行。视图仍持有租约时返回 false，调用方应在视图关闭后重试。
     */
    fun delete(cardId: String?, sessionId: String): Boolean =
        NyxWebProfileLease.deletePersistent(name(cardId, sessionId))
}
