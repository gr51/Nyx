// 酒馆格式插件及其依赖链（酒馆助手、MVU）的标识与依赖声明常量。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';

/// 依赖链：MVU → 酒馆助手插件 → 酒馆格式插件。
abstract final class TavernFormatPluginIds {
  /// 蓝图使用的逻辑标识。
  static const logicalId = 'nyx.tavern.format';

  /// 清单 ID 只允许 `[a-z0-9_-]`，逻辑标识中的点号换成连字符。
  static const manifestId = 'nyx-tavern-format';
  static const version = '1.0.0';

  /// 后续酒馆助手插件与 MVU 插件的清单 ID。
  static const tavernHelperManifestId = 'nyx-tavern-helper';
  static const mvuManifestId = 'nyx-tavern-mvu';

  /// 依赖本插件的清单写入 `contributions.dependencies` 的条目。
  static const dependency = {manifestId: version};

  /// 酒馆助手插件的依赖声明。
  static PluginContributionManifest tavernHelperDependencies() =>
      PluginContributionManifest(dependencies: dependency);

  /// MVU 插件依赖酒馆助手插件；格式插件经传递依赖保证在场。
  static PluginContributionManifest mvuDependencies() =>
      PluginContributionManifest(
        dependencies: {tavernHelperManifestId: version},
      );
}
