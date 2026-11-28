// 验证 ABI v1 保持有限权限集且 ABI v2 暴露已实现的插件能力。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';

void main() {
  test('ABI v1 继续限制为原有四项能力', () {
    expect(PluginApi.abiVersion, 1);
    expect(PluginApi.supportedCapabilities, {
      PluginCapability.storageLocal,
      PluginCapability.uiRender,
      PluginCapability.chatRead,
      PluginCapability.chatGenerate,
    });
    expect(
      PluginApi.supportedCapabilitiesForAbi(PluginApi.abiVersion),
      PluginApi.supportedCapabilities,
    );
    expect(
      PluginApi.supportedCapabilitiesForAbi(PluginApi.abiVersion),
      isNot(contains(PluginCapability.variablesWrite)),
    );
  });

  test('ABI v2 支持 SDK 能力且未知 ABI 不授予能力', () {
    expect(
      PluginApi.supportedCapabilitiesForAbi(PluginApi.abiVersionV2),
      PluginCapability.values.toSet(),
    );
    expect(PluginApi.supportedCapabilitiesForAbi(999), isEmpty);
  });
}
