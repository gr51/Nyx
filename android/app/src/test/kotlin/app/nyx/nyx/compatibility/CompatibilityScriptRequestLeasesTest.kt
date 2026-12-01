// 不运行模型或 WebView；验证原生身份签发、同号跨帧隔离和一次性结算。
package app.nyx.nyx.compatibility

internal object CompatibilityScriptRequestLeasesTest {
    private fun canonicalMethodsAreTransportableButStillTrusted() {
        val canonical = setOf(
            "state.persist", "chat.messages.set", "chat.messages.create", "chat.messages.delete", "chat.messages.rotate",
            "vars.replace", "resource.worldbook.get", "resource.worldbook.replace", "resource.worldbook.entries",
            "resource.worldbook.settings", "resource.worldbook.character", "commands.execute",
            "generation.start", "generation.raw", "generation.cancel",
            "storage.entries.set", "storage.entries.remove", "storage.entries.clear", "storage.entries.reset",
        )
        check(CompatibilityScriptProtocol.methods.containsAll(canonical))
        check(CompatibilityScriptProtocol.methods.containsAll(
            setOf("state.flush", "chat.set", "vars.set", "generate.start", "generate.raw", "generate.cancel"),
        ))
        check(CompatibilityScriptProtocol.enabledMethods(canonical) == canonical)
        check(CompatibilityScriptProtocol.enabledMethods(setOf("generation.cancel")) == setOf("generation.cancel"))
        check(CompatibilityScriptProtocol.enabledMethods(emptySet()).isEmpty())
    }

    @JvmStatic
    fun main(args: Array<String>) {
        canonicalMethodsAreTransportableButStillTrusted()
        val book = CompatibilityScriptRequestLeases(2)
        val a = Any()
        val b = Any()
        val first = checkNotNull(run { check(book.bindMount(a, 1)); book.issue(1, "a", "ticket-a", 1, 1, a) })
        val second = checkNotNull(run { check(book.bindMount(b, 1)); book.issue(1, "b", "ticket-b", 1, 1, b) })
        check(first.requestId != second.requestId)
        check(first.requestLeaseId.matches(Regex("[0-9a-f]{48}")))
        check(first.requestLeaseId != second.requestLeaseId)
        check(first.documentLeaseId != second.documentLeaseId)
        check(run { check(book.bindMount(a, 1)); book.issue(2, "a", "ticket-a", 1, 1, a) } == null) // capacity
        check(book.findClient(1, "b", "ticket-a", 1, 1, a) == null)
        check(book.findClient(1, "a", "ticket-a", 2, 1, a) == null)
        check(book.findClient(1, "a", "ticket-a", 1, 1, b) == null)
        check(book.findClient(1, "a", "ticket-a", 1, 1, a) === first)
        check(book.take(first.requestId) === first)
        check(book.take(first.requestId) == null) // duplicate cancel / late result
        check(book.get(second.requestId) === second)
        check(run { check(book.bindMount(a, 1)); book.issue(1, "a", "ticket-a", 1, 1, a) } == null) // replay, even after completion
        val next = checkNotNull(run { check(book.bindMount(a, 1)); book.issue(2, "a", "ticket-a", 1, 1, a) })
        check(next.documentLeaseId == first.documentLeaseId)
        check(next.requestLeaseId != first.requestLeaseId)
        book.take(next.requestId)
        val replacementToken = Any()
        val replacement = checkNotNull(run { check(book.bindMount(replacementToken, 1)); book.issue(1, "a", "ticket-new", 1, 1, replacementToken) })
        check(replacement.documentLeaseId != first.documentLeaseId)
        check(book.findClient(1, "a", "ticket-a", 1, 1, a) == null)
        check(book.findClient(1, "a", "ticket-new", 1, 1, a) == null)
        check(book.findClient(1, "a", "ticket-new", 1, 1, replacementToken) === replacement)
        check(run { check(book.bindMount(replacementToken, 1)); book.issue(9007199254740992L, "a", "ticket-new", 1, 1, replacementToken) } == null)
        book.take(replacement.requestId)
        book.take(second.requestId)
        check(book.size == 0)
        println("CompatibilityScriptRequestLeasesTest: all checks passed")
    }
}
