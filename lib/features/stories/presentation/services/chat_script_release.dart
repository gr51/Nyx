// 把已安装清单投影为同一会话 SDK 的 v2 发布声明，保留旧清单贡献与包摘要身份。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_manifest.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

NyxPluginRelease chatScriptRelease(PluginManifest manifest, String digest) {
  final raw = manifest.contributions ?? const <String, Object?>{};
  final contribution = PluginContributionManifest.fromJson(raw);
  return NyxPluginRelease(
    manifest: PluginManifestV2(
      id: manifest.id,
      name: manifest.name,
      version: manifest.version,
      minAppVersion: manifest.minAppVersion ?? '0.0.0',
      contributions: PluginContributionManifest(
        slots: contribution.slots,
        settingsSchema: contribution.settingsSchema,
        permissions: {
          ...contribution.permissions,
          ...manifest.capabilities.map((capability) => capability.id),
        },
        dependencies: contribution.dependencies,
      ),
    ),
    digest: digest,
  );
}
