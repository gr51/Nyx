// 保存原生签发的请求租约；不依赖 WebView，不接受脚本提供的授权身份。
package app.nyx.nyx.compatibility

import java.security.SecureRandom
import java.util.WeakHashMap

internal class CompatibilityScriptRequestLeases(private val capacity: Int = 16) {
    class Lease internal constructor(
        val requestId: Long,
        val requestLeaseId: String,
        val documentLeaseId: String,
        val clientRequestId: Long,
        val frameId: String,
        val documentUrl: String,
        val revision: Long,
        val token: Any,
    ) {
        var dispatched = false
            internal set
    }

    private val random = SecureRandom()
    private val documents = WeakHashMap<Any, String>()
    private val highWater = WeakHashMap<Any, Long>()
    private val active = linkedMapOf<Long, Lease>()
    private var sequence = 0L
    val size: Int get() = active.size

    private fun nonce(): String {
        val bytes = ByteArray(24)
        random.nextBytes(bytes)
        return bytes.joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
    }

    fun issue(clientRequestId: Long, frameId: String, documentUrl: String, revision: Long, token: Any): Lease? {
        if (active.size >= capacity || sequence >= 9007199254740991L ||
            clientRequestId < 1 || clientRequestId > 9007199254740991L ||
            clientRequestId <= (highWater[token] ?: 0L)) return null
        highWater[token] = clientRequestId
        val documentLeaseId = documents.getOrPut(token) { nonce() }
        val lease = Lease(++sequence, nonce(), documentLeaseId, clientRequestId, frameId, documentUrl, revision, token)
        active[lease.requestId] = lease
        return lease
    }

    fun get(requestId: Long): Lease? = active[requestId]
    fun take(requestId: Long): Lease? = active.remove(requestId)
    fun snapshot(): List<Lease> = active.values.toList()

    fun findClient(clientRequestId: Long, frameId: String, documentUrl: String, revision: Long, token: Any): Lease? =
        active.values.firstOrNull {
            it.clientRequestId == clientRequestId && it.frameId == frameId && it.documentUrl == documentUrl &&
                it.revision == revision && it.token === token
        }
}
