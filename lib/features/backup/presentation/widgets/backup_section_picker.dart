// 按分区展示备份选择与占用，复用同一列表表达导出范围和恢复替换范围。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';

String backupSectionLabel(BackupSection section, {NyxStrings? strings}) =>
    switch (section) {
      BackupSection.characters => strings?.text('角色', 'Characters') ?? '角色',
      BackupSection.personas => strings?.text('人设', 'Personas') ?? '人设',
      BackupSection.sessions => strings?.text('会话', 'Chats') ?? '会话',
      BackupSection.resources =>
        strings?.text('预设、世界书与正则', 'Presets, Worldbooks & Regex') ??
            '预设、世界书与正则',
      BackupSection.appearance =>
        strings?.text('外观与背景', 'Appearance & Backgrounds') ?? '外观与背景',
      BackupSection.models => strings?.text('模型配置', 'Model Configs') ?? '模型配置',
      BackupSection.plugins => strings?.text('插件', 'Plugins') ?? '插件',
      BackupSection.tables => strings?.text('表格', 'Tables') ?? '表格',
      BackupSection.rules =>
        strings?.text('规则与变量', 'Rules & Variables') ?? '规则与变量',
      BackupSection.cardStorage =>
        strings?.text('角色卡数据', 'Character Card Data') ?? '角色卡数据',
      BackupSection.memory =>
        strings?.text('记忆与记忆设置', 'Memory & Memory Settings') ?? '记忆与记忆设置',
      BackupSection.globalVariables =>
        strings?.text('全局变量', 'Global Variables') ?? '全局变量',
      BackupSection.customStyles =>
        strings?.text('自定义气泡样式', 'Custom Bubble Styles') ?? '自定义气泡样式',
    };

String backupByteLabel(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class BackupSectionPicker extends StatelessWidget {
  const BackupSectionPicker({
    super.key,
    required this.sections,
    required this.selected,
    required this.usage,
    required this.onChanged,
    this.enabled = true,
  });

  final Set<BackupSection> sections;
  final Set<BackupSection> selected;
  final List<BackupSectionUsage> usage;
  final ValueChanged<Set<BackupSection>> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      children: [
        for (final section in BackupSection.values)
          if (sections.contains(section))
            CheckboxListTile(
              key: ValueKey(section),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(backupSectionLabel(section, strings: s)),
              subtitle: _usageLabel(context, s, section),
              value: selected.contains(section),
              onChanged: !enabled
                  ? null
                  : (checked) {
                      final next = {...selected};
                      if (checked == true) {
                        next.add(section);
                      } else {
                        next.remove(section);
                      }
                      onChanged(next);
                    },
            ),
      ],
    );
  }

  Widget? _usageLabel(
    BuildContext context,
    NyxStrings s,
    BackupSection section,
  ) {
    final entry = usage.where((item) => item.section == section).firstOrNull;
    if (entry == null) {
      return null;
    }
    final theme = Theme.of(context);
    return Text(
      s.isEnglish
          ? '${entry.entryCount} ${entry.entryCount == 1 ? 'item' : 'items'}, ${backupByteLabel(entry.byteCount)}'
          : '${entry.entryCount} 项，${backupByteLabel(entry.byteCount)}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
