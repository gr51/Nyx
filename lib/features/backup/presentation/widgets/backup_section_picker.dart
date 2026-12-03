// 按分区展示备份选择与占用，复用同一列表表达导出范围和恢复替换范围。
import 'package:material_ui/material_ui.dart';

import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';

String backupSectionLabel(BackupSection section) => switch (section) {
  BackupSection.characters => '角色',
  BackupSection.personas => '人设',
  BackupSection.sessions => '会话',
  BackupSection.resources => '预设、世界书与正则',
  BackupSection.appearance => '外观与背景',
  BackupSection.models => '模型配置',
  BackupSection.plugins => '插件',
  BackupSection.tables => '表格',
  BackupSection.rules => '规则与变量',
  BackupSection.cardStorage => '角色卡数据',
  BackupSection.memory => '记忆与记忆设置',
  BackupSection.globalVariables => '全局变量',
  BackupSection.customStyles => '自定义气泡样式',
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
  Widget build(BuildContext context) => Column(
    children: [
      for (final section in BackupSection.values)
        if (sections.contains(section))
          CheckboxListTile(
            key: ValueKey(section),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(backupSectionLabel(section)),
            subtitle: _usageLabel(context, section),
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

  Widget? _usageLabel(BuildContext context, BackupSection section) {
    final entry = usage.where((item) => item.section == section).firstOrNull;
    if (entry == null) {
      return null;
    }
    final theme = Theme.of(context);
    return Text(
      '${entry.entryCount} 项，${backupByteLabel(entry.byteCount)}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
