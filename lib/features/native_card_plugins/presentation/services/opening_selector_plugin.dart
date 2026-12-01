// 开场选择插件（nyx.opening_selector）的清单与启动入口：会话层选择卡片、待选时请求自动展开、HUD 状态与开局设定注入。
import '../../../plugins/domain/extensions/nyx_plugin_extensions.dart';
import '../../../plugins/domain/models/plugin_abi_v2.dart';
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import '../../domain/services/opening_selector_controller.dart';
import '../widgets/opening_selector_panel.dart';
import 'native_card_layer.dart';

abstract final class OpeningSelectorPlugin {
  /// 清单 ID（ABI v2 的 ID 不允许点号）；卡片配置键同时接受 [configAlias]。
  static const id = 'nyx_opening_selector';
  static const configAlias = 'nyx.opening_selector';
  static const _layerId = 'opening-selector';

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '开场选择',
    version: '1.0.0',
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: {PluginSlotId.chatStatusHud, PluginSlotId.pluginSettings},
      settingsSchema: [
        PluginSettingField(
          key: OpeningSelectorController.injectPromptSetting,
          label: '注入开局设定',
          type: PluginSettingFieldType.toggle,
          defaultValue: true,
        ),
      ],
      permissions: {
        'ui.render', 'chat.read', 'variables.read', 'variables.write',
        'prompt.write', 'storage.local', 'events.subscribe',
      },
    ),
  );

  /// 启动只读取配置与已保存选择，不写变量。
  static Future<void> start(NyxPluginRelease release, NyxPluginHostContext nyx) async {
    final controller = OpeningSelectorController(nyx);
    registerNativeCardSettings(nyx, '开场选择设置');
    nyx.extensions.registerPromptProcessor(OpeningSelectorPromptProcessor(controller));
    final registerLayer = registerLayerWhenConfigured(
      nyx: nyx,
      configured: () => controller.config != null || controller.configError != null,
      layer: NativeCardSessionLayer(
        id: _layerId,
        label: '开场选择',
        iconName: 'star',
        kind: NyxSessionLayerKind.floating,
        panel: (_) => OpeningSelectorPanel(controller: controller),
      ),
    );
    var presenting = false;
    controller.onRender = () {
      registerLayer();
      _renderHud(nyx, controller);
      // 尚未选择且无用户发言时请求宿主自动展开；宿主保证同一会话只自动展开一次。
      if (presenting || !controller.pending) return;
      presenting = true;
      nyx.extensions
          .requestPresent(_layerId)
          .catchError((Object _) => false)
          .whenComplete(() => presenting = false);
    };
    await controller.start();
  }

  static void _renderHud(NyxPluginHostContext nyx, OpeningSelectorController controller) {
    const contributionId = 'opening.status';
    final summary = controller.summary();
    if (controller.config == null || (summary == null && !controller.pending)) {
      nyx.ui.unregister(contributionId);
      return;
    }
    nyx.ui.register(PluginSlotContribution(
      contributionId: contributionId,
      pluginId: nyx.pluginId,
      slot: PluginSlotId.chatStatusHud,
      label: '开局',
      iconName: 'star',
      priority: 30,
      metadata: {
        'kind': 'badge',
        'value': summary ?? '待选择',
      },
    ));
  }
}
