// 分块暂存沙箱初始化 JSON，流式校验并生成共享脚本文件，按实例与文档租约撤销读取。
package app.nyx.nyx.sandbox

import app.nyx.nyx.webview.WebHostScopeMessage
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private val initialDataCleanup = Executors.newSingleThreadExecutor { task ->
    Thread(task, "nyx-initial-data-cleanup").apply { isDaemon = true }
}

private fun deleteInitialDataFiles(vararg files: File?) {
    initialDataCleanup.execute { files.forEach { it?.delete() } }
}

/** 清理上次进程异常退出遗留在 cacheDir 的 nyx-initial-* 临时文件。 */
internal fun sweepOrphanedInitialDataFiles(cacheDirectory: File) {
    initialDataCleanup.execute {
        runCatching {
            cacheDirectory.listFiles { _, name ->
                name.startsWith("nyx-initial-") &&
                    (name.endsWith(".js") || name.endsWith(".json"))
            }?.forEach { file ->
                if (file.isFile) runCatching { file.delete() }
            }
        }
    }
}

/** 文件只由原生生成；已提交数据由一个 surface 持有，多个消息和后台文档共享读取。 */
internal class SandboxInitialDataSource(
    val scope: WebHostScopeMessage,
    private val file: File?,
) {
    private val live = AtomicBoolean(true)
    private val streams = mutableSetOf<InputStream>()

    @Synchronized fun open(): InputStream {
        if (!live.get()) throw IOException("Sandbox initial data revoked")
        val input = file?.inputStream() ?: EMPTY_SCRIPT.byteInputStream(Charsets.UTF_8)
        val stream = object : FilterInputStream(input) {
            private fun checkLive() {
                if (!live.get()) throw IOException("Sandbox initial data revoked")
            }
            override fun read(): Int {
                checkLive()
                return `in`.read().also { checkLive() }
            }
            override fun read(bytes: ByteArray): Int = read(bytes, 0, bytes.size)
            override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                checkLive()
                return `in`.read(bytes, offset, length).also { checkLive() }
            }
            override fun skip(count: Long): Long {
                checkLive()
                return `in`.skip(count).also { checkLive() }
            }
            override fun available(): Int {
                checkLive()
                return `in`.available().also { checkLive() }
            }
            override fun close() {
                try { super.close() } finally {
                    synchronized(this@SandboxInitialDataSource) { streams.remove(this) }
                }
            }
        }
        streams.add(stream)
        return stream
    }

    fun close() {
        val opened = synchronized(this) {
            if (!live.compareAndSet(true, false)) return
            streams.toList().also { streams.clear() }
        }
        opened.forEach { runCatching { it.close() } }
        deleteInitialDataFiles(file)
    }

    companion object {
        private const val EMPTY_SCRIPT =
            "Object.defineProperty(window,'__nyxSandboxInitialData',{value:{},writable:false,configurable:false});"
    }
}

/** 主线程撤销只改变所有权；在途文件操作在后台检查撤销并负责释放半成品。 */
internal class SandboxInitialDataStore(private val cacheDirectory: File) {
    private class Transfer(val scope: WebHostScopeMessage, val handle: String, val totalBytes: Long) {
        val revoked = AtomicBoolean(false)
        var busy = true
        var offset = 0L
        var raw: File? = null
        var source: SandboxInitialDataSource? = null
        fun release() {
            source?.close()
            source = null
            deleteInitialDataFiles(raw)
            raw = null
        }
        fun checkLive() = rejectUnless(!revoked.get(), "stale")
    }

    private val gate = Any()
    private var closed = false
    private var latest: WebHostScopeMessage? = null
    private var transfer: Transfer? = null
    private var retired = false

    fun begin(scope: WebHostScopeMessage, handle: String, totalBytes: Long) {
        validate(scope, handle)
        rejectUnless(totalBytes >= 0)
        val next = Transfer(scope, handle, totalBytes)
        synchronized(gate) {
            rejectUnless(!closed, "closed")
            rejectUnless(newer(scope, latest), "stale")
            revokeLocked()
            latest = scope
            retired = false
            transfer = next
        }
        operate(next) {
            next.raw = File.createTempFile("nyx-initial-", ".json", cacheDirectory)
            next.checkLive()
        }
    }

    fun append(scope: WebHostScopeMessage, handle: String, offset: Long, bytes: ByteArray) {
        val entry = acquire(scope, handle)
        operate(entry) {
            rejectUnless(entry.source == null && offset == entry.offset && offset >= 0)
            // 单帧分块上限与文件总大小无关；减法校验避免总长度溢出。
            rejectUnless(bytes.isNotEmpty() && bytes.size <= CHUNK_BYTES &&
                bytes.size.toLong() <= entry.totalBytes - entry.offset)
            FileOutputStream(entry.raw ?: throw SandboxRejection("stale"), true).use { output ->
                output.write(bytes)
            }
            entry.offset += bytes.size
        }
    }

