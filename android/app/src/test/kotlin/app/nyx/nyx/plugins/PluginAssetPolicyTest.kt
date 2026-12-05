// 独立 JVM 检查插件虚拟源、资产路径、首次挂载和撤销边界，不依赖已移除的旧内核。
package app.nyx.nyx.plugins

internal object PluginAssetPolicyTest {
    @JvmStatic
    fun main(args: Array<String>) {
        val policy = PluginAssetPolicy("plugin-random.invalid")
        val base = policy.origin
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}boot.js", "GET", false, false) == null)
        for (url in listOf(
            "http://plugin-random.invalid/panel", "$base:443/panel",
            "https://user@plugin-random.invalid/panel", "https://plugin-random.invalid.evil/panel",
            "$base/panel?x=1", "$base/panel#x", "$base/a/../panel", "$base/%70anel",
            "file:///panel", "content://plugin-random.invalid/panel", "data:text/html,panel",
        )) {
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
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}${PluginAssetPolicy.HOST_SDK}", "GET", false, false) == PluginAssetPolicy.HOST_SDK)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/folder/main.mjs", "GET", false, false) == "pkg/folder/main.mjs")
        for (path in listOf(
            "../main.js", "a/../main.js", "a/./main.js", "%2e%2e/main.js",
            "%252e%252e/main.js", "a%2fmain.js", "a\\main.js", "/main.js", "a//main.js",
            "main.js?x=1", "main.js#x", "main.js%00", "a/", "a/..", "主模块.js",
        )) {
            check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/$path", "GET", false, false) == null)
        }
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/main.js", "GET", true, false) == null)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/main.js", "GET", false, true) == null)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/${"a".repeat(257)}", "GET", false, false) == null)
        policy.revoke()
        check(!policy.isReady())
        check(!policy.start(policy.page))
        check(policy.asset(policy.page, "GET", true, false) == null)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}boot.js", "GET", false, false) == null)
        check(policy.asset("$base${PluginAssetPolicy.ASSET_PREFIX}pkg/main.js", "GET", false, false) == null)
        println("PluginAssetPolicyTest: all checks passed")
    }
}
