// 以简洁原生确认对话框展示插件名称、版本变更、体积与声明权限，确认前不发布任何文件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/plugin_package.dart';

final class PluginInstallPreviewDialog extends StatelessWidget {
  const PluginInstallPreviewDialog({
    super.key,
    required this.preview,
    this.previous,
    this.supportsUpgrade = false,
  });

  final PluginInstallPreview preview;
  final PluginInstallation? previous;
  final bool supportsUpgrade;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final manifest = preview.manifest;
    final replacing =
        preview.previousDigest != null &&
        preview.previousDigest != preview.digest;
    final old = previous;
    final comparable = replacing && old?.digest == preview.previousDigest;
    final canUpgrade = comparable && supportsUpgrade;
    final sizeKb = (preview.uncompressedBytes / 1024).toStringAsFixed(1);

    return AlertDialog(
      title: Text(
        replacing
            ? s.text('升级插件', 'Upgrade Plugin')
            : s.text('安装插件', 'Install Plugin'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(manifest.name, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              comparable
                  ? s.text(
                      '版本 ${old!.manifest.version} → ${manifest.version} · ${preview.fileCount} 个文件 ($sizeKb KiB)',
                      'Version ${old.manifest.version} → ${manifest.version} · ${preview.fileCount} files ($sizeKb KiB)',
                    )
                  : s.text(
                      '版本 ${manifest.version} · ${preview.fileCount} 个文件 ($sizeKb KiB)',
                      'Version ${manifest.version} · ${preview.fileCount} files ($sizeKb KiB)',
                    ),
              style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
            ),
            if (manifest.minAppVersion != null) ...[
              const SizedBox(height: 4),
              Text(
                s.text(
                  '最低应用版本 ${manifest.minAppVersion}',
                  'Minimum app version ${manifest.minAppVersion}',
                ),
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ],
            if (manifest.sessionAutoStart) ...[
              const SizedBox(height: 4),
              Text(
                s.text('启用后在聊天会话中自动运行', 'Starts automatically in chat sessions when enabled'),
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ],
            if (manifest.capabilities.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                s.text('所需权限', 'Required Permissions'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: nyx.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final capability in manifest.capabilities)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: nyx.surfaceAlt,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: nyx.border.withValues(alpha: 0.7),
                          width: 0.7,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        child: Text(
                          capability.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: nyx.text,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (replacing && !canUpgrade) ...[
              const SizedBox(height: 12),
              Text(
                s.text('当前无法直接升级，请重新预览后再试。', 'Cannot upgrade directly right now. Please preview again and retry.'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(s.cancel),
        ),
        if (!replacing || canUpgrade)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              replacing
                  ? s.text('确认升级', 'Confirm Upgrade')
                  : s.text('确认安装', 'Confirm Install'),
            ),
          ),
      ],
    );
  }
}
