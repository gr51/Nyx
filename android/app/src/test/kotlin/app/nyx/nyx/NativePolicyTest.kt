// 将现有纯 JVM 检查接入标准 Android 单元测试；资源拦截检查继续由 runKotlinJvmChecks 使用真实 Android 类运行。
package app.nyx.nyx

import app.nyx.nyx.compatibility.CompatibilityLeaseAdversarialTest
import app.nyx.nyx.compatibility.CompatibilityScriptRequestLeasesTest
import app.nyx.nyx.compatibility.CompatibilityWebViewLifecycleTest
import app.nyx.nyx.plugins.PluginAssetPolicyTest
import org.junit.Test

class NativePolicyTest {
    @Test
    fun pluginAssetsRespectOriginAndRevocation() {
        PluginAssetPolicyTest.main(emptyArray())
    }

    @Test
    fun scriptRequestsAreScopedAndSettledOnce() {
        CompatibilityScriptRequestLeasesTest.main(emptyArray())
    }

    @Test
    fun adversarialLeasesCannotCrossOwners() {
        CompatibilityLeaseAdversarialTest.main(emptyArray())
    }

    @Test
    fun remountsPreserveStartBudgetsAndGenerations() {
        CompatibilityWebViewLifecycleTest.main(emptyArray())
    }
}
