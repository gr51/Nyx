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
        val mount: Long,
        val token: Any,
    ) {
        var dispatched = false
            internal set
    }

    private val random = SecureRandom()
    private val documents = WeakHashMap<Any, String>()
    private val highWater = WeakHashMap<Any, Long>()
    private val mounts = WeakHashMap<Any, Long>()
    private val active = linkedMapOf<Long, Lease>()
    private var sequence = 0L
    val size: Int get() = active.size

    private fun nonce(): String {
        val bytes = ByteArray(24)
        random.nextBytes(bytes)
        return bytes.joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
    }

    fun bindMount(token: Any, mount: Long): Boolean {
        if (mount !in 1..9007199254740991L) return false
        val previous = mounts[token]
        if (previous != null && mount < previous) return false
        if (previous != mount) {
            mounts[token] = mount
            highWater.remove(token)
            documents.remove(token)
        }
        return true
    }

    fun isCurrentMount(token: Any, mount: Long): Boolean = mounts[token] == mount

    // 结算会先 take 再回调；这里只读当前文档身份，不依赖 active 是否仍保留该请求。
    fun isCurrent(lease: Lease): Boolean = isCurrentMount(lease.token, lease.mount) &&
        documents[lease.token] == lease.documentLeaseId

    fun issue(clientRequestId: Long, frameId: String, documentUrl: String, revision: Long,
              mount: Long, token: Any): Lease? {
        if (mounts[token] != mount || active.size >= capacity || sequence >= 9007199254740991L ||
            clientRequestId < 1 || clientRequestId > 9007199254740991L ||
            clientRequestId <= (highWater[token] ?: 0L)) return null
        highWater[token] = clientRequestId
        val documentLeaseId = documents.getOrPut(token) { nonce() }
        val lease = Lease(++sequence, nonce(), documentLeaseId, clientRequestId, frameId, documentUrl, revision, mount, token)
        active[lease.requestId] = lease
        return lease
    }

    fun get(requestId: Long): Lease? = active[requestId]
    fun take(requestId: Long): Lease? = active.remove(requestId)
    fun snapshot(): List<Lease> = active.values.toList()

    fun findClient(clientRequestId: Long, frameId: String, documentUrl: String, revision: Long,
                   mount: Long, token: Any): Lease? = active.values.firstOrNull {
        it.clientRequestId == clientRequestId && it.frameId == frameId && it.documentUrl == documentUrl &&
            it.revision == revision && it.mount == mount && it.token === token && isCurrent(it)
    }
}
