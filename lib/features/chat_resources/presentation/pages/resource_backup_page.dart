// 展示四类资源备份与追加恢复，确认前不写目录，始终不改变默认与会话引用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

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
    builder: (context, _) => NyxPageScaffold(
      title: '资源备份',
      body: ListView(
        padding: const EdgeInsets.all(20),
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
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          if (_model.preview case final preview?) ...[
            const SizedBox(height: 24),
            Text('追加恢复', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text('以新副本追加，不覆盖现有资源或更改默认与会话选择。正则副本保持停用。'),
            for (final kind in ResourceKind.values)
              if (preview.resources.any((resource) => resource.kind == kind))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(resourceKindTitle(kind)),
                  trailing: Text(
                    '${preview.resources.where((resource) => resource.kind == kind).length}',
                  ),
                ),
            for (final resource in preview.resources) Text(resource.name),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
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
          if (_model.busy)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    ),
  );
}
