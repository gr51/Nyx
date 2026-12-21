// 提供独立设置页面，切换语言、主题模式、沉浸模式、发送键、确认项与性能选项，并协调系统栏外观。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

/// A secondary route; returning keeps the character page and search intact.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.language = defaultAppLanguage,
    this.onLanguageChanged,
    this.saveFailed = false,
    this.onRetrySave,
    this.onOpenKernelDiagnosis,
    this.onOpenBackup,
    this.onOpenTrash,
    this.onOpenStorage,
    this.onOpenUsageStats,
    this.onOpenOfflineSpeech,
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
  final AppLanguage language;
  final ValueChanged<AppLanguage>? onLanguageChanged;

  /// 外观未能写入本机时才显示原因与重试入口，正常保存不提示。
  final bool saveFailed;
  final VoidCallback? onRetrySave;
  final VoidCallback? onOpenKernelDiagnosis;
  final VoidCallback? onOpenBackup;
  final VoidCallback? onOpenTrash;
  final VoidCallback? onOpenStorage;
  final VoidCallback? onOpenUsageStats;
  final VoidCallback? onOpenOfflineSpeech;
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

  static String sendKeyLabel(ChatSendKey key, [NyxStrings? s]) => switch (key) {
    ChatSendKey.newline => s?.settingsSendKeyNewline ?? '回车换行',
    ChatSendKey.enter => s?.settingsSendKeyEnter ?? '回车发送',
  };

  static String languageLabel(AppLanguage lang, NyxStrings s) => switch (lang) {
    AppLanguage.system => s.settingsLanguageSystem,
    AppLanguage.zh => '简体中文',
    AppLanguage.en => 'English',
  };

  Future<void> _pickLanguage(BuildContext context) async {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final picked = await showModalBottomSheet<AppLanguage>(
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
                  child: Text(
                    s.settingsLanguage,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ),
              for (final option in [
                (
                  AppLanguage.system,
                  s.settingsLanguageSystem,
                  s.settingsLanguageSystemDesc,
                ),
                (AppLanguage.zh, '简体中文', 'Simplified Chinese'),
                (AppLanguage.en, 'English', s.text('英语', 'English')),
              ])
                ListTile(
                  key: Key('settings-language-${option.$1.name}'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  selected: language == option.$1,
                  title: Text(option.$2),
                  subtitle: Text(option.$3),
                  trailing: language == option.$1
                      ? Icon(NyxIcons.check, color: colors.primary)
                      : null,
                  onTap: () => Navigator.of(context).pop(option.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != language) onLanguageChanged?.call(picked);
  }

  Future<void> _pickSendKey(BuildContext context) async {
    final s = NyxStrings.of(context);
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
                  child: Text(s.settingsSendKey, style: theme.textTheme.titleSmall),
                ),
              ),
              for (final option in [
                (
                  ChatSendKey.newline,
                  s.settingsSendKeyNewline,
                  s.settingsSendKeyNewlineDesc,
                ),
                (
                  ChatSendKey.enter,
                  s.settingsSendKeyEnter,
                  s.settingsSendKeyEnterDesc,
                ),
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final openTrash =
        onOpenTrash ?? _registeredRoute(context, '/settings/trash');
    final openCrashLogs = _registeredRoute(context, '/settings/crash-logs');

    return NyxPageScaffold(
      title: s.settingsTitle,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListTileTheme(
            data: ListTileTheme.of(context)
                .copyWith(titleAlignment: ListTileTitleAlignment.center),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                if (onLanguageChanged != null ||
                    onImmersiveModeChanged != null ||
                    onCharacterExpressionsChanged != null ||
                    onSendKeyChanged != null ||
                    onSmoothPriorityChanged != null ||
                    saveFailed) ...[
                  _SettingsSectionHeader(title: s.settingsAppearance),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (onLanguageChanged != null) ...[
                          ListTile(
                            key: const Key('settings-language'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.translate_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: Text(s.settingsLanguage),
                            subtitle: Text(languageLabel(language, s)),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: () => _pickLanguage(context),
                          ),
                          if (onImmersiveModeChanged != null ||
                              onCharacterExpressionsChanged != null ||
                              onSendKeyChanged != null ||
                              onSmoothPriorityChanged != null)
                            const Divider(height: 1, indent: 52),
                        ],
                        if (onImmersiveModeChanged != null)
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
                            title: Text(s.settingsImmersiveMode),
                            subtitle: Text(s.settingsImmersiveModeDesc),
                            value: immersiveMode,
                            onChanged: onImmersiveModeChanged,
                          ),
                        if (onImmersiveModeChanged != null &&
                            onCharacterExpressionsChanged != null)
                          const Divider(height: 1, indent: 52),
                        if (onCharacterExpressionsChanged != null)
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
                            title: Text(s.settingsCharacterExpressions),
                            subtitle: Text(s.settingsCharacterExpressionsDesc),
                            value: characterExpressions,
                            onChanged: onCharacterExpressionsChanged,
                          ),
                        if ((onImmersiveModeChanged != null ||
                                onCharacterExpressionsChanged != null) &&
                            onSendKeyChanged != null)
                          const Divider(height: 1, indent: 52),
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
                            title: Text(s.settingsSendKey),
                            subtitle: Text(sendKeyLabel(sendKey, s)),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: () => _pickSendKey(context),
                          ),
                        if ((onImmersiveModeChanged != null ||
                                onCharacterExpressionsChanged != null ||
                                onSendKeyChanged != null) &&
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
                            title: Text(s.settingsSmoothPriority),
                            subtitle: Text(s.settingsSmoothPriorityDesc),
                            value: smoothPriority,
                            onChanged: onSmoothPriorityChanged,
                          ),
                        if (saveFailed)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.settingsSaveFailed,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.error,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: onRetrySave,
                                  child: Text(s.retry),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (onConfirmBeforeSendChanged != null ||
                    onConfirmBeforeRegenerateChanged != null ||
                    onConfirmBeforeDeleteChanged != null) ...[
                  const SizedBox(height: 20),
                  _SettingsSectionHeader(title: s.settingsConfirmations),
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
                            title: Text(s.settingsConfirmSend),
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
                            title: Text(s.settingsConfirmRegenerate),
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
                            title: Text(s.settingsConfirmDelete),
                            value: confirmBeforeDelete,
                            onChanged: onConfirmBeforeDeleteChanged,
                          ),
                      ],
                    ),
                  ),
                ],
                if (onOpenBackup != null ||
                    openTrash != null ||
                    onOpenStorage != null ||
                    onOpenUsageStats != null ||
                    onOpenOfflineSpeech != null) ...[
                  const SizedBox(height: 20),
                  _SettingsSectionHeader(title: s.settingsDataAndTools),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        if (onOpenOfflineSpeech != null) ...[
                          ListTile(
                            key: const Key('settings-offline-speech'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              Icons.mic_none_rounded,
                              color: colors.onSurfaceVariant,
                            ),
                            title: Text(s.settingsOfflineSpeech),
                            subtitle: Text(s.settingsOfflineSpeechSubtitle),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenOfflineSpeech,
                          ),
                          if (onOpenBackup != null ||
                              openTrash != null ||
                              onOpenStorage != null ||
                              onOpenUsageStats != null)
                            const Divider(height: 1, indent: 52),
                        ],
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
                            title: Text(s.settingsBackup),
                            trailing: const Icon(NyxIcons.chevronRight),
                            onTap: onOpenBackup,
                          ),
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
                            title: Text(s.settingsTrash),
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
                            title: Text(s.settingsStorage),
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
                            title: Text(s.settingsUsageStats),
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
                            title: Text(s.settingsOnboarding),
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
                            title: Text(s.settingsKernelDiagnosis),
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
                            title: Text(
                              s.text('崩溃与诊断日志', 'Crash & Diagnostic Logs'),
                            ),
                            subtitle: Text(
                              s.text('查看或导出本机异常记录', 'View or export local error logs'),
                            ),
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
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );
  }
}
