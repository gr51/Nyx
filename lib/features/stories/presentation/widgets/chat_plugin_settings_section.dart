// 在当前会话插件页展示运行中的插件配置入口，随插件租约变化刷新。
import 'package:material_ui/material_ui.dart';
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
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Semantics(
                header: true,
                child: Text(
                  '插件配置',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ),
            Card(
              clipBehavior: Clip.antiAlias,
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
