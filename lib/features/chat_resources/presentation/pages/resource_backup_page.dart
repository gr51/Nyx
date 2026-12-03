// 展示四类资源备份与追加恢复，确认前不写目录，始终不改变默认与会话引用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_backup_service.dart';
import '../view_models/resource_backup_view_model.dart';
import '../widgets/resource_form.dart';

class ResourceBackupPage extends StatefulWidget {
  const ResourceBackupPage({super.key, required this.service});
  final ResourceBackupService service;
  @override
  State<ResourceBackupPage> createState() => _ResourceBackupPageState();
}

class _ResourceBackupPageState extends State<ResourceBackupPage> {
  late final _model = ResourceBackupViewModel(widget.service);
  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      return NyxPageScaffold(
        title: '资源备份',
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            FilledButton.icon(
              onPressed: _model.busy ? null : _model.export,
              icon: const Icon(Icons.file_upload_outlined),
              label: const Text('导出资源包'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _model.busy ? null : _model.pick,
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('选择资源包'),
            ),
            if (_model.error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: NyxNoticeBanner(message: error),
              ),
            if (_model.preview case final preview?) ...[
              const SizedBox(height: 20),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('追加恢复', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '作为新副本添加，不覆盖现有资源。导入的正则默认停用。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final kind in ResourceKind.values)
                        if (preview.resources.any(
                          (resource) => resource.kind == kind,
                        ))
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(resourceKindTitle(kind)),
                            trailing: Text(
                              '${preview.resources.where((resource) => resource.kind == kind).length}',
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                      if (preview.resources.isNotEmpty) ...[
                        const Divider(height: 16),
                        for (final resource in preview.resources)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              resource.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                      ],
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            onPressed: _model.busy ? null : _model.confirm,
                            child: const Text('确认追加'),
                          ),
                          TextButton(
                            onPressed: _model.busy ? null : _model.discard,
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_model.busy)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      );
    },
  );
}
