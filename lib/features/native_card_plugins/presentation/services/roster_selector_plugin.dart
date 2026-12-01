// 角色/团队选择插件（nyx.roster_selector）的清单与启动入口：编队会话层、HUD 在场队员与浮层速览。
import '../../../plugins/domain/extensions/nyx_plugin_extensions.dart';
import '../../../plugins/domain/models/plugin_abi_v2.dart';
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import '../../domain/services/roster_selector_controller.dart';
import '../widgets/roster_selector_panel.dart';
import 'native_card_layer.dart';

abstract final class RosterSelectorPlugin {
  /// 清单 ID（ABI v2 的 ID 不允许点号）；卡片配置键同时接受 [configAlias]。
  static const id = 'nyx_roster_selector';
  static const configAlias = 'nyx.roster_selector';

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '角色编队',
    version: '1.0.0',
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: {
        PluginSlotId.chatStatusHud,
        PluginSlotId.chatOverlay,
        PluginSlotId.pluginSettings,
      },
      settingsSchema: [
        PluginSettingField(
          key: RosterSelectorController.injectPromptSetting,
          label: '注入在场角色摘要',
          type: PluginSettingFieldType.toggle,
          defaultValue: true,
        ),
      ],
      permissions: {
        'ui.render', 'variables.read', 'variables.write', 'prompt.write',
        'events.subscribe',
      },
    ),
  );

  static Future<void> start(NyxPluginRelease release, NyxPluginHostContext nyx) async {
    final controller = RosterSelectorController(nyx);
    registerNativeCardSettings(nyx, '角色编队设置');
    nyx.extensions.registerPromptProcessor(RosterSelectorPromptProcessor(controller));
    final registerLayer = registerLayerWhenConfigured(
      nyx: nyx,
      configured: () => controller.config != null || controller.configError != null,
      layer: NativeCardSessionLayer(
        id: 'roster-selector',
        label: '角色编队',
        iconName: 'favorite',
        kind: NyxSessionLayerKind.floating,
        panel: (_) => RosterSelectorPanel(controller: controller),
      ),
    );
    controller.onRender = () {
      registerLayer();
      _render(nyx, controller);
    };
    await controller.start();
  }

  static void _render(NyxPluginHostContext nyx, RosterSelectorController controller) {
    const hudId = 'roster.party', overlayId = 'roster.overlay';
    final config = controller.config;
    if (config == null) {
      nyx.ui.unregister(hudId);
      nyx.ui.unregister(overlayId);
      return;
    }
    final names = controller.summary();
    final count = '${controller.party.length}/${config.maxActive}';
    nyx.ui.register(PluginSlotContribution(
      contributionId: hudId,
      pluginId: nyx.pluginId,
      slot: PluginSlotId.chatStatusHud,
      label: config.title,
      iconName: 'favorite',
      priority: 20,
      metadata: {
        'kind': 'value',
        'value': names.isEmpty ? '无人在场' : names,
        'displayText': names.isEmpty ? '无人在场（$count）' : '$names（$count）',
      },
    ));
    // 浮层速览当前队伍；调整队员经会话层编队面板。
    nyx.ui.register(PluginSlotContribution(
      contributionId: overlayId,
      pluginId: nyx.pluginId,
      slot: PluginSlotId.chatOverlay,
      label: '${config.title} $count',
      subtitle: names.isEmpty ? '无人在场' : names,
      iconName: 'favorite',
      badge: '${controller.party.length}',
      metadata: const {'presentation': 'bottomSheet'},
    ));
  }
}
