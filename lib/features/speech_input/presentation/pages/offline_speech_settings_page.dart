// 离线语音输入设置页：允许用户按需下载、切换或删除本地语音识别模型包，无需依赖系统谷歌语音服务。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';

import '../../data/services/offline_speech_model_store.dart';
import '../../domain/models/offline_speech_model.dart';

class OfflineSpeechSettingsPage extends StatefulWidget {
  const OfflineSpeechSettingsPage({super.key});

  @override
  State<OfflineSpeechSettingsPage> createState() =>
      _OfflineSpeechSettingsPageState();
}

class _OfflineSpeechSettingsPageState extends State<OfflineSpeechSettingsPage> {
  final OfflineSpeechModelStore _store = OfflineSpeechModelStore.instance;

  @override
  void initState() {
    super.initState();
    _store.refresh();
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static (String name, String subtitle, String description) _localizedMeta(
    NyxStrings s,
    OfflineSpeechModelSpec spec,
  ) => switch (spec.kind) {
    OfflineSpeechModelKind.streamingZipformer => (
      s.offlineSpeechZipformerName,
      s.offlineSpeechZipformerSubtitle,
      s.offlineSpeechZipformerDesc,
    ),
    OfflineSpeechModelKind.offlineSenseVoice => (
      s.offlineSpeechSenseVoiceName,
      s.offlineSpeechSenseVoiceSubtitle,
      s.offlineSpeechSenseVoiceDesc,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return NyxPageScaffold(
      title: s.settingsOfflineSpeech,
      body: ListenableBuilder(
        listenable: _store,
        builder: (context, _) {
          final activeId = _store.activeModelId;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    s.offlineSpeechIntro,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final spec in offlineSpeechModels) ...[
                Builder(
                  builder: (context) {
                    final (name, subtitle, desc) = _localizedMeta(s, spec);
                    final hasError = _store.errorFor(spec.id) != null;
                    return _ModelCard(
                      name: name,
                      subtitle: subtitle,
                      description: desc,
                      installed: _store.isInstalled(spec.id),
                      active: activeId == spec.id,
                      download: _store.downloadState(spec.id),
                      error: hasError ? s.offlineSpeechDownloadFailed : null,
                      onDownload: () => _store.download(spec),
                      onCancel: () => _store.cancelDownload(spec.id),
                      onSelect: () => _store.setActiveModel(spec.id),
                      onDelete: () => _store.deleteModel(spec.id),
                      formatBytes: _formatBytes,
                    );
                  },
                ),
                const SizedBox(height: 12),
              ],
              if (activeId != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _store.setActiveModel(null),
                    icon: const Icon(Icons.settings_voice_outlined, size: 18),
                    label: Text(s.offlineSpeechUseSystem),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({
    required this.name,
    required this.subtitle,
    required this.description,
    required this.installed,
    required this.active,
    required this.download,
    required this.error,
    required this.onDownload,
    required this.onCancel,
    required this.onSelect,
    required this.onDelete,
    required this.formatBytes,
  });

  final String name;
  final String subtitle;
  final String description;
  final bool installed;
  final bool active;
  final OfflineSpeechDownloadState? download;
  final String? error;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onSelect;
  final VoidCallback onDelete;
  final String Function(int bytes) formatBytes;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final downloading = download != null;
    return Card(
      elevation: 0,
      color: active
          ? colors.primaryContainer.withValues(alpha: 0.35)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: active
              ? colors.primary
              : colors.outlineVariant.withValues(alpha: 0.5),
          width: active ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (active)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      s.offlineSpeechActiveBadge,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onPrimary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            if (downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: download!.progress),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    s.offlineSpeechDownloading(
                      formatBytes(download!.receivedBytes),
                      formatBytes(download!.totalBytes),
                    ),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  TextButton(
                    onPressed: onCancel,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(s.cancel),
                  ),
                ],
              ),
            ] else ...[
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  if (!installed)
                    FilledButton.tonalIcon(
                      onPressed: onDownload,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(s.offlineSpeechDownloadAndEnable),
                    )
                  else ...[
                    if (!active)
                      FilledButton.tonal(
                        onPressed: onSelect,
                        child: Text(s.offlineSpeechEnable),
                      ),
                    if (!active) const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: Text(s.delete),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
