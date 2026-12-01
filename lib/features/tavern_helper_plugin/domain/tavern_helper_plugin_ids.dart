// 酒馆助手插件的清单标识、依赖声明与接管协议常量。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/tavern_format_plugin/domain/tavern_format_plugin_ids.dart';

/// 依赖链：MVU → 酒馆助手 → 酒馆格式；启用本插件时须同时满足格式插件依赖。
abstract final class TavernHelperPluginIds {
  static const manifestId = TavernFormatPluginIds.tavernHelperManifestId;
  static const version = TavernFormatPluginIds.version;

  /// 依赖本插件时写入 `contributions.dependencies` 的条目。
  static const dependency = {manifestId: version};

  /// 接管的卡片运行协议：导入的酒馆角色卡沿用核心解码器给出的协议名。
  static const protocols = <String>{'tavernCompatibility'};

  static PluginContributionManifest dependencies() =>
      TavernFormatPluginIds.tavernHelperDependencies();
}
