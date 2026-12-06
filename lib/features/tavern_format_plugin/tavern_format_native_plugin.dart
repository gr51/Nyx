// 酒馆格式原生插件：注册酒馆预设、世界书、正则导入器与 ST 聊天记录导出器，并声明导出署名设置。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import 'data/services/tavern_chat_exporter.dart';
import 'data/services/tavern_resource_importer.dart';
import 'domain/tavern_format_plugin_ids.dart';

/// 酒馆助手插件与 MVU 插件依赖本插件，见 [TavernFormatPluginIds]。
abstract final class TavernFormatNativePlugin {
  static const id = TavernFormatPluginIds.manifestId;
  static const userNameSetting = 'exportUserName';
  static const characterNameSetting = 'exportCharacterName';

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '酒馆格式',
    version: TavernFormatPluginIds.version,
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: {PluginSlotId.pluginSettings},
      permissions: {'chat.read'},
      settingsSchema: [
        PluginSettingField(
          key: userNameSetting,
          label: '导出的用户署名',
          type: PluginSettingFieldType.text,
          defaultValue: 'User',
        ),
        PluginSettingField(
          key: characterNameSetting,
          label: '导出的角色署名',
          type: PluginSettingFieldType.text,
          defaultValue: 'Assistant',
        ),
      ],
    ),
  );

  static Future<void> start(
    NyxPluginRelease release,
    NyxPluginHostContext nyx,
  ) async {
    nyx.ui.register(
      PluginSlotContribution(
        contributionId: 'settings',
        pluginId: nyx.pluginId,
        slot: PluginSlotId.pluginSettings,
        label: '酒馆格式设置',
        iconName: 'settings',
      ),
    );
    nyx.extensions
      ..registerImporter(const TavernResourceImporter())
      ..registerExporter(
        TavernChatExporter(
          () => nyx.chat.readMessages(limit: TavernChatExporter.maxMessages),
          readNames: () async {
            final values = await nyx.settings.read();
            return (
              userName: values[userNameSetting] as String? ?? '',
              characterName: values[characterNameSetting] as String? ?? '',
            );
          },
        ),
      );
  }
}
