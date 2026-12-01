// 原生卡插件的会话层实现：浮动层原地展示面板，全屏层套滚动容器与安全边距。
import 'package:material_ui/material_ui.dart';

import '../../../plugins/domain/extensions/nyx_plugin_extensions.dart';
import '../../../plugins/domain/models/plugin_abi_v2.dart';
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';

final class NativeCardSessionLayer implements NyxSessionLayer {
  NativeCardSessionLayer({
    required this.id,
    required this.label,
    required this.iconName,
    required this.kind,
    required this.panel,
  });

  @override
  final String id;
  @override
  final String label;
  @override
  final String iconName;
  @override
  final NyxSessionLayerKind kind;
  final WidgetBuilder panel;

  @override
  NyxRenderedContent build() => NyxWidgetContent((context) {
    final content = panel(context as BuildContext);
    // 浮动层由宿主提供滚动容器；全屏层需自行滚动。
    return kind == NyxSessionLayerKind.floating
        ? content
        : SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: content,
          );
  });
}

/// 登记插件设置入口；字段由清单 settingsSchema 声明，宿主渲染。
void registerNativeCardSettings(NyxPluginHostContext nyx, String label) {
  nyx.ui.register(PluginSlotContribution(
    contributionId: 'settings',
    pluginId: nyx.pluginId,
    slot: PluginSlotId.pluginSettings,
    label: label,
    iconName: 'settings',
  ));
}

/// 卡片配置首次可用时登记一个浮动会话层；无配置的会话不出现入口。
/// 扩展点不提供注销，配置随后失效时面板内显示原因。
void Function() registerLayerWhenConfigured({
  required NyxPluginHostContext nyx,
  required bool Function() configured,
  required NativeCardSessionLayer layer,
}) {
  var registered = false;
  return () {
    if (registered || !configured() || !nyx.isCurrent) return;
    registered = true;
    nyx.extensions.registerSessionLayer(layer);
  };
}
