// 在当前会话插件页展示运行中的插件配置入口，随插件租约变化刷新。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

class ChatPluginSettingsSection extends StatelessWidget {
  const ChatPluginSettingsSection({super.key, required this.registry});

  final NyxPluginRuntimeRegistry registry;

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: registry.changes,
    builder: (context, _) {
      if (registry.contributionsFor(PluginSlotId.pluginSettings).isEmpty) {
        return const SizedBox.shrink();
      }
      final nyx = context.nyx;
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Semantics(
                header: true,
                child: Text(
                  NyxStrings.tr(context, '扩展配置', 'Extension settings'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: nyx.muted,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: nyx.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: nyx.border.withValues(alpha: 0.72),
                  width: 0.75,
                ),
              ),
              child: PluginSlotScope(
                registry: registry,
                child: const PluginSlotHost(slot: PluginSlotId.pluginSettings),
              ),
            ),
          ],
        ),
      );
    },
  );
}
