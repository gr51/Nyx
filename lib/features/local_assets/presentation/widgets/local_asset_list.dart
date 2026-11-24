// 提供本地资源列表占位与导入入口，不扫描路径或枚举文件。
import 'package:material_ui/material_ui.dart';

import 'local_asset_empty_content.dart';

/// Empty local preview: no paths are scanned and no files are enumerated.
class LocalAssetList extends StatelessWidget {
  const LocalAssetList({super.key, required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Semantics(
          header: true,
          child: Text('资源列表', style: Theme.of(context).textTheme.titleSmall),
        ),
        const SizedBox(height: 12),
        const LocalAssetEmptyContent(),
        const SizedBox(height: 20),
        Semantics(
          hint: '将导入请求交给应用；当前不选择文件、不扫描路径',
          child: FilledButton.icon(
            onPressed: onImport,
            icon: const Icon(Icons.file_open_outlined, size: 20),
            label: const Text('选择文件导入'),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '导入入口由应用提供。本页仅保留列表与行结构，不会应用背景。',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
