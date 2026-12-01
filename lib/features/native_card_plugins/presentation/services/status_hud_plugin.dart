// 增强状态栏插件（nyx.status_hud）的清单与启动入口：顶栏紧凑状态条与可交互完整面板。
import 'package:material_ui/material_ui.dart';

import '../../../plugins/domain/extensions/nyx_plugin_extensions.dart';
import '../../../plugins/domain/models/plugin_abi_v2.dart';
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import '../../domain/services/status_hud_controller.dart';
import '../widgets/nyx_interactive_primitives.dart';
import '../widgets/status_hud_panel.dart';
import 'native_card_layer.dart';

abstract final class StatusHudPlugin {
  /// 清单 ID（ABI v2 的 ID 不允许点号）；卡片配置键同时接受 [configAlias]。
  static const id = 'nyx_status_hud';
  static const configAlias = 'nyx.status_hud';

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '增强状态栏',
    version: '1.0.0',
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: {PluginSlotId.chatStatusHud, PluginSlotId.pluginSettings},
      settingsSchema: [
        PluginSettingField(
          key: StatusHudController.showCompactSetting,
          label: '顶栏显示状态条',
          type: PluginSettingFieldType.toggle,
          defaultValue: true,
        ),
      ],
      permissions: {
        'ui.render', 'variables.read', 'variables.write',
        'events.subscribe', 'events.publish',
      },
    ),
  );

  static Future<void> start(NyxPluginRelease release, NyxPluginHostContext nyx) async {
    final controller = StatusHudController(nyx);
    registerNativeCardSettings(nyx, '增强状态栏设置');
    final registerLayer = registerLayerWhenConfigured(
      nyx: nyx,
      configured: () => controller.config != null || controller.configError != null,
      layer: NativeCardSessionLayer(
        id: 'status-hud',
        label: '状态面板',
        iconName: 'info',
        kind: NyxSessionLayerKind.floating,
        panel: (_) => _FullPanel(controller: controller),
      ),
    );
    controller.onRender = () {
      registerLayer();
      _renderCompact(nyx, controller);
    };
    await controller.start();
  }

  /// 顶栏紧凑条经宿主 HUD 原语渲染；值变化时重新登记。
  static void _renderCompact(NyxPluginHostContext nyx, StatusHudController controller) {
    const contributionId = 'status.compact';
    final config = controller.config;
    if (config == null || config.compact.isEmpty || !controller.showCompact) {
      nyx.ui.unregister(contributionId);
      return;
    }
    nyx.ui.register(PluginSlotContribution(
      contributionId: contributionId,
      pluginId: nyx.pluginId,
      slot: PluginSlotId.chatStatusHud,
      label: config.title,
      iconName: 'info',
      priority: 40,
      metadata: {
        'kind': 'group',
        'layout': 'wrap',
        'children': [
          for (final item in config.compact)
            _compactLeaf(
              item.label,
              controller.number(item.key),
              controller.number(item.maxKey) ?? item.max,
              item.min,
            ),
        ],
      },
    ));
  }

  static Map<String, Object?> _compactLeaf(
    String label,
    num? value,
    num? max,
    num min,
  ) {
    String format(num n) => n == n.roundToDouble() ? '${n.toInt()}' : n.toStringAsFixed(1);
    final range = max == null ? 0 : max - min;
    if (value == null) return {'kind': 'value', 'label': label, 'displayText': '—'};
    if (max == null || range <= 0) {
      return {'kind': 'value', 'label': label, 'value': value, 'displayText': format(value)};
    }
    return {
      'kind': 'bar',
      'label': label,
      'value': value,
      'displayText': '${format(value)}/${format(max)}',
      'progress': ((value - min) / range).clamp(0.0, 1.0).toDouble(),
    };
  }
}

/// 紧凑条在上，完整节点树收在可折叠卡片内。
final class _FullPanel extends StatelessWidget {
  const _FullPanel({required this.controller});
  final StatusHudController controller;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      StatusHudCompactBar(controller: controller),
      NyxCollapsibleCard(
        title: controller.config?.title ?? '状态',
        child: StatusHudPanel(controller: controller),
      ),
    ],
  );
}
