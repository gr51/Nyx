// 展示待导入资源名称、容量和选择，取消不写入，只有确认才调用原子追加。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/regex_rules.dart';
import '../view_models/resource_import_view_model.dart';
import 'preset_compatibility_notice.dart';
import 'regex_labels.dart';
import 'resource_form.dart';

class ResourceImportPreviewDialog extends StatefulWidget {
  const ResourceImportPreviewDialog({
    super.key,
    required this.repository,
    required this.kind,
    required this.expectedRevision,
    required this.existingCount,
    required this.drafts,
    this.skipped = const [],
    this.isCurrent,
  });
  final ResourceCatalogRepository repository;
  final ResourceKind kind;
  final int expectedRevision;
  final int existingCount;
  final List<CatalogResource> drafts;
  final List<String> skipped;
  final bool Function()? isCurrent;
  @override
  State<ResourceImportPreviewDialog> createState() =>
      _ResourceImportPreviewDialogState();
}

class _ResourceImportPreviewDialogState
    extends State<ResourceImportPreviewDialog> {
  late final _model = ResourceImportViewModel(
    repository: widget.repository,
    kind: widget.kind,
    expectedRevision: widget.expectedRevision,
    existingCount: widget.existingCount,
    drafts: widget.drafts,
    isCurrent: widget.isCurrent,
  );
  late final _regexProblems = {
    for (final rule in widget.drafts.whereType<RegexRule>())
      if (rule.pattern.length <= ResourceCatalogLimits.pattern)
        rule.id: diagnoseRegexRulePattern(rule.pattern, rule.macroMode),
  };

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
      final s = NyxStrings.of(context);
      final maxListHeight = (MediaQuery.sizeOf(context).height * 0.45).clamp(
        160.0,
        360.0,
      );
      return PopScope(
        canPop: !_model.busy,
        child: AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          title: Text(
            s.text(
              '导入${resourceKindTitle(widget.kind, s)}',
              'Import ${resourceKindTitle(widget.kind, s)}',
            ),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  s.text('已选 ${_model.selectedCount} 项', '${_model.selectedCount} selected'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  s.text(
                    '作为新资源追加，不改变默认或会话选择。',
                    'Appended as new resources without changing default or session selections.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxListHeight),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _model.drafts.length + widget.skipped.length,
                      itemBuilder: (context, index) {
                        if (index >= _model.drafts.length) {
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.block_outlined),
                            title: Text(
                              widget.skipped[index - _model.drafts.length],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }
                        final value = _model.drafts[index];
                        if (value is QuickPhrase) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  value.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  value.actionName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                value: _model.selected(value),
                                onChanged: _model.busy
                                    ? null
                                    : (selected) => _model.select(
                                        value,
                                        selected ?? false,
                                      ),
                              ),
                              ExpansionTile(
                                tilePadding: EdgeInsets.zero,
                                childrenPadding: const EdgeInsets.only(
                                  bottom: 12,
                                ),
                                expandedAlignment: Alignment.centerLeft,
                                shape: const Border(),
                                collapsedShape: const Border(),
                                title: Text(s.text('查看正文', 'View Content')),
                                children: [SelectableText(value.text)],
                              ),
                            ],
                          );
                        }
                        if (value is Preset &&
                            (value.sourceArchive != null ||
                                value.promptOrders.isNotEmpty)) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  value.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                value: _model.selected(value),
                                onChanged: _model.busy
                                    ? null
                                    : (selected) => _model.select(
                                        value,
                                        selected ?? false,
                                      ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: PresetCompatibilityNotice(
                                  key: ValueKey(value.id),
                                  preset: value,
                                  showOrder: true,
                                ),
                              ),
                            ],
                          );
                        }
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            value.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: switch (_regexProblems[value.id]) {
                            final problem? => Text(
                              regexImportPatternNotice(problem, s),
                            ),
                            null => null,
                          },
                          value: _model.selected(value),
                          onChanged: _model.busy
                              ? null
                              : (selected) =>
                                    _model.select(value, selected ?? false),
                        );
                      },
                    ),
                  ),
                ),
                if (_model.error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(color: colors.error)),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _model.busy
                  ? null
                  : () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: _model.busy || _model.selectedCount == 0
                  ? null
                  : () async {
                      if (await _model.confirm() && context.mounted) {
                        Navigator.pop(context, true);
                      }
                    },
              child: Text(s.text('确认导入', 'Confirm Import')),
            ),
          ],
        ),
      );
    },
  );
}
