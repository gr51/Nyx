// 提供独立设置页面，切换主题模式、沉浸模式、发送键、确认项与性能选项，并协调系统栏外观。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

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
    this.sendKey = defaultChatSendKey,
    this.onSendKeyChanged,
    this.immersiveMode = defaultImmersiveMode,
    this.onImmersiveModeChanged,
    this.confirmBeforeSend = false,
    this.onConfirmBeforeSendChanged,
    this.confirmBeforeRegenerate = false,
    this.onConfirmBeforeRegenerateChanged,
    this.confirmBeforeDelete = true,
    this.onConfirmBeforeDeleteChanged,
    this.smoothPriority = defaultSmoothPriority,
    this.onSmoothPriorityChanged,
    this.characterExpressions = defaultCharacterExpressions,
    this.onCharacterExpressionsChanged,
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
  final ChatSendKey sendKey;

  /// 未装配时不显示发送键设置。
  final ValueChanged<ChatSendKey>? onSendKeyChanged;
  final bool immersiveMode;
  final ValueChanged<bool>? onImmersiveModeChanged;
  final bool confirmBeforeSend;
  final ValueChanged<bool>? onConfirmBeforeSendChanged;
  final bool confirmBeforeRegenerate;
  final ValueChanged<bool>? onConfirmBeforeRegenerateChanged;
  final bool confirmBeforeDelete;
  final ValueChanged<bool>? onConfirmBeforeDeleteChanged;
  final bool smoothPriority;
  final ValueChanged<bool>? onSmoothPriorityChanged;
  final bool characterExpressions;
  final ValueChanged<bool>? onCharacterExpressionsChanged;

  static String sendKeyLabel(ChatSendKey key) => switch (key) {
    ChatSendKey.newline => '回车换行',
    ChatSendKey.enter => '回车发送',
  };

  Future<void> _pickSendKey(BuildContext context) async {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final picked = await showModalBottomSheet<ChatSendKey>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Semantics(
                  header: true,
                  child: Text('发送键', style: theme.textTheme.titleSmall),
                ),
              ),
              for (final option in const [
                (ChatSendKey.newline, '回车换行', '点按发送按钮发送'),
                (ChatSendKey.enter, '回车发送', '回车键直接发送消息'),
              ])
                ListTile(
                  key: Key('settings-send-key-${option.$1.name}'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  selected: sendKey == option.$1,
                  title: Text(option.$2),
                  subtitle: Text(option.$3),
                  trailing: sendKey == option.$1
                      ? Icon(NyxIcons.check, color: colors.primary)
                      : null,
                  onTap: () => Navigator.of(context).pop(option.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != sendKey) onSendKeyChanged?.call(picked);
  }

  // 兼容尚未传入新回调的宿主，仅开放已装配的命名路由。
  VoidCallback? _registeredRoute(BuildContext context, String name) {
    final routes = context.findAncestorWidgetOfExactType<MaterialApp>()?.routes;
    if (routes?.containsKey(name) != true) return null;
    return () => Navigator.of(context).pushNamed(name);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final openTrash =
        onOpenTrash ?? _registeredRoute(context, '/settings/trash');
    final openCrashLogs = _registeredRoute(context, '/settings/crash-logs');

    return NyxPageScaffold(
      title: '设置',
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListTileTheme(
            data: ListTileTheme.of(context)
                .copyWith(titleAlignment: ListTileTitleAlignment.center),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                _SettingsSectionHeader(title: '外观'),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '主题模式',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 8),
                            NyxSegmentedControl<ThemeMode>(
                              segments: const [
                                NyxSegment(
                                  value: ThemeMode.system,
                                  label: '跟随系统',
                                  icon: Icons.brightness_auto_outlined,
                                ),
                                NyxSegment(
                                  value: ThemeMode.light,
                                  label: '浅色',
                                  icon: Icons.light_mode_outlined,
                                ),
                                NyxSegment(
                                  value: ThemeMode.dark,
                                  label: '深色',
                                  icon: Icons.dark_mode_outlined,
                                ),
                              ],
                              selected: themeMode,
                              onChanged: (mode) {
                                if (mode != themeMode) {
                                  onThemeModeChanged(mode);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      if (onImmersiveModeChanged != null) ...[
                        const Divider(height: 1, indent: 52),
                        SwitchListTile(
                          key: const Key('settings-immersive-mode'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          secondary: Icon(
                            Icons.fullscreen_rounded,
                            color: colors.onSurfaceVariant,
                          ),
                          title: const Text('沉浸模式'),
                          subtitle: const Text('聊天时隐藏顶部栏，轻点消息区或上滑显示'),
                          value: immersiveMode,
                          onChanged: onImmersiveModeChanged,
                        ),
                      ],
                      if (onCharacterExpressionsChanged != null) ...[
                        const Divider(height: 1, indent: 52),
                        SwitchListTile(
                          key: const Key('settings-character-expressions'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          secondary: Icon(
                            Icons.face_retouching_natural_outlined,
                            color: colors.onSurfaceVariant,
                          ),
                          title: const Text('角色表情'),
                          subtitle: const Text('舞台立绘随回复情绪切换'),
                          value: characterExpressions,
                          onChanged: onCharacterExpressionsChanged,
                        ),
                      ],
                      if (saveFailed)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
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
                        ),
                    ],
                  ),
                ),
                if (onSendKeyChanged != null ||
                    onSmoothPriorityChanged != null) ...[
                  const SizedBox(height: 20),
                  const _SettingsSectionHeader(title: '交互与性能'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        if (onSendKeyChanged != null)
                          ListTile(
                            key: const Key('settings-send-key'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.keyboard_return_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('发送键'),
                            subtitle: Text(sendKeyLabel(sendKey)),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: () => _pickSendKey(context),
                          ),
                        if (onSendKeyChanged != null &&
                            onSmoothPriorityChanged != null)
                          const Divider(height: 1, indent: 52),
                        if (onSmoothPriorityChanged != null)
                          SwitchListTile(
                            key: const Key('settings-smooth-priority'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            secondary: Icon(
                              Icons.speed_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('流畅优先'),
                            subtitle: const Text('减少动画与模糊效果'),
                            value: smoothPriority,
                            onChanged: onSmoothPriorityChanged,
                          ),
                      ],
                    ),
                  ),
                ],
                if (onConfirmBeforeSendChanged != null ||
                    onConfirmBeforeRegenerateChanged != null ||
                    onConfirmBeforeDeleteChanged != null) ...[
                  const SizedBox(height: 20),
                  const _SettingsSectionHeader(title: '操作确认'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (onConfirmBeforeSendChanged != null)
                          SwitchListTile(
                            key: const Key('settings-confirm-send'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            secondary: Icon(
                              Icons.send_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('发送前确认'),
                            value: confirmBeforeSend,
                            onChanged: onConfirmBeforeSendChanged,
                          ),
                        if (onConfirmBeforeSendChanged != null &&
                            (onConfirmBeforeRegenerateChanged != null ||
                                onConfirmBeforeDeleteChanged != null))
                          const Divider(height: 1, indent: 52),
                        if (onConfirmBeforeRegenerateChanged != null)
                          SwitchListTile(
                            key: const Key('settings-confirm-regenerate'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            secondary: Icon(
                              Icons.refresh_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('重新生成前确认'),
                            value: confirmBeforeRegenerate,
                            onChanged: onConfirmBeforeRegenerateChanged,
                          ),
                        if (onConfirmBeforeRegenerateChanged != null &&
                            onConfirmBeforeDeleteChanged != null)
                          const Divider(height: 1, indent: 52),
                        if (onConfirmBeforeDeleteChanged != null)
                          SwitchListTile(
                            key: const Key('settings-confirm-delete'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            secondary: Icon(
                              Icons.delete_outline_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('删除消息前确认'),
                            value: confirmBeforeDelete,
                            onChanged: onConfirmBeforeDeleteChanged,
                          ),
                      ],
                    ),
                  ),
                ],
                if (_registeredRoute(context, '/model-settings') != null) ...[
                  const SizedBox(height: 20),
                  const _SettingsSectionHeader(title: '模型'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      key: const Key('settings-model'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: Icon(
                        NyxIcons.models,
                        color: colors.onSurfaceVariant,
                      ),
                      title: const Text('模型配置'),
                      subtitle: const Text('连接、路由与上下文预算'),
                      trailing: const Icon(NyxIcons.chevronRight),
                      onTap: _registeredRoute(context, '/model-settings'),
                    ),
                  ),
                ],
                if (onOpenBackup != null ||
                    openTrash != null ||
                    onOpenStorage != null ||
                    onOpenUsageStats != null) ...[
                  const SizedBox(height: 20),
                  const _SettingsSectionHeader(title: '数据与存储'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        if (onOpenBackup != null)
                          ListTile(
                            key: const Key('settings-backup'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.settings_backup_restore_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('备份与恢复'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenBackup,
                          ),
                        if (_registeredRoute(
                              context,
                              '/settings/restore-diagnosis',
                            )
                            case final open?) ...[
                          if (onOpenBackup != null)
                            const Divider(height: 1, indent: 52),
                          ListTile(
                            key: const Key('settings-restore-diagnosis'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.fact_check_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('恢复诊断'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: open,
                          ),
                        ],
                        if (openTrash != null) ...[
                          if (onOpenBackup != null)
                            const Divider(height: 1, indent: 52),
                          ListTile(
                            key: const Key('settings-trash'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.restore_from_trash_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('回收站'),
                            subtitle: const Text('30 天内可恢复已删除项'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: openTrash,
                          ),
                        ],
                        if (onOpenStorage != null) ...[
                          if (onOpenBackup != null || openTrash != null)
                            const Divider(height: 1, indent: 52),
                          ListTile(
                            key: const Key('settings-storage'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.storage_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('存储管理'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenStorage,
                          ),
                        ],
                        if (onOpenUsageStats != null) ...[
                          if (onOpenBackup != null ||
                              openTrash != null ||
                              onOpenStorage != null)
                            const Divider(height: 1, indent: 52),
                          ListTile(
                            key: const Key('settings-usage-stats'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.bar_chart_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('用量统计'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenUsageStats,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (onOpenOnboarding != null ||
                    onOpenKernelDiagnosis != null ||
                    openCrashLogs != null) ...[
                  const SizedBox(height: 20),
                  const _SettingsSectionHeader(title: '支持与诊断'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        if (onOpenOnboarding != null)
                          ListTile(
                            key: const Key('settings-onboarding'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.explore_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('查看新手引导'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenOnboarding,
                          ),
                        if (onOpenOnboarding != null &&
                            onOpenKernelDiagnosis != null)
                          const Divider(height: 1, indent: 52),
                        if (onOpenKernelDiagnosis != null)
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.monitor_heart_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('内核诊断'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenKernelDiagnosis,
                          ),
                        if (openCrashLogs != null) ...[
                          if (onOpenOnboarding != null ||
                              onOpenKernelDiagnosis != null)
                            const Divider(height: 1, indent: 52),
                          ListTile(
                            key: const Key('settings-crash-logs'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.bug_report_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                            title: const Text('崩溃与诊断日志'),
                            subtitle: const Text('查看或导出本机异常记录'),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: openCrashLogs,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                Text(
                  'Nyx 0.1.0',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionHeader extends StatelessWidget {
  const _SettingsSectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
