// 在工坊展示分组原生插件目录与预览入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../data/repositories/builtin_plugin_preferences.dart';
import '../../domain/models/plugin_abi_v2.dart';
import '../../domain/services/builtin_native_plugin_catalog.dart';

class PluginCenterOverview extends StatelessWidget {
  const PluginCenterOverview({super.key, this.builtinPlugins});

  final BuiltinPluginPreferencesController? builtinPlugins;

  void _preview(BuildContext context, BuiltinNativePluginEntry entry) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.manifest.name),
        scrollable: true,
        content: SizedBox(
          width: 520,
          child: _BuiltinPluginPreview(entry: entry),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = builtinPlugins;
    if (controller == null) {
      return _buildContent(context, null);
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _buildContent(context, controller),
    );
  }

  Widget _buildContent(
    BuildContext context,
    BuiltinPluginPreferencesController? controller,
  ) {
    final colors = Theme.of(context).colorScheme;
    final nyx = context.nyx;
    final entries =
        controller?.catalog.entries ?? const <BuiltinNativePluginEntry>[];
    if (entries.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PluginCenterSectionHeading(
          title: 'Nyx 原生插件',
          trailingLabel: '内置能力',
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (index, entry) in entries.indexed) ...[
                if (index > 0) const Divider(height: 1, indent: 64),
                ListTile(
                  key: ValueKey('builtin-native-${entry.id}'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  minLeadingWidth: 40,
                  horizontalTitleGap: 12,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      entry.id == 'sample-table-tracker'
                          ? Icons.table_chart_outlined
                          : Icons.auto_awesome_outlined,
                      size: 21,
                      color: nyx.muted,
                    ),
                  ),
                  title: Text(
                    entry.manifest.name,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    entry.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: nyx.muted, height: 1.4),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: '${entry.manifest.name} · 能力与设置',
                        child: TextButton(
                          key: ValueKey('builtin-native-preview-${entry.id}'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _preview(context, entry),
                          child: const Text('预览'),
                        ),
                      ),
                      if (controller != null)
                        Switch.adaptive(
                          key: ValueKey('builtin-native-toggle-${entry.id}'),
                          value: controller.isEnabled(entry.id),
                          onChanged: (value) =>
                              controller.setEnabled(entry.id, value),
                        ),
                    ],
                  ),
                  onTap: () => _preview(context, entry),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PluginCenterSectionHeading extends StatelessWidget {
  const _PluginCenterSectionHeading({required this.title, this.trailingLabel});

  final String title;
  final String? trailingLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: nyx.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (trailingLabel != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: nyx.border.withValues(alpha: 0.8),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      trailingLabel!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: nyx.muted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BuiltinPluginPreview extends StatelessWidget {
  const _BuiltinPluginPreview({required this.entry});

  final BuiltinNativePluginEntry entry;

  @override
  Widget build(BuildContext context) {
    final manifest = entry.manifest;
    final contributions = manifest.contributions;
    final titleStyle = Theme.of(context).textTheme.titleSmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(entry.summary),
        const SizedBox(height: 8),
        Text('对应工作流：${entry.replacesStWorkflow}'),
        Text('${entry.id} · ${manifest.version} · ABI v${manifest.abiVersion}'),
        const Divider(height: 24),
        Text('权限声明', style: titleStyle),
        Wrap(
          spacing: 4,
          children: [
            for (final permission in contributions.permissions)
              Chip(label: Text(permission)),
          ],
        ),
        const SizedBox(height: 8),
        Text('界面槽位', style: titleStyle),
        Text(contributions.slots.map((slot) => slot.id).join('、')),
        const Divider(height: 24),
        Text('设置预览', style: titleStyle),
        const Text('仅预览默认值；实际设置在当前会话中调整。'),
        for (final field in contributions.settingsSchema)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(field.label, style: titleStyle),
                if (field.description != null) Text(field.description!),
                Text(
                  '${_typeLabel(field.type)} · 默认：${_defaultLabel(field.defaultValue)}',
                ),
                if (field.options.isNotEmpty)
                  Text('选项：${field.options.join('、')}'),
                if (field.min != null || field.max != null)
                  Text('范围：${field.min ?? '不限'} ～ ${field.max ?? '不限'}'),
              ],
            ),
          ),
      ],
    );
  }

  static String _defaultLabel(Object? value) => switch (value) {
    true => '开启',
    false => '关闭',
    null => '未设置',
    _ => value.toString(),
  };

  static String _typeLabel(PluginSettingFieldType type) => switch (type) {
    PluginSettingFieldType.toggle => '开关',
    PluginSettingFieldType.text => '文本',
    PluginSettingFieldType.number => '数字',
    PluginSettingFieldType.select => '选项',
    PluginSettingFieldType.slider => '滑块',
  };
}
