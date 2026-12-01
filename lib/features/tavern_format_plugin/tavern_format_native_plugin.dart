// 酒馆格式第一方原生插件：注册酒馆预设、世界书、正则导入器与 ST 聊天记录导出器。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import 'data/services/tavern_chat_exporter.dart';
import 'data/services/tavern_resource_importer.dart';
import 'domain/tavern_format_plugin_ids.dart';

/// 酒馆助手插件与 MVU 插件依赖本插件，见 [TavernFormatPluginIds]。
abstract final class TavernFormatNativePlugin {
  static const id = TavernFormatPluginIds.manifestId;

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '酒馆格式',
    version: TavernFormatPluginIds.version,
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      permissions: {'chat.read'},
    ),
  );

  static Future<void> start(
    NyxPluginRelease release,
    NyxPluginHostContext nyx,
  ) async {
    nyx.extensions
      ..registerImporter(const TavernResourceImporter())
      ..registerExporter(
        TavernChatExporter(
          () => nyx.chat.readMessages(limit: TavernChatExporter.maxMessages),
        ),
      );
  }
}
