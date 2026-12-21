// 展示应用本机存储分类占用，安全清理临时缓存并保留用户数据。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';

class StorageManagementPage extends StatefulWidget {
  const StorageManagementPage({super.key, required this.repository});

  final StorageStatsRepository repository;

  @override
  State<StorageManagementPage> createState() => _StorageManagementPageState();
}

class _StorageManagementPageState extends State<StorageManagementPage> {
  StorageUsageSnapshot? _snapshot;
  bool _loading = true;
  bool _clearing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snapshot = await widget.repository.scan();
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = NyxStrings.tr(
          context,
          '扫描本机存储失败，请重试。',
          'Failed to scan local storage. Please retry.',
        );
      });
    }
  }

  Future<void> _clearCache() async {
    if (_clearing) return;
    setState(() {
      _clearing = true;
      _error = null;
    });
    try {
      await widget.repository.clearTemporaryCache();
      if (!mounted) return;
      await _scan();
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = NyxStrings.tr(
          context,
          '清理缓存失败，请重试。',
          'Failed to clear cache. Please retry.',
        ),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _label(NyxStrings s, StorageCategory category) => switch (category) {
    StorageCategory.sessions => s.text('对话、记忆与变量', 'Chats, Memory & Variables'),
    StorageCategory.charactersAndAvatars => s.text(
      '角色、人设与立绘',
      'Characters, Personas & Portraits',
    ),
    StorageCategory.resourceCatalog => s.text(
      '世界书、预设与正则',
      'Worldbooks, Presets & Regex',
    ),
    StorageCategory.appearanceBackgrounds => s.text(
      '背景与外观素材',
      'Backgrounds & Theme Assets',
    ),
    StorageCategory.plugins => s.text('插件与状态', 'Plugins & State'),
    StorageCategory.trash => s.settingsTrash,
    StorageCategory.temporaryCache => s.text('临时缓存', 'Temporary Cache'),
    StorageCategory.database => s.text(
      '表格、规则与角色卡数据',
      'Tables, Rules & Card Data',
    ),
    StorageCategory.applicationState => s.text(
      '本机设置与用量记录',
      'Local Settings & Usage Logs',
    ),
  };

  IconData _icon(StorageCategory category) => switch (category) {
    StorageCategory.sessions => Icons.chat_bubble_outline_rounded,
    StorageCategory.charactersAndAvatars => Icons.portrait_outlined,
    StorageCategory.resourceCatalog => Icons.auto_stories_outlined,
    StorageCategory.appearanceBackgrounds => Icons.wallpaper_outlined,
    StorageCategory.plugins => Icons.extension_outlined,
    StorageCategory.trash => Icons.delete_outline_rounded,
    StorageCategory.temporaryCache => Icons.cleaning_services_outlined,
    StorageCategory.database => Icons.storage_rounded,
    StorageCategory.applicationState => Icons.settings_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final snapshot = _snapshot;
    return NyxPageScaffold(
      title: s.settingsStorage,
      actions: [
        IconButton(
          tooltip: s.text('重新扫描', 'Rescan'),
          onPressed: _loading || _clearing ? null : _scan,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                if (_error != null) ...[
                  NyxNoticeBanner(
                    message: _error!,
                    actions: [
                      TextButton(onPressed: _scan, child: Text(s.retry)),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (snapshot != null) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final summary = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.text('本机总占用', 'Total Local Storage'),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _formatBytes(snapshot.totalBytes),
                                key: const Key('storage-total-bytes'),
                                style: theme.textTheme.headlineSmall,
                              ),
                            ],
                          );
                          final clearButton = FilledButton.tonalIcon(
                            key: const Key('storage-clear-cache'),
                            onPressed:
                                _clearing ||
                                    (snapshot.clearableCacheBytes == 0 &&
                                        snapshot.clearableCacheFiles == 0)
                                ? null
                                : _clearCache,
                            icon: const Icon(
                              Icons.cleaning_services_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _clearing
                                  ? s.text('清理中…', 'Clearing…')
                                  : s.text('清理缓存', 'Clear Cache'),
                            ),
                          );
                          final stacked =
                              constraints.maxWidth < 280 ||
                              MediaQuery.textScalerOf(context).scale(14) > 20;
                          if (stacked) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                summary,
                                const SizedBox(height: 12),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: clearButton,
                                ),
                              ],
                            );
                          }
                          return Row(
                            spacing: 12,
                            children: [
                              Expanded(child: summary),
                              clearButton,
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        children: [
                          for (final (index, category)
                              in StorageCategory.values.indexed) ...[
                            if (index > 0) const Divider(height: 1),
                            _CategoryUsageRow(
                              icon: _icon(category),
                              label: _label(s, category),
                              usage: snapshot.forCategory(category),
                              totalBytes: snapshot.totalBytes,
                              formatBytes: _formatBytes,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    s.text(
                      '仅清理临时缓存，保留对话、表格、规则、角色卡与创作资产。',
                      'Clears temporary cache only. Keeps chats, tables, rules, characters, and creative assets.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _CategoryUsageRow extends StatelessWidget {
  const _CategoryUsageRow({
    required this.icon,
    required this.label,
    required this.usage,
    required this.totalBytes,
    required this.formatBytes,
  });

  final IconData icon;
  final String label;
  final StorageUsage usage;
  final int totalBytes;
  final String Function(int) formatBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ratio = totalBytes <= 0
        ? 0.0
        : (usage.byteCount / totalBytes).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final sizeText = Text(
                formatBytes(usage.byteCount),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              );
              final stacked =
                  constraints.maxWidth < 240 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21;
              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(icon, size: 18, color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(label, style: theme.textTheme.bodyMedium),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 28),
                      child: sizeText,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Icon(icon, size: 18, color: colors.onSurfaceVariant),
                  const SizedBox(width: 10),
                  Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
                  const SizedBox(width: 12),
                  sizeText,
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: colors.surfaceContainerHighest,
            ),
          ),
        ],
      ),
    );
  }
}
