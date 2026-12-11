// 为 WebView 资源提供会话代际隔离、字节 LRU 与贯穿响应流生命周期的并发预算。
package app.nyx.nyx.webview

import java.io.ByteArrayInputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.util.LinkedHashMap
import java.util.WeakHashMap

internal class NyxWebResourceCache(
    private val totalByteLimit: Long = DEFAULT_TOTAL_BYTES,
    private val responseByteLimit: Int = DEFAULT_RESPONSE_BYTES,
    private val inFlightByteLimit: Long = DEFAULT_IN_FLIGHT_BYTES,
    private val inFlightRequestLimit: Int = DEFAULT_IN_FLIGHT_REQUESTS,
) {
    /** 已存在于消费者快照中的字节；新增联网解析器应返回 Source，避免先无界聚合正文。 */
    internal data class Entry(val mimeType: String, val bytes: ByteArray)

    /** resolver 在预算获准后打开流；缓存接管关闭，长度未知时仍只分配单响应上限。 */
    internal class Source(
        val mimeType: String,
        val input: InputStream,
        val contentLength: Long? = null,
    ) : Closeable {
        override fun close() = input.close()
    }

    /** 对象身份是实际缓存分区；同名 owner 重新挂载也不能复用前一代的私有正文。 */
    internal class Owner internal constructor(val key: String, internal val generation: Any) {
        @Volatile internal var revoked = false
    }

    internal class Resource(val mimeType: String, val input: InputStream)
    private data class Key(val owner: Owner, val path: String)
    private class Body(val mimeType: String, val bytes: ByteArray, val length: Int)
    private class Lease(val owner: Owner, var bytes: Long) {
        var response: ResponseStream? = null
        var released = false
    }

    private val entries = LinkedHashMap<Key, Body>(16, 0.75f, true)
    private val owners = WeakHashMap<Owner, Boolean>()
    private val leases = mutableSetOf<Lease>()
    private var generation: Any = Any()
    private var cachedBytes = 0L
    private var inFlightBytes = 0L

    init {
        require(totalByteLimit > 0 && responseByteLimit > 0 && inFlightByteLimit >= responseByteLimit)
        require(inFlightRequestLimit > 0)
    }

    @Synchronized fun newOwner(ownerKey: String): Owner {
        require(ownerKey.isNotBlank() && ownerKey.length <= MAX_OWNER_KEY_LENGTH && '\u0000' !in ownerKey)
        return Owner(ownerKey, generation).also { owners[it] = true }
    }

    /**
     * 预留预算后才调用 resolver；命中缓存也占响应租约，直到 EOF、close 或撤销。
     * 私有数组不向消费者暴露，命中不会再复制正文；LRU 和响应租约均按真实数组容量计费。
     */
    fun open(
        owner: Owner,
        path: String,
        allowRead: () -> Boolean,
        waitForBudgetMillis: Long = 0,
        resolver: () -> Source?,
    ): Resource? {
        require(path.isNotBlank() && path.length <= MAX_PATH_LENGTH)
        require(waitForBudgetMillis in 0..120_000)
        if (!permitted(allowRead)) return null
        val key = Key(owner, path)
        val (lease, cached) = reserve(owner, key, allowRead, waitForBudgetMillis) ?: return null
        var delivered = false
        try {
            if (!isActive(owner) || !permitted(allowRead)) return null
            if (cached != null) {
                synchronized(this) {
                    if (!active(owner)) return null
                    val resource = deliver(lease, cached, allowRead)
                    delivered = true
                    return resource
                }
            }
            val body = resolver()?.use { source ->
                if (!validMime(source.mimeType) || !isActive(owner) || !permitted(allowRead)) return null
                val length = source.contentLength
                if (length != null && (length < 0 || length > inFlightByteLimit)) return null
                if (length != null && length > lease.bytes) {
                    val extra = length - lease.bytes
                    if (!expandLease(owner, lease, extra, allowRead, waitForBudgetMillis)) return null
                }
                val bytes: ByteArray
                var count = 0
                if (length != null) {
                    bytes = ByteArray(length.toInt())
                    while (count < bytes.size) {
                        if (!isActive(owner) || !permitted(allowRead)) return null
                        val read = source.input.read(bytes, count, bytes.size - count)
                        if (read < 0) break
                        if (read == 0) {
                            val next = source.input.read()
                            if (next < 0) break
                            bytes[count++] = next.toByte()
                        } else count += read
                    }
                    // 同时拒绝伪造 Content-Length 与截断响应。
                    if (!isActive(owner) || !permitted(allowRead) || source.input.read() != -1 ||
                        count.toLong() != length) return null
                } else {
                    // 未知长度响应按块读取并合并为紧凑数组，避免固定分配 8MB 缓冲区浪费缓存与在途预算。
                    val chunks = mutableListOf<ByteArray>()
                    val chunkSizes = mutableListOf<Int>()
                    var nextChunkSize = 16 * 1024
                    while (count < responseByteLimit) {
                        if (!isActive(owner) || !permitted(allowRead)) return null
                        val remaining = responseByteLimit - count
                        val buf = ByteArray(minOf(nextChunkSize, remaining))
                        var filled = 0
                        var eof = false
                        while (filled < buf.size) {
                            if (!isActive(owner) || !permitted(allowRead)) return null
                            val read = source.input.read(buf, filled, buf.size - filled)
                            if (read < 0) {
                                eof = true
                                break
                            }
                            if (read == 0) {
                                val next = source.input.read()
                                if (next < 0) {
                                    eof = true
                                    break
                                }
                                buf[filled++] = next.toByte()
                            } else filled += read
                        }
                        if (filled > 0) {
                            chunks.add(buf)
                            chunkSizes.add(filled)
                            count += filled
                        }
                        if (eof) break
                        nextChunkSize = minOf(nextChunkSize * 2, 256 * 1024)
                    }
                    // 拒绝超过上限的未知长度流。
                    if (!isActive(owner) || !permitted(allowRead) || source.input.read() != -1) return null
                    bytes = if (chunks.size == 1 && chunkSizes[0] == chunks[0].size) {
                        chunks[0]
                    } else {
                        ByteArray(count).also { merged ->
                            var pos = 0
                            for (i in chunks.indices) {
                                System.arraycopy(chunks[i], 0, merged, pos, chunkSizes[i])
                                pos += chunkSizes[i]
                            }
                        }
                    }
                }
                Body(source.mimeType, bytes, count)
            } ?: return null
            if (!permitted(allowRead)) return null
            synchronized(this) {
                if (!active(owner)) return null
                // 并发同键装载只发布一份缓存；每个在途响应仍保留自己的已计费正文。
                if (entries[key] == null && body.bytes.size <= totalByteLimit) {
                    while (body.bytes.size > totalByteLimit - cachedBytes) {
                        val oldest = entries.entries.iterator()
                        if (!oldest.hasNext()) break
                        cachedBytes -= oldest.next().value.bytes.size
                        oldest.remove()
                    }
                    entries[key] = body
                    cachedBytes += body.bytes.size
                }
                val resource = deliver(lease, body, allowRead)
                delivered = true
                return resource
            }
        } catch (_: Exception) {
            return null
        } finally {
            if (!delivered) synchronized(this) { release(lease) }
        }
    }

    // 外链模块突发时等待已有响应归还预算，不把暂时繁忙误报为禁止访问；不增加内存上限。
    private fun reserve(
        owner: Owner,
        key: Key,
        allowRead: () -> Boolean,
        waitMillis: Long,
    ): Pair<Lease, Body?>? {
        val deadline = System.nanoTime() + waitMillis * 1_000_000
        while (permitted(allowRead)) {
            synchronized(this) {
                if (!active(owner)) return null
                val cached = entries[key]
                val bytes = cached?.bytes?.size?.toLong() ?: responseByteLimit.toLong()
                if (leases.size < inFlightRequestLimit && bytes <= inFlightByteLimit - inFlightBytes) {
                    val lease = Lease(owner, bytes)
                    leases.add(lease)
                    inFlightBytes += bytes
                    return lease to cached
                }
                val remaining = (deadline - System.nanoTime()) / 1_000_000
                if (waitMillis == 0L || remaining <= 0) return null
                try {
                    // wait 释放缓存锁；授权闭包只在锁外检查，避免和会话撤销形成锁反转。
                    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
                    (this as java.lang.Object).wait(minOf(remaining, 1000L))
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return null
                }
            }
        }
        return null
    }

    private fun expandLease(
        owner: Owner,
        lease: Lease,
        extraBytes: Long,
        allowRead: () -> Boolean,
        waitMillis: Long,
    ): Boolean {
        val deadline = System.nanoTime() + waitMillis * 1_000_000
        while (permitted(allowRead)) {
            synchronized(this) {
                if (!active(owner) || lease.released) return false
                if (extraBytes <= inFlightByteLimit - inFlightBytes) {
                    lease.bytes += extraBytes
                    inFlightBytes += extraBytes
                    return true
                }
                val remaining = (deadline - System.nanoTime()) / 1_000_000
                if (waitMillis == 0L || remaining <= 0) return false
                try {
                    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
                    (this as java.lang.Object).wait(minOf(remaining, 1000L))
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return false
                }
            }
        }
        return false
    }

    @Synchronized fun revoke(owner: Owner) {
        owner.revoked = true
        owners.remove(owner)
        val iterator = entries.entries.iterator()
        while (iterator.hasNext()) {
            val entry = iterator.next()
            if (entry.key.owner === owner) {
                cachedBytes -= entry.value.bytes.size
                iterator.remove()
            }
        }
        // 装载中的租约直到 resolver 退出才释放；提前减计数会放大真实在途内存。
        leases.filter { it.owner === owner }.forEach { it.response?.close() }
    }

    @Synchronized fun clearOwner(ownerKey: String) {
        owners.keys.toList().filter { it.key == ownerKey }.forEach(::revoke)
    }

    @Synchronized fun clear() {
        generation = Any()
        owners.clear()
        entries.clear()
        cachedBytes = 0
        leases.toList().forEach { it.response?.close() }
    }

    @Synchronized internal fun snapshot(): Snapshot =
        Snapshot(cachedBytes, entries.size, inFlightBytes, leases.size)

    internal data class Snapshot(val cachedBytes: Long, val entries: Int, val inFlightBytes: Long, val inFlightRequests: Int)

    private fun active(owner: Owner) = !owner.revoked && owner.generation === generation
    @Synchronized private fun isActive(owner: Owner) = active(owner)
    private fun permitted(check: () -> Boolean) = try { check() } catch (_: Exception) { false }

    /** 以下三个方法只在缓存锁内调用。 */
    private fun deliver(lease: Lease, body: Body, allowRead: () -> Boolean): Resource {
        // 把当前租约变成真实正文大小后，in-flight 预算在流尚未消费完时仍准确。
        if (lease.bytes != body.bytes.size.toLong()) {
            inFlightBytes -= lease.bytes
            lease.bytes = body.bytes.size.toLong()
            inFlightBytes += lease.bytes
        }
        val stream = ResponseStream(lease, body, allowRead)
        lease.response = stream
        return Resource(body.mimeType, stream)
    }

    private fun release(lease: Lease) {
        if (lease.released) return
        lease.released = true
        lease.response = null
        leases.remove(lease)
        inFlightBytes -= lease.bytes
        @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
        (this as java.lang.Object).notifyAll()
    }

    private inner class ResponseStream(
        private val lease: Lease,
        body: Body,
        private val allowRead: () -> Boolean,
    ) : InputStream() {
        private var input: ByteArrayInputStream? = ByteArrayInputStream(body.bytes, 0, body.length)

        private fun readAllowed(): Boolean {
            if (permitted(allowRead)) return true
            close()
            return false
        }

        override fun read(): Int {
            if (!readAllowed()) throw IOException("Resource authorization ended")
            return synchronized(this@NyxWebResourceCache) {
                val current = current()
                current.read().also { if (current.available() == 0) close() }
            }
        }

        override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
            if (offset < 0 || length < 0 || offset > bytes.size - length) throw IndexOutOfBoundsException()
            if (length == 0) return 0
            if (!readAllowed()) throw IOException("Resource authorization ended")
            return synchronized(this@NyxWebResourceCache) {
                val current = current()
                if (length == 0) 0 else current.read(bytes, offset, length).also {
                    if (current.available() == 0) close()
                }
            }
        }

        override fun available(): Int = synchronized(this@NyxWebResourceCache) {
            if (active(lease.owner)) input?.available() ?: 0 else 0
        }

        private fun current(): ByteArrayInputStream {
            if (!active(lease.owner)) {
                close()
                throw IOException("Resource authorization ended")
            }
            // EOF 后仍允许重复 read 返回 -1，close 也不再保留正文数组。
            return input ?: EMPTY_INPUT
        }

        override fun close() = synchronized(this@NyxWebResourceCache) {
            input = null
            release(lease)
        }
    }

    private fun validMime(value: String) = value.length <= 128 && MIME.matches(value)

    companion object {
        const val DEFAULT_TOTAL_BYTES = 64L * 1024 * 1024
        const val DEFAULT_RESPONSE_BYTES = 4 * 1024 * 1024
        const val DEFAULT_IN_FLIGHT_BYTES = 16L * 1024 * 1024
        const val DEFAULT_IN_FLIGHT_REQUESTS = 8

        /** 卡片与插件共用的进程级实例：总字节、单响应和在途预算统一计费，owner 仍按文档隔离。 */
        val shared = NyxWebResourceCache(
            totalByteLimit = 24L * 1024 * 1024,
            responseByteLimit = 8 * 1024 * 1024,
            inFlightByteLimit = 32L * 1024 * 1024,
            inFlightRequestLimit = 64,
        )
        private const val MAX_OWNER_KEY_LENGTH = 256
        private const val MAX_PATH_LENGTH = 1024
        private val MIME = Regex("[A-Za-z0-9!#$&^_.+-]+/[A-Za-z0-9!#$&^_.+-]+")
        private val EMPTY_INPUT = ByteArrayInputStream(ByteArray(0))
    }
}
