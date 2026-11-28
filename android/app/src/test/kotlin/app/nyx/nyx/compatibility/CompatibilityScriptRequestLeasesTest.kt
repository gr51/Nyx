// 不运行模型或 WebView；验证原生身份签发、同号跨帧隔离和一次性结算。
package app.nyx.nyx.compatibility

internal object CompatibilityScriptRequestLeasesTest {
    @JvmStatic
    fun main(args: Array<String>) {
        val book = CompatibilityScriptRequestLeases(2)
        val a = Any()
        val b = Any()
        val first = checkNotNull(book.issue(1, "a", "ticket-a", 1, a))
        val second = checkNotNull(book.issue(1, "b", "ticket-b", 1, b))
        check(first.requestId != second.requestId)
        check(first.requestLeaseId.matches(Regex("[0-9a-f]{48}")))
        check(first.requestLeaseId != second.requestLeaseId)
        check(first.documentLeaseId != second.documentLeaseId)
        check(book.issue(2, "a", "ticket-a", 1, a) == null) // capacity
        check(book.findClient(1, "b", "ticket-a", 1, a) == null)
        check(book.findClient(1, "a", "ticket-a", 2, a) == null)
        check(book.findClient(1, "a", "ticket-a", 1, b) == null)
        check(book.findClient(1, "a", "ticket-a", 1, a) === first)
        check(book.take(first.requestId) === first)
        check(book.take(first.requestId) == null) // duplicate cancel / late result
        check(book.get(second.requestId) === second)
        check(book.issue(1, "a", "ticket-a", 1, a) == null) // replay, even after completion
        val next = checkNotNull(book.issue(2, "a", "ticket-a", 1, a))
        check(next.documentLeaseId == first.documentLeaseId)
        check(next.requestLeaseId != first.requestLeaseId)
        book.take(next.requestId)
        val replacementToken = Any()
        val replacement = checkNotNull(book.issue(1, "a", "ticket-new", 1, replacementToken))
        check(replacement.documentLeaseId != first.documentLeaseId)
        check(book.findClient(1, "a", "ticket-a", 1, a) == null)
        check(book.findClient(1, "a", "ticket-new", 1, a) == null)
        check(book.findClient(1, "a", "ticket-new", 1, replacementToken) === replacement)
        check(book.issue(9007199254740992L, "a", "ticket-new", 1, replacementToken) == null)
        book.take(replacement.requestId)
        book.take(second.requestId)
        check(book.size == 0)
        println("CompatibilityScriptRequestLeasesTest: all checks passed")
    }
}
