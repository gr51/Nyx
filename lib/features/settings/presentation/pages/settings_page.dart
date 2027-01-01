// 提供独立设置页面，切换语言、主题模式、沉浸模式、发送键、确认项与性能选项，并协调系统栏外观。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/services/app_update_checker.dart';
import '../../domain/services/app_update_downloader.dart';
import '../../domain/services/app_update_installer.dart';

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
    this.onCheckUpdate,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final AppLanguage language;
  final ValueChanged<AppLanguage>? onLanguageChanged;

  /// 外观未能写入本机时才显示原因与重试入口，正常保存不提示。
  final bool saveFailed;
  final VoidCallback? onRetrySave;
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
  final VoidCallback? onCheckUpdate;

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
                        if (openCrashLogs != null) ...[
                          if (onOpenOnboarding != null)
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
                Align(
                  alignment: Alignment.center,
                  child: _UpdateCheckEntry(onCheckUpdate: onCheckUpdate),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateCheckEntry extends StatefulWidget {
  const _UpdateCheckEntry({this.onCheckUpdate});

  final VoidCallback? onCheckUpdate;

  @override
  State<_UpdateCheckEntry> createState() => _UpdateCheckEntryState();
}

class _UpdateCheckEntryState extends State<_UpdateCheckEntry> {
  final _downloader = AppUpdateDownloader();
  Future<AppUpdateInfo>? _future;
  late final Future<AppInstalledVersion?> _installedVersion =
      AppUpdateInstaller.installedVersion().catchError((Object _) => null);
  bool _visible = false;
  bool _downloading = false;
  bool _installing = false;
  AppUpdateDownloadProgress _progress = const AppUpdateDownloadProgress();
  String? _downloadedPath;
  String? _actionError;
  int _operation = 0;

  void _check() {
    if (widget.onCheckUpdate != null) {
      widget.onCheckUpdate!();
      return;
    }
    _operation++;
    _downloader.cancel();
    final checkFuture = AppUpdateChecker.check();
    setState(() {
      _visible = true;
      _future = checkFuture;
      _downloading = false;
      _installing = false;
      _progress = const AppUpdateDownloadProgress();
      _downloadedPath = null;
      _actionError = null;
    });
    _revealCard();
    checkFuture.whenComplete(_revealCard);
  }

  void _revealCard() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_visible) return;
      Scrollable.ensureVisible(
        context,
        alignment: 1.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _hide() {
    _operation++;
    _downloader.cancel();
    setState(() {
      _visible = false;
      _future = null;
      _downloading = false;
      _installing = false;
      _downloadedPath = null;
      _actionError = null;
    });
  }

  Future<void> _startDownload(AppUpdateInfo info) async {
    if (_downloading || _installing) return;
    final url = info.apkDownloadUrl;
    final expectedSha256 = info.apkSha256;
    final expectedSize = info.apkSize;
    if (url == null || expectedSha256 == null || expectedSize == null) {
      return;
    }
    final operation = ++_operation;
    setState(() {
      _downloading = true;
      _actionError = null;
      _progress = const AppUpdateDownloadProgress();
    });
    try {
      final file = await _downloader.download(
        url,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
        onProgress: (progress) {
          if (!mounted || operation != _operation) return;
          setState(() => _progress = progress);
        },
      );
      if (!mounted || operation != _operation) return;
      setState(() {
        _downloading = false;
        _downloadedPath = file.path;
      });
      await _install(file.path, expectedVersion: info.latestVersion);
    } on AppUpdateDownloadException catch (error) {
      if (!mounted || operation != _operation) return;
      setState(() {
        _downloading = false;
        _actionError = error.message;
      });
      _revealCard();
    }
  }

  Future<void> _install(String path, {required String expectedVersion}) async {
    final operation = _operation;
    bool canLaunch() =>
        mounted &&
        operation == _operation &&
        ModalRoute.isCurrentOf(context) == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (_installing || !canLaunch()) return;
    setState(() {
      _installing = true;
      _actionError = null;
    });
    try {
      final launched = await AppUpdateInstaller.install(
        path,
        expectedVersion: expectedVersion,
        canLaunch: canLaunch,
      );
      if (!launched && mounted && operation == _operation) {
        setState(() => _installing = false);
      }
    } on AppUpdateInstallException catch (error) {
      if (!mounted || operation != _operation) return;
      setState(() {
        _installing = false;
        _actionError = error.message;
        if (error.code == 'invalid_apk' || error.code == 'not_found') {
          _downloadedPath = null;
        }
      });
      _revealCard();
      return;
    }
    if (mounted && operation == _operation) {
      setState(() => _installing = false);
    }
  }

  @override
  void dispose() {
    _operation++;
    _downloader.cancel();
    super.dispose();
  }

  static String _plainReleaseNotes(String raw) {
    final lines = raw.split(RegExp(r'\r?\n')).map((line) {
      var text = line.trim();
      text = text.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
      text = text.replaceFirst(RegExp(r'^[-*+]\s+'), '· ');
      text = text.replaceFirst(RegExp(r'^\d+\.\s+'), '· ');
      text = text.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (match) => match[1]!);
      text = text.replaceAllMapped(RegExp(r'__(.+?)__'), (match) => match[1]!);
      text = text.replaceAllMapped(RegExp(r'`([^`]*)`'), (match) => match[1]!);
      text = text.replaceAllMapped(
        RegExp(r'\[(.*?)\]\(.*?\)'),
        (match) => match[1]!,
      );
      return text;
    });
    final cleaned = <String>[];
    var previousBlank = true;
    for (final line in lines) {
      if (line.isEmpty) {
        if (!previousBlank) {
          cleaned.add('');
        }
        previousBlank = true;
      } else {
        cleaned.add(line);
        previousBlank = false;
      }
    }
    while (cleaned.isNotEmpty && cleaned.last.isEmpty) {
      cleaned.removeLast();
    }
    return cleaned.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (!_visible) {
      return TextButton.icon(
        onPressed: _check,
        icon: Icon(
          Icons.system_update_alt_rounded,
          size: 16,
          color: colors.onSurfaceVariant,
        ),
        label: FutureBuilder<AppInstalledVersion?>(
          future: _installedVersion,
          builder: (context, snapshot) {
            final name = snapshot.hasData ? 'Nyx ${snapshot.data!.name}' : 'Nyx';
            return Text(
              s.text('$name · 检测更新', '$name · Check for updates'),
              style: theme.textTheme.bodySmall,
            );
          },
        ),
        style: TextButton.styleFrom(
          foregroundColor: colors.onSurfaceVariant,
          textStyle: theme.textTheme.bodySmall,
        ),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<AppUpdateInfo>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      s.text('正在检测更新…', 'Checking for updates…'),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: _hide,
                    child: Text(s.text('取消', 'Cancel')),
                  ),
                ],
              );
            }
            if (snapshot.hasError) {
              final message = snapshot.error is AppUpdateCheckException
                  ? (snapshot.error! as AppUpdateCheckException).message
                  : s.text(
                      '检查更新失败，请稍后重试',
                      'Update check failed. Please try again later.',
                    );
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        color: colors.error,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          message,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _hide,
                        child: Text(s.text('关闭', 'Close')),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _check,
                        child: Text(s.text('重试', 'Retry')),
                      ),
                    ],
                  ),
                ],
              );
            }
            final info = snapshot.data!;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      info.updateAvailable
                          ? Icons.system_update_alt_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 20,
                      color: info.updateAvailable
                          ? colors.primary
                          : colors.tertiary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            info.updateAvailable
                                ? s.text(
                                    '发现新版本 ${info.latestVersion}',
                                    'New version ${info.latestVersion} available',
                                  )
                                : s.text(
                                    '当前已是最新版本',
                                    'You are on the latest version',
                                  ),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.text(
                              '当前版本 ${info.currentVersion}',
                              'Current version ${info.currentVersion}',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: _hide,
                      child: Text(s.text('关闭', 'Close')),
                    ),
                  ],
                ),
                if (info.releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: SingleChildScrollView(
                      child: Text(
                        _plainReleaseNotes(info.releaseNotes),
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                      ),
                    ),
                  ),
                ],
                if (info.updateAvailable) ...[
                  const SizedBox(height: 12),
                  if (_downloading) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _progress.fraction,
                        minHeight: 6,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _progress.fraction != null
                          ? s.text(
                              '正在下载 ${(_progress.fraction! * 100).toStringAsFixed(0)}%',
                              'Downloading ${(_progress.fraction! * 100).toStringAsFixed(0)}%',
                            )
                          : s.text('正在下载…', 'Downloading…'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ] else if (_downloadedPath != null) ...[
                    FilledButton.icon(
                      onPressed: _installing
                          ? null
                          : () => _install(
                              _downloadedPath!,
                              expectedVersion: info.latestVersion,
                            ),
                      icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                      label: Text(
                        _installing
                            ? s.text('正在准备安装…', 'Preparing installation…')
                            : s.text('立即安装', 'Install now'),
                      ),
                    ),
                  ] else if (info.apkDownloadUrl != null) ...[
                    FilledButton.icon(
                      onPressed: () => _startDownload(info),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(s.text('应用内更新', 'Update in app')),
                    ),
                  ] else ...[
                    FilledButton(
                      onPressed: () async {
                        final uri = Uri.tryParse(info.releaseUrl);
                        if (uri != null) {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                      child: Text(s.text('前往下载', 'Download')),
                    ),
                  ],
                  if (_actionError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _actionError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: () async {
                        final uri = Uri.tryParse(info.releaseUrl);
                        if (uri != null) {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                      child: Text(s.text('改用浏览器下载', 'Download in browser')),
                    ),
                  ],
                ],
              ],
            );
          },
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
