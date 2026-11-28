// 验证兼容卡片的跨挂载启动预算与代次高水位。
package app.nyx.nyx.compatibility

internal object CompatibilityWebViewLifecycleTest {
    @JvmStatic
    fun main(args: Array<String>) {
        boundedStartsAcrossRemounts()
        generationSurvivesStop()
        println("CompatibilityWebViewLifecycleTest: all checks passed")
    }

    private fun boundedStartsAcrossRemounts() {
        var now = 0L
        val budget = CompatibilityStartBudget({ now })
        repeat(3) { check(budget.acquire("CARD:session")) }
        // 新平台视图/ready 回调没有重置入口，不能重新取得第 4 次启动。
        repeat(20) { check(!budget.acquire("CARD:session")) }
        check(budget.acquire("CARD:other-session"))
        now = 59_999
        check(!budget.acquire("CARD:session"))
        now++
        check(budget.acquire("CARD:session"))

        val boundedMemory = CompatibilityStartBudget({ now }, limit = 1, capacity = 2)
        check(boundedMemory.acquire("a") && boundedMemory.acquire("b"))
        check(!boundedMemory.acquire("c"))
        check(!boundedMemory.acquire("a")) // 新 key 不能驱逐仍生效的预算。
        now += 60_000
        check(boundedMemory.acquire("c"))
    }

    private fun generationSurvivesStop() {
        val fence = CompatibilityGenerationFence()
        fence.accept("session", 2, 5)
        // stop()/fail() 只清理资源，不重建 fence。
        check(!fence.allows("session", 2, 5))
        check(!fence.allows("session", 2, 4))
        check(!fence.allows("session", 1, 100))
        check(!fence.allows("other-session", 3, 1))
        check(fence.allows("session", 2, 6))
        fence.accept("session", 3, 1)
        check(!fence.allows("session", 2, 6))
    }
}
