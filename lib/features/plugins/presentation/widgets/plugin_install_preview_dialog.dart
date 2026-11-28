// 以原生确认对话框展示插件清单、权限和版本指纹，确认前不发布任何文件。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/plugin_capability.dart';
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
    final manifest = preview.manifest;
    final replacing =
        preview.previousDigest != null &&
        preview.previousDigest != preview.digest;
    final old = previous;
    final comparable = replacing && old?.digest == preview.previousDigest;
    final canUpgrade = comparable && supportsUpgrade;
    final added = comparable
        ? manifest.capabilities.difference(old!.grantedCapabilities)
        : const <PluginCapability>{};
    return AlertDialog(
      title: Text(replacing ? '升级插件' : '安装插件'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(manifest.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text('${manifest.id} · ${manifest.version}'),
            if (comparable)
              Text(
                '${old!.manifest.version} → ${manifest.version}'
                ' · ABI ${old.manifest.abiVersion} → ${manifest.abiVersion}',
              ),
            Text(
              'ABI ${manifest.abiVersion} · ${preview.fileCount} 个文件 · ${(preview.uncompressedBytes / 1024).toStringAsFixed(1)} KiB',
            ),
            if (manifest.minAppVersion != null)
              Text('最低应用版本 ${manifest.minAppVersion}'),
            const SizedBox(height: 16),
            Text('所需权限', style: Theme.of(context).textTheme.titleSmall),
            if (manifest.capabilities.isEmpty) const Text('无'),
            for (final capability in manifest.capabilities)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${added.contains(capability) ? '新增 · ' : ''}'
                  '${capability.label}（${capability.id}）',
                ),
              ),
            const SizedBox(height: 16),
            const Text('只安装文件，不会运行插件。'),
            if (replacing)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  canUpgrade ? '保留上一版。升级后需在会话中重新授权。' : '当前无法升级，请重新预览。',
                ),
              ),
            const SizedBox(height: 12),
            Text('入口：${manifest.entry}'),
            const Text('SHA-256'),
            SelectableText(
              preview.digest,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (comparable) ...[
              const SizedBox(height: 8),
              const Text('当前版本 SHA-256'),
              SelectableText(
                old!.digest,
                style: Theme.of(context).textTheme.bodySmall,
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
            child: Text(
              replacing
                  ? (manifest.capabilities.isEmpty ? '确认升级' : '同意权限并升级')
                  : (manifest.capabilities.isEmpty ? '确认安装' : '同意权限并安装'),
            ),
          ),
      ],
    );
  }
}
