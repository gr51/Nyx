// 展示四类资源备份与追加恢复，确认前不写目录，始终不改变默认与会话引用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
      final nyx = context.nyx;
      final s = NyxStrings.of(context);
      return NyxPageScaffold(
        title: s.text('资源备份', 'Resource Backup'),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        leading: Icon(
                          Icons.file_upload_outlined,
                          color: nyx.accent,
                        ),
                        title: Text(s.text('导出资源包', 'Export Resource Bundle')),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: nyx.muted,
                        ),
                        onTap: _model.busy ? null : _model.export,
                      ),
                      const Divider(height: 1, indent: 56),
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        leading: Icon(
                          Icons.file_download_outlined,
                          color: nyx.muted,
                        ),
                        title: Text(s.text('导入资源包', 'Import Resource Bundle')),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: nyx.muted,
                        ),
                        onTap: _model.busy ? null : _model.pick,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Text(
                    s.text(
                      '仅包含世界书、预设、正则与快捷短语（不含角色卡与对话记录；全量备份请前往「设置 → 备份与恢复」）。导入仅追加副本，不覆盖现有内容。',
                      'Includes worldbooks, presets, regex rules, and quick phrases only (excludes characters and chats; use Settings → Backup & Restore for a full backup). Importing appends copies without overwriting existing items.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ),
                if (_model.busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: const LinearProgressIndicator(minHeight: 3),
                    ),
                  ),
                if (_model.error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: NyxNoticeBanner(message: error),
                  ),
                if (_model.preview case final preview?) ...[
                  const SizedBox(height: 18),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  s.text('待追加内容', 'Items to Append'),
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                s.text('共 ${preview.resources.length} 项', '${preview.resources.length} total'),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: nyx.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final kind in ResourceKind.values)
                                if (preview.resources.any(
                                  (resource) => resource.kind == kind,
                                ))
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: nyx.surfaceAlt,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${resourceKindTitle(kind, s)} ${preview.resources.where((resource) => resource.kind == kind).length}',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(color: nyx.text),
                                    ),
                                  ),
                            ],
                          ),
                          if (preview.resources.isNotEmpty) ...[
                            const Divider(height: 24),
                            for (final resource in preview.resources)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    Container(
                                      width: 4,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: nyx.accent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        resource.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          const SizedBox(height: 16),
                          Row(
                            spacing: 10,
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _model.busy
                                      ? null
                                      : _model.discard,
                                  child: Text(s.cancel),
                                ),
                              ),
                              Expanded(
                                child: FilledButton(
                                  onPressed: _model.busy
                                      ? null
                                      : _model.confirm,
                                  child: Text(s.text('确认追加', 'Confirm Append')),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