    fun commit(scope: WebHostScopeMessage, handle: String) {
        val entry = acquire(scope, handle)
        operate(entry) {
            rejectUnless(entry.source == null && entry.offset == entry.totalBytes)
            val raw = entry.raw ?: throw SandboxRejection("stale")
            rejectUnless(raw.length() == entry.totalBytes)
            val script = File.createTempFile("nyx-initial-", ".js", cacheDirectory)
            try {
                // Dart 端已通过 jsonEncode 生成有效 UTF-8 JSON；ES2019+ 下 JSON 文本本身即合法 JS 表达式，
                // 直接以 64 KiB 块流式拷贝，避免逐字符状态机重解析与反斜杠转义膨胀。
                BufferedOutputStream(FileOutputStream(script), 64 * 1024).use { output ->
                    output.write(SCRIPT_PREFIX)
                    if (entry.totalBytes == 0L) {
                        output.write(EMPTY_OBJECT)
                    } else {
                        raw.inputStream().use { input ->
                            val buffer = ByteArray(64 * 1024)
                            while (true) {
                                val count = input.read(buffer)
                                if (count <= 0) break
                                entry.checkLive()
                                output.write(buffer, 0, count)
                            }
                        }
                    }
                    output.write(SCRIPT_SUFFIX)
                }
                entry.checkLive()
                entry.source = SandboxInitialDataSource(scope, script)
                deleteInitialDataFiles(entry.raw)
                entry.raw = null
            } catch (error: Throwable) {
                deleteInitialDataFiles(script)
                throw error
            }
        }
    }

    /** 仅 start 主线程调用；成功后所有权交给资源实例，abort 不会删已认领文件。 */
    fun take(scope: WebHostScopeMessage, handle: String?): SandboxInitialDataSource = synchronized(gate) {
        validate(scope, handle)
        rejectUnless(!closed, "closed")
        if (handle == null) {
            rejectUnless(newer(scope, latest), "stale")
            revokeLocked()
            latest = scope
            retired = true
            return@synchronized SandboxInitialDataSource(scope, null)
        }
        val entry = current(scope, handle)
        rejectUnless(!entry.busy && entry.offset == entry.totalBytes)
        val source = entry.source ?: throw SandboxRejection("invalid_input")
        entry.source = null
        transfer = null
        retired = true
        source
    }

    fun abort(scope: WebHostScopeMessage, handle: String) {
        validate(scope, handle)
        synchronized(gate) {
            if (transfer?.let { it.scope == scope && it.handle == handle } == true) {
                retired = true
                revokeLocked()
            }
        }
    }

    fun stop(scope: WebHostScopeMessage) {
        validate(scope, null)
        synchronized(gate) {
            if (scope == latest || newer(scope, latest)) {
                latest = scope
                retired = true
                revokeLocked()
            }
        }
    }

    fun close() = synchronized(gate) {
        closed = true
        retired = true
        revokeLocked()
    }

    private fun acquire(scope: WebHostScopeMessage, handle: String): Transfer = synchronized(gate) {
        validate(scope, handle)
        current(scope, handle).also {
            rejectUnless(!it.busy, "busy")
            // 已提交的源等待 start 认领；迟到的 append/commit 只拒绝，不销毁源。
            rejectUnless(it.source == null, "stale")
            it.busy = true
        }
    }

    private fun current(scope: WebHostScopeMessage, handle: String): Transfer {
        rejectUnless(!closed && !retired && latest == scope, "stale")
        return transfer?.takeIf { it.scope == scope && it.handle == handle && !it.revoked.get() }
            ?: throw SandboxRejection("stale")
    }

    private fun operate(entry: Transfer, action: () -> Unit) {
        try {
            entry.checkLive()
            action()
            entry.checkLive()
        } catch (error: Throwable) {
            synchronized(gate) {
                if (transfer === entry) {
                    transfer = null
                    retired = true
                }
                entry.revoked.set(true)
            }
            throw error
        } finally {
            synchronized(gate) {
                entry.busy = false
                if (entry.revoked.get()) entry.release()
            }
        }
    }

    private fun revokeLocked() {
        val entry = transfer ?: return
        transfer = null
        entry.revoked.set(true)
        if (!entry.busy) entry.release()
    }

    private fun validate(scope: WebHostScopeMessage, handle: String?) {
        rejectUnless(SandboxResources.identifier.matches(scope.sessionId))
        compatibilityInteger(scope.epoch, 0)
        compatibilityInteger(scope.generation, 1)
        rejectUnless(handle == null || HANDLE.matches(handle))
    }

    private fun newer(scope: WebHostScopeMessage, previous: WebHostScopeMessage?): Boolean =
        previous == null || (scope.sessionId == previous.sessionId &&
            (scope.epoch > previous.epoch || (scope.epoch == previous.epoch && scope.generation > previous.generation)))

    companion object {
        const val CHUNK_BYTES = 512 * 1024
        private val HANDLE = Regex("[0-9a-f]{32}")
        private val SCRIPT_PREFIX =
            "Object.defineProperty(window,'__nyxSandboxInitialData',{value:".toByteArray(Charsets.UTF_8)
        private val EMPTY_OBJECT = "{}".toByteArray(Charsets.UTF_8)
        private val SCRIPT_SUFFIX =
            ",writable:false,configurable:false});".toByteArray(Charsets.UTF_8)
    }
}
