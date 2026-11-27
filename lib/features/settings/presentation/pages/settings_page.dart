// 提供独立设置页面，切换主题模式并协调系统栏外观。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A secondary route; returning keeps the character page and search intact.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.saveFailed = false,
    this.onRetrySave,
    this.onOpenKernelDiagnosis,
    this.onOpenBackup,
    this.onOpenTrash,
    this.onOpenStorage,
    this.onOpenUsageStats,
    this.onOpenOnboarding,
    this.onOpenCompatibilityMatrix,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  /// 外观未能写入本机时才显示原因与重试入口，正常保存不提示。
  final bool saveFailed;
  final VoidCallback? onRetrySave;
  final VoidCallback? onOpenKernelDiagnosis;
  final VoidCallback? onOpenBackup;
  final VoidCallback? onOpenTrash;
  final VoidCallback? onOpenStorage;
  final VoidCallback? onOpenUsageStats;
  final VoidCallback? onOpenOnboarding;
  final VoidCallback? onOpenCompatibilityMatrix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          (theme.brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
      child: Scaffold(
        appBar: AppBar(title: const Text('设置')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                    child: Semantics(
                      header: true,
                      child: Text('外观', style: theme.textTheme.titleMedium),
                    ),
                  ),
                  RadioGroup<ThemeMode>(
                    groupValue: themeMode,
                    onChanged: (mode) {
                      if (mode != null && mode != themeMode) {
                        onThemeModeChanged(mode);
                      }
                    },
                    child: Column(
                      children: [
                        for (final option in const [
                          (
                            ThemeMode.system,
                            '跟随系统',
                            Icons.brightness_auto_outlined,
                          ),
                          (ThemeMode.light, '浅色', Icons.light_mode_outlined),
                          (ThemeMode.dark, '深色', Icons.dark_mode_outlined),
                        ])
                          RadioListTile<ThemeMode>(
                            value: option.$1,
                            selected: themeMode == option.$1,
                            activeColor: colors.primary,
                            selectedTileColor: Colors.transparent,
                            controlAffinity: ListTileControlAffinity.trailing,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 4,
                            ),
                            secondary: ExcludeSemantics(
                              child: Icon(
                                option.$3,
                                color: themeMode == option.$1
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                            title: Text(
                              option.$2,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (saveFailed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 8, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '外观未能保存',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.error,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: onRetrySave,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    )
                  else
                    const SizedBox(height: 12),
                ],
              ),
            ),
            if (onOpenBackup != null ||
                onOpenTrash != null ||
                onOpenStorage != null ||
                onOpenUsageStats != null) ...[
              const SizedBox(height: 20),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    if (onOpenBackup != null)
                      ListTile(
                        key: const Key('settings-backup'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        leading: Icon(
                          Icons.settings_backup_restore_outlined,
                          color: colors.onSurfaceVariant,
                        ),
                        title: const Text('备份与恢复'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: onOpenBackup,
                      ),
                    if (onOpenTrash != null) ...[
                      if (onOpenBackup != null) const Divider(height: 1),
                      ListTile(
                        key: const Key('settings-trash'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        leading: Icon(
                          Icons.delete_outline_rounded,
                          color: colors.onSurfaceVariant,
                        ),
                        title: const Text('回收站'),
                        subtitle: const Text('30 天内可恢复已删除项'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: onOpenTrash,
                      ),
                    ],
                    if (onOpenStorage != null) ...[
                      if (onOpenBackup != null || onOpenTrash != null)
                        const Divider(height: 1),
                      ListTile(
                        key: const Key('settings-storage'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        leading: Icon(
                          Icons.storage_outlined,
                          color: colors.onSurfaceVariant,
                        ),
                        title: const Text('存储管理'),
                        subtitle: const Text('分类查看空间占用与清理缓存'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: onOpenStorage,
                      ),
                    ],
                    if (onOpenUsageStats != null) ...[
                      if (onOpenBackup != null ||
                          onOpenTrash != null ||
                          onOpenStorage != null)
                        const Divider(height: 1),
                      ListTile(
                        key: const Key('settings-usage-stats'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        leading: Icon(
                          Icons.bar_chart_rounded,
                          color: colors.onSurfaceVariant,
                        ),
                        title: const Text('用量统计'),
                        subtitle: const Text('本机请求次数与估算 Token 趋势'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: onOpenUsageStats,
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  if (onOpenOnboarding != null) ...[
                    ListTile(
                      key: const Key('settings-onboarding'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      leading: Icon(
                        Icons.explore_outlined,
                        color: colors.onSurfaceVariant,
                      ),
                      title: const Text('查看新手引导'),
                      subtitle: const Text('分步检查角色与模型配置'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: onOpenOnboarding,
                    ),
                    const Divider(height: 1),
                  ],
                  if (onOpenCompatibilityMatrix != null) ...[
                    ListTile(
                      key: const Key('settings-compat-matrix'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      leading: Icon(
                        Icons.verified_outlined,
                        color: colors.onSurfaceVariant,
                      ),
                      title: const Text('兼容矩阵与许可'),
                      subtitle: const Text('已验证插件组合、基准比对与许可清单'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: onOpenCompatibilityMatrix,
                    ),
                    const Divider(height: 1),
                  ],
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    leading: Icon(
                      Icons.memory_outlined,
                      color: colors.onSurfaceVariant,
                    ),
                    title: const Text('内核诊断'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpenKernelDiagnosis,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Nyx · 版本 0.1.0（构建 1）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
