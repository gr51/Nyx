// 独立 JVM 策略测试入口：只依赖 Kotlin 标准库，不启动 Android 或 WebView。
package app.nyx.nyx.kernel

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
    }

    private fun rejected(action: () -> Unit) {
        var rejected = false
        try { action() } catch (_: KernelHostRejection) { rejected = true }
        check(rejected)
    }
}
