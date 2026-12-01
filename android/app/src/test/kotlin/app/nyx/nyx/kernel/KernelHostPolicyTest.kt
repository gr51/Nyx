// 独立 JVM 策略测试入口：只依赖 Kotlin 标准库，不启动 Android 或 WebView。
package app.nyx.nyx.kernel

import app.nyx.nyx.plugins.PluginAssetPolicy
import java.io.ByteArrayInputStream
import java.io.InputStream

object KernelHostPolicyTest {
    @JvmStatic fun main(args: Array<String>) {
        val leases = KernelOwnerLeases()
        val owner = Any()
        val other = Any()
        check(leases.claim("session-a", owner))
        check(!leases.claim("session-a", owner))
        check(!leases.claim("session-a", other))
        leases.release("session-a", other)
        check(!leases.claim("session-a", other))
        leases.release("session-a", owner)
        check(leases.claim("session-a", other))
        leases.release("session-a", owner)
        check(!leases.claim("session-a", owner))
        leases.release("session-a", other)
        check(leases.claim("session-a", owner))

        val gate = KernelActivityGate(false)
        check(!gate.isActive())
        gate.resume()
        check(gate.isActive())

        val replies = KernelReplyRegistry<String>(1)
        val request = Any()
        check(replies.add(request, "pending"))
        check(!replies.add(Any(), "overflow"))
        check(replies.take(request) == "pending")
        check(replies.take(request) == null)
        val late = Any()
        check(replies.add(late, "cancelled"))
        check(replies.drain() == listOf("cancelled"))
        check(replies.take(late) == null)
        check(!replies.add(Any(), "closed"))

        val sends = KernelSendDeadlines<Int>(1)
        check(sends.begin(1))
        check(!sends.begin(2))
        check(sends.expire(1))
        check(!sends.complete(1))
        check(sends.begin(2))
        check(sends.drain() == listOf(2))
        check(sends.size() == 0)
        gate.suspend()
        gate.suspend()
        check(!gate.isActive())
        gate.resume()
        check(gate.isActive())

        val scope = KernelScope.parse(mapOf("sessionId" to "session-${"a".repeat(96)}",
            "epoch" to 1L, "frameId" to "f:${"a".repeat(48)}"))
        check(scope.sessionId.length == 104)
        val history = KernelRunHistory()
        history.accept(scope)
        rejected { history.accept(scope) }
        rejected { history.accept(scope.copy(epoch = 2)) }
        rejected { history.accept(scope.copy(sessionId = "session-other", epoch = 2, frameId = "f:${"b".repeat(48)}")) }
        history.accept(scope.copy(epoch = 2, frameId = "f:${"b".repeat(48)}"))
        rejected { KernelScope.parse(scope.envelope() + mapOf("epoch" to 3.5)) }
        rejected { KernelScope.parse(scope.envelope() + mapOf("epoch" to 9007199254740992L)) }
        rejected { KernelScope.parse(scope.envelope() + mapOf("sessionId" to "session-${"a".repeat(97)}")) }

        val policy = KernelAssetPolicy("k-random.invalid")
        check(policy.asset(policy.page, "GET", true, false) == "bootstrap.html")
        check(policy.asset("https://k-random.invalid/kernel_v1.mjs", "GET", false, false) == "kernel_v1.mjs")
        for (url in listOf("http://k-random.invalid/bootstrap.html", "https://k-random.invalid:443/bootstrap.html",
            "https://user@k-random.invalid/bootstrap.html", "https://k-random.invalid/bootstrap.html?x=1",
            "https://k-random.invalid/bootstrap.html#f", "https://k-random.invalid/bootstrap.html.evil",
            "https://other.invalid/bootstrap.html", "file:///bootstrap.html", "content://k-random.invalid/bootstrap.html",
            "https://k-random.invalid/a/../bootstrap.html", "https://k-random.invalid/%62ootstrap.html")) {
            check(policy.asset(url, "GET", true, false) == null)
        }
        check(policy.asset(policy.page, "GET", false, false) == null)
        check(policy.asset(policy.page, "POST", true, false) == null)
        check(policy.asset(policy.page, "GET", true, true) == null)
        check(policy.asset("https://k-random.invalid/kernel_v1.mjs", "GET", true, false) == null)
        check(KernelAssetPolicy.capabilities(listOf("state.v1")) == listOf("state.v1"))
        rejected { KernelAssetPolicy.capabilities(listOf("state.v1", "vars.v1")) }
        rejected { KernelAssetPolicy.capabilities(listOf("state.v1", "state.v1")) }
        check("unsafe-eval" !in KernelAssetPolicy.CSP && "unsafe-inline" !in KernelAssetPolicy.CSP)
        check("frame-src 'none'" in KernelAssetPolicy.CSP)

        pluginAssets()
        boundedAssets()
    }

    private fun pluginAssets() {
        val policy = PluginAssetPolicy("plugin-random.invalid")
        val base = policy.origin
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}boot.js", "GET", false, false) == null)
        for (url in listOf("http://plugin-random.invalid/panel", "$base:443/panel",
            "https://user@plugin-random.invalid/panel", "https://plugin-random.invalid.evil/panel",
            "$base/panel?x=1", "$base/panel#x", "$base/a/../panel", "$base/%70anel",
            "file:///panel", "content://plugin-random.invalid/panel", "data:text/html,panel")) {
            check(policy.asset(url, "GET", true, false) == null)
        }
        check(policy.asset(policy.page, "POST", true, false) == null)
        check(policy.asset(policy.page, "GET", true, true) == null)
        check(policy.asset(policy.page, "GET", true, false) == "panel")
        check(policy.asset(policy.page, "GET", true, false) == null)
        check(!policy.isReady())
        check(policy.start(policy.page))
        check(policy.isReady())
        check(!policy.start(policy.page))
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}boot.js", "GET", false, false) == "boot.js")
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/folder/main.mjs", "GET", false, false) == "pkg/folder/main.mjs")
        for (path in listOf("../main.js", "a/../main.js", "a/./main.js", "%2e%2e/main.js",
            "%252e%252e/main.js", "a%2fmain.js", "a\\main.js", "/main.js", "a//main.js",
            "main.js?x=1", "main.js#x", "main.js%00", "a/", "a/..", "主模块.js")) {
            check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/$path", "GET", false, false) == null)
        }
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/main.js", "GET", true, false) == null)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/main.js", "GET", false, true) == null)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/${"a".repeat(257)}", "GET", false, false) == null)
        policy.revoke()
        check(!policy.isReady())
        check(!policy.start(policy.page))
        check(policy.asset("$base/boot.js", "GET", false, false) == null)
        check(policy.asset("$base/pkg/main.js", "GET", false, false) == null)
    }

    private fun boundedAssets() {
        check(readKernelAsset(ByteArrayInputStream(byteArrayOf())).isEmpty())
        val exact = ByteArray(MAX_KERNEL_ASSET_BYTES) { (it % 251).toByte() }
        check(readKernelAsset(ByteArrayInputStream(exact)).contentEquals(exact))
        rejected { readKernelAsset(ByteArrayInputStream(ByteArray(MAX_KERNEL_ASSET_BYTES + 1))) }
        val unbounded = object : InputStream() {
            var consumed = 0
            override fun read(): Int { consumed++; return 1 }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                consumed += length
                return length
            }
        }
        rejected { readKernelAsset(unbounded) }
        check(unbounded.consumed == MAX_KERNEL_ASSET_BYTES + 1)
    }

    private fun rejected(action: () -> Unit) {
        var rejected = false
        try { action() } catch (_: KernelHostRejection) { rejected = true }
        check(rejected)
    }
}
