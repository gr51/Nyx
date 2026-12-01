// 独立验证原生租约的随机身份、完整文档绑定、满额撤销、序号及迟到结算；仅需纯 JVM。
package app.nyx.nyx.compatibility

internal object CompatibilityLeaseAdversarialTest {
    private const val MAX_SAFE_ID = 9007199254740991L

    @JvmStatic
    fun main(args: Array<String>) {
        val cases = listOf(
            "request and document nonces" to ::nonceIsolation,
            "fresh relay nonce isolation" to ::freshRelayNonceIsolation,
            "complete cancellation identity" to ::identityTuple,
            "full capacity cancellation" to ::cancelAtCapacity,
            "same client numbers across frames" to ::sameNumbersAcrossFrames,
            "replacement document and late replies" to ::documentReplacement,
            "monotonic native and client IDs" to ::monotonicIds,
            "safe integer admission" to ::safeIntegerAdmission,
            "detached snapshots and one-time removal" to ::snapshotAndRetirement,
        )
        for ((name, run) in cases) {
            run()
            println("PASS: $name")
        }
        println("CompatibilityLeaseAdversarialTest: ${cases.size} checks passed")
    }

    private fun nonceIsolation() {
        val book = CompatibilityScriptRequestLeases(2)
        val tokens = listOf(Any(), Any())
        val documents = mutableMapOf<Any, String>()
        val requests = mutableSetOf<String>()
        val nativeIds = mutableSetOf<Long>()
        repeat(64) { round ->
            val live = tokens.mapIndexed { frame, token ->
                checkNotNull(run { check(book.bindMount(token, 1)); book.issue(round + 1L, "frame-$frame", "ticket-$frame", 1, 1, token) })
            }
            for (lease in live) {
                check(lease.requestLeaseId.matches(Regex("[0-9a-f]{48}")))
                check(lease.documentLeaseId.matches(Regex("[0-9a-f]{48}")))
                check(requests.add(lease.requestLeaseId)) { "A request nonce was reused" }
                check(nativeIds.add(lease.requestId))
                val previous = documents.putIfAbsent(lease.token, lease.documentLeaseId)
                check(previous == null || previous == lease.documentLeaseId)
                check(!lease.dispatched)
            }
            check(live[0].documentLeaseId != live[1].documentLeaseId)
            live.forEach { check(book.take(it.requestId) === it) }
        }
        check(requests.intersect(documents.values.toSet()).isEmpty())
        check(book.size == 0)
    }

    private fun identityTuple() {
        val book = CompatibilityScriptRequestLeases()
        val token = Any()
        val lease = checkNotNull(run { check(book.bindMount(token, 1)); book.issue(9, "frame", "ticket", 4, 1, token) })
        check(book.findClient(8, "frame", "ticket", 4, 1, token) == null)
        check(book.findClient(9, "other", "ticket", 4, 1, token) == null)
        check(book.findClient(9, "frame", "other", 4, 1, token) == null)
        check(book.findClient(9, "frame", "ticket", 3, 1, token) == null)
        check(book.findClient(9, "frame", "ticket", 4, 1, Any()) == null)
        check(book.findClient(9, "frame", "ticket", 4, 1, token) === lease)
        check(book.size == 1 && book.get(lease.requestId) === lease)
    }

    private fun freshRelayNonceIsolation() {
        val oldBook = CompatibilityScriptRequestLeases()
        val newBook = CompatibilityScriptRequestLeases()
        val oldToken = Any()
        val freshToken = Any()
        check(oldBook.bindMount(oldToken, 1))
        check(newBook.bindMount(freshToken, 1))
        val old = checkNotNull(oldBook.issue(1, "frame", "ticket", 1, 1, oldToken))
        val fresh = checkNotNull(newBook.issue(1, "frame", "ticket", 1, 1, freshToken))
        // 新 Relay 可以重新从 1 计数，授权必须同时验证两种原生随机租约。
        check(old.requestId == fresh.requestId && old.clientRequestId == fresh.clientRequestId)
        check(old.requestLeaseId != fresh.requestLeaseId)
        check(old.documentLeaseId != fresh.documentLeaseId)
        check(oldBook.take(old.requestId) === old)
        check(oldBook.take(old.requestId) == null)
        check(newBook.get(fresh.requestId) === fresh)
    }

    private fun cancelAtCapacity() {
        val book = CompatibilityScriptRequestLeases(16)
        val tokens = List(16) { Any() }
        val leases = tokens.mapIndexed { index, token ->
            checkNotNull(run { check(book.bindMount(token, 1)); book.issue(1, "frame-$index", "ticket-$index", 1, 1, token) })
        }
        check(run { check(book.bindMount(tokens[0], 1)); book.issue(2, "frame-0", "ticket-0", 1, 1, tokens[0]) } == null)
        val victim = checkNotNull(book.findClient(1, "frame-0", "ticket-0", 1, 1, tokens[0]))
        check(book.take(victim.requestId) === victim) { "Full capacity prevented removal" }
        check(book.take(victim.requestId) == null)
        val replacement = checkNotNull(run { check(book.bindMount(tokens[0], 1)); book.issue(2, "frame-0", "ticket-0", 1, 1, tokens[0]) })
        check(replacement.requestId == 17L) { "Rejected admission consumed an ID" }
        check(replacement.documentLeaseId == victim.documentLeaseId)
        check(replacement.requestLeaseId != victim.requestLeaseId)
        check(book.size == 16)
        leases.drop(1).forEach { check(book.get(it.requestId) === it) }
        check(book.take(victim.requestId) == null)
        check(book.get(replacement.requestId) === replacement)
    }

