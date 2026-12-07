// 以简洁原生确认对话框展示插件名称、版本变更、体积与声明权限，确认前不发布任何文件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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
    final manifest = preview.manifest;
    final replacing =
        preview.previousDigest != null &&
        preview.previousDigest != preview.digest;
    final old = previous;
    final comparable = replacing && old?.digest == preview.previousDigest;
    final canUpgrade = comparable && supportsUpgrade;
    final sizeKb = (preview.uncompressedBytes / 1024).toStringAsFixed(1);

    return AlertDialog(
      title: Text(replacing ? '升级插件' : '安装插件'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(manifest.name, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              comparable
                  ? '版本 ${old!.manifest.version} → ${manifest.version} · ${preview.fileCount} 个文件 ($sizeKb KiB)'
                  : '版本 ${manifest.version} · ${preview.fileCount} 个文件 ($sizeKb KiB)',
              style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
            ),
            if (manifest.minAppVersion != null) ...[
              const SizedBox(height: 4),
              Text(
                '最低应用版本 ${manifest.minAppVersion}',
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ],
            if (manifest.sessionAutoStart) ...[
              const SizedBox(height: 4),
              Text(
                '启用后在聊天会话中自动运行',
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ],
            if (manifest.capabilities.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                '所需权限',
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
                '当前无法直接升级，请重新预览后再试。',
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
          child: const Text('取消'),
        ),
        if (!replacing || canUpgrade)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(replacing ? '确认升级' : '确认安装'),
          ),
      ],
    );
  }
}
