// 以原生确认对话框展示插件清单、权限和版本指纹，确认前不发布任何文件。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/plugin_package.dart';

final class PluginInstallPreviewDialog extends StatelessWidget {
  const PluginInstallPreviewDialog({super.key, required this.preview});
  final PluginInstallPreview preview;

  @override
  Widget build(BuildContext context) {
    final manifest = preview.manifest;
    final replacing =
        preview.previousDigest != null &&
        preview.previousDigest != preview.digest;
    return AlertDialog(
      title: const Text('安装插件'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(manifest.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text('${manifest.id} · ${manifest.version}'),
            Text(
              'ABI ${manifest.abiVersion} · ${preview.fileCount} 个文件 · ${(preview.uncompressedBytes / 1024).toStringAsFixed(1)} KiB',
            ),
            const SizedBox(height: 16),
            Text('所需权限', style: Theme.of(context).textTheme.titleSmall),
            if (manifest.capabilities.isEmpty) const Text('无'),
            for (final capability in manifest.capabilities)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${capability.label}（${capability.id}）'),
              ),
            const SizedBox(height: 16),
            const Text('只安装文件，不会运行插件。'),
            if (replacing)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('同 ID 插件已安装，请先卸载旧版本。安装新版本后，需要在会话中重新授权。'),
              ),
            const SizedBox(height: 12),
            const Text('SHA-256'),
            SelectableText(
              preview.digest,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        if (!replacing)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(manifest.capabilities.isEmpty ? '确认安装' : '同意权限并安装'),
          ),
      ],
    );
  }
}
