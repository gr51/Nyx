// 编辑一条正则规则：查找与替换、作用范围、进阶设置，并可在示例文本上试用；保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/regex_matcher.dart';
import '../../domain/services/regex_rules.dart';
import '../widgets/regex_rule_draft.dart';
import '../widgets/regex_rule_fields.dart';
import '../widgets/regex_rule_preview.dart';
import '../widgets/resource_form.dart';

class RegexRuleEditorPage extends StatefulWidget {
  const RegexRuleEditorPage({
    super.key,
    this.rule,
    required this.onSave,
    this.matcher,
  });

  /// The rule to change, or null to start a new one.
  final RegexRule? rule;

  /// Stores the rule. Returns null on success, otherwise the reason to show;
  /// the page then stays open with the draft intact.
  final Future<String?> Function(RegexRule rule) onSave;

  /// Tries the rule on a sample; without one the page offers no trial.
  final RegexMatcher? matcher;

  @override
  State<RegexRuleEditorPage> createState() => _RegexRuleEditorPageState();
}

class _RegexRuleEditorPageState extends State<RegexRuleEditorPage>
    with DraftSave {
  final _form = GlobalKey<FormState>();
  late final _draft = RegexRuleDraft(
    widget.rule ?? newRegexRule(newOpaqueId()),
  );

  /// Open from the start when the rule already uses what is in there.
  late bool _advanced =
      _draft.initial.minDepth != null ||
      _draft.initial.maxDepth != null ||
      _draft.initial.trimStrings.isNotEmpty ||
      _draft.initial.literalReplacement ||
      _draft.initial.runOnEdit ||
      _draft.initial.macroMode != RegexMacroMode.none;

  // 离开确认比较原始输入，避免无效深度、名称空白或空剔除行被规则映射吞掉。
  bool get _hasChanges =>
      _draft.choices.value != _draft.initial ||
      _draft.name.text != _draft.initial.name ||
      _draft.pattern.text != _draft.initial.pattern ||
      _draft.replacement.text != _draft.initial.replacement ||
      _draft.trimStrings.text != _draft.initial.trimStrings.join('\n') ||
      _draft.minDepth.text != '${_draft.initial.minDepth ?? ''}' ||
      _draft.maxDepth.text != '${_draft.initial.maxDepth ?? ''}';

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving || !validateAndReveal(context, _form.currentState!)) return;
    final rule = _draft.value;
    final min = rule.minDepth;
    final max = rule.maxDepth;
    if (min != null && max != null && min > max) {
      setState(() => _advanced = true);
      return failSave('最小深度不能大于最大深度。');
    }
    await save(() => widget.onSave(rule));
  }

  void _openPreviewSheet(RegexMatcher matcher) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final viewInsets = MediaQuery.viewInsetsOf(sheetContext).bottom;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + viewInsets),
            child: RegexRulePreview(draft: _draft, matcher: matcher),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => DraftPageScaffold(
    title: widget.rule == null ? '新建正则' : '编辑正则',
    changes: _draft.changes,
    hasChanges: () => _hasChanges,
    busy: saving,
    error: saveError,
    onSave: _save,
    actions: [
      if (widget.matcher case final matcher?)
        TextButton(
          key: const Key('regex-open-preview'),
          onPressed: () => _openPreviewSheet(matcher),
          child: const Text('试一试'),
        ),
    ],
    body: Form(
      key: _form,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: FormScrollView(
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const NyxFieldLabel('名称', required: true),
                  TextFormField(
                    key: const Key('regex-name'),
                    controller: _draft.name,
                    maxLength: ResourceCatalogLimits.name,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: '为这条正则规则命名',
                      counterText: '',
                      errorMaxLines: 2,
                    ),
                    validator: checkResourceName,
                  ),
                  const SizedBox(height: 12),
                  RegexReplaceFields(draft: _draft),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RegexTargetFields(draft: _draft),
                  FoldedFields(
                    toggleKey: const Key('regex-advanced'),
                    title: '进阶设置',
                    open: _advanced,
                    onToggle: () => setState(() => _advanced = !_advanced),
                    child: RegexAdvancedFields(draft: _draft),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
