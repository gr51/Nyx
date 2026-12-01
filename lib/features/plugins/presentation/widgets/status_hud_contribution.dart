// 将 HUD 插槽委托给独立的 NyxCard 声明式只读原语组件。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/plugin_abi_v2.dart';
import 'nyx_card_native_primitives.dart';

final class StatusHudContribution extends StatelessWidget {
  const StatusHudContribution({
    super.key,
    required this.item,
    required this.icon,
    this.onPressed,
  });

  final PluginSlotContribution item;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (onPressed case final action?) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: action,
          icon: icon,
          label: Text(item.label),
        ),
      );
    }
    return NyxCardNativePrimitive(
      key: ValueKey((item.pluginId, item.contributionId)),
      label: item.label,
      metadata: item.metadata,
    );
  }
}