    private fun sameNumbersAcrossFrames() {
        val book = CompatibilityScriptRequestLeases(3)
        val tokens = List(3) { Any() }
        val leases = tokens.mapIndexed { index, token ->
            checkNotNull(run { check(book.bindMount(token, 1)); book.issue(41, "frame-$index", "ticket-$index", 2, 1, token) })
        }
        check(leases.map { it.requestId }.toSet().size == 3)
        for (index in leases.indices) {
            for (other in leases.indices) {
                val found = book.findClient(41, "frame-$index", "ticket-$index", 2, 1, tokens[other])
                check(if (index == other) found === leases[index] else found == null)
            }
        }
        check(book.take(leases[1].requestId) === leases[1])
        check(book.get(leases[0].requestId) === leases[0])
        check(book.get(leases[2].requestId) === leases[2])
    }

    private fun documentReplacement() {
        val book = CompatibilityScriptRequestLeases(3)
        val oldToken = Any()
        val newToken = Any()
        check(book.bindMount(oldToken, 1))
        val old = checkNotNull(book.issue(1, "frame", "old-ticket", 1, 1, oldToken))
        check(book.bindMount(newToken, 1))
        val fresh = checkNotNull(book.issue(1, "frame", "new-ticket", 2, 1, newToken))
        check(old.requestLeaseId != fresh.requestLeaseId)
        check(old.documentLeaseId != fresh.documentLeaseId)
        check(book.findClient(1, "frame", "old-ticket", 1, 1, newToken) == null)
        check(book.findClient(1, "frame", "new-ticket", 2, 1, oldToken) == null)
        check(book.take(old.requestId) === old)
        repeat(4) { check(book.take(old.requestId) == null) }
        check(book.get(fresh.requestId) === fresh)
        check(book.findClient(1, "frame", "new-ticket", 2, 1, newToken) === fresh)
        check(run { check(book.bindMount(oldToken, 1)); book.issue(1, "frame", "old-ticket", 1, 1, oldToken) } == null)
    }

    private fun monotonicIds() {
        val book = CompatibilityScriptRequestLeases(1)
        val token = Any()
        var last = 0L
        for (clientId in listOf(3L, 8L, 100L, 1000L)) {
            val lease = checkNotNull(run { check(book.bindMount(token, 1)); book.issue(clientId, "frame", "ticket", 1, 1, token) })
            check(lease.requestId == last + 1)
            last = lease.requestId
            check(book.take(lease.requestId) === lease)
            check(run { check(book.bindMount(token, 1)); book.issue(clientId, "frame", "ticket", 1, 1, token) } == null)
            check(run { check(book.bindMount(token, 1)); book.issue(clientId - 1, "frame", "ticket", 1, 1, token) } == null)
        }
        repeat(32) {
            val replacementToken = Any()
            val fresh = checkNotNull(run { check(book.bindMount(replacementToken, 1)); book.issue(1, "frame", "replacement-$it", 2, 1, replacementToken) })
            check(fresh.requestId == ++last) { "Document replacement reset native IDs" }
            check(book.take(fresh.requestId) === fresh)
        }
    }

    private fun safeIntegerAdmission() {
        val book = CompatibilityScriptRequestLeases(1)
        val token = Any()
        for (invalid in listOf(Long.MIN_VALUE, -1L, 0L, MAX_SAFE_ID + 1, Long.MAX_VALUE)) {
            check(run { check(book.bindMount(token, 1)); book.issue(invalid, "frame", "ticket", 1, 1, token) } == null)
            check(book.size == 0)
        }
        val last = checkNotNull(run { check(book.bindMount(token, 1)); book.issue(MAX_SAFE_ID, "frame", "ticket", 1, 1, token) })
        check(last.requestId == 1L)
        check(book.take(last.requestId) === last)
        check(run { check(book.bindMount(token, 1)); book.issue(MAX_SAFE_ID, "frame", "ticket", 1, 1, token) } == null)
        check(run { check(book.bindMount(token, 1)); book.issue(1, "frame", "ticket", 1, 1, token) } == null)
        val freshToken = Any()
        val fresh = checkNotNull(run { check(book.bindMount(freshToken, 1)); book.issue(1, "frame", "next-ticket", 1, 1, freshToken) })
        check(fresh.requestId == 2L)
        val zeroCapacityToken = Any()
        val zeroCapacityBook = CompatibilityScriptRequestLeases(0)
        check(zeroCapacityBook.bindMount(zeroCapacityToken, 1))
        check(zeroCapacityBook.issue(1, "frame", "ticket", 1, 1, zeroCapacityToken) == null)
    }

    private fun snapshotAndRetirement() {
        val book = CompatibilityScriptRequestLeases(4)
        val tokens = List(4) { Any() }
        repeat(4) { index ->
            checkNotNull(run { check(book.bindMount(tokens[index], 1)); book.issue(1, "frame-$index", "ticket-$index", 1, 1, tokens[index]) })
        }
        val before = book.snapshot()
        for (lease in before.reversed()) {
            check(book.take(lease.requestId) === lease)
            check(book.get(lease.requestId) == null)
        }
        check(before.size == 4 && book.snapshot().isEmpty())
        val fresh = checkNotNull(run { check(book.bindMount(tokens[0], 1)); book.issue(2, "frame-0", "ticket-0", 1, 1, tokens[0]) })
        before.forEach { check(book.take(it.requestId) == null) }
        check(book.snapshot().single() === fresh)
        // 租约表只负责单次移除；超时、关闭、重建由真实 JS 测试及父任务的 Relay 测试覆盖。
    }
}
