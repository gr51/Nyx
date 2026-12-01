// 展示待导入资源名称、容量和选择，取消不写入，只有确认才调用原子追加。
import 'package:material_ui/material_ui.dart';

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
  });
  final ResourceCatalogRepository repository;
  final ResourceKind kind;
  final int expectedRevision;
  final int existingCount;
  final List<CatalogResource> drafts;
  final List<String> skipped;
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
    builder: (context, _) => PopScope(
      canPop: !_model.busy,
      child: AlertDialog(
        title: Text('导入${resourceKindTitle(widget.kind)}'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('已选 ${_model.selectedCount} 项 · 可追加 ${_model.room} 项'),
              const SizedBox(height: 8),
              const Text('作为新资源追加，不改变默认或会话选择。'),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _model.drafts.length + widget.skipped.length,
                    itemBuilder: (context, index) {
                      if (index >= _model.drafts.length) {
                        return ListTile(
                          leading: const Icon(Icons.block_outlined),
                          title: Text(
                            widget.skipped[index - _model.drafts.length],
                          ),
                        );
                      }
                      final value = _model.drafts[index];
                      if (value is QuickPhrase) {
                        return Column(
                          children: [
                            CheckboxListTile(
                              title: Text(value.name),
                              subtitle: Text(value.actionName),
                              value: _model.selected(value),
                              onChanged: _model.busy
                                  ? null
                                  : (selected) =>
                                        _model.select(value, selected ?? false),
                            ),
                            ExpansionTile(
                              title: const Text('查看正文'),
                              children: [SelectableText(value.text)],
                            ),
                          ],
                        );
                      }
                      if (value is Preset && value.stSource != null) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CheckboxListTile(
                              title: Text(value.name),
                              value: _model.selected(value),
                              onChanged: _model.busy ? null : (selected) =>
                                  _model.select(value, selected ?? false),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
                        title: Text(value.name),
                        subtitle: switch (_regexProblems[value.id]) {
                          final problem? => Text(
                            regexImportPatternNotice(problem),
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
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _model.busy ? null : () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _model.busy || _model.selectedCount == 0
                ? null
                : () async {
                    if (await _model.confirm() && context.mounted) {
                      Navigator.pop(context, true);
                    }
                  },
            child: const Text('确认导入'),
          ),
        ],
      ),
    ),
  );
}
