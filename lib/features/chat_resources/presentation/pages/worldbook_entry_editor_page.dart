// 以双标签页（基础 / 位置与进阶）编辑世界书词条；改动随世界书一起保存。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/worldbook_entry.dart';
import '../widgets/item_edit.dart';
import '../widgets/worldbook_compatibility_notice.dart';
import '../widgets/worldbook_entry_draft.dart';
import '../widgets/worldbook_entry_fields.dart';
import '../widgets/worldbook_labels.dart';
import '../widgets/macro_insertion_button.dart';

final _controls = RegExp(r'[\x00-\x1f\x7f]');

enum _WorldbookEntryTab { basic, advanced }

/// Pops with an [ItemEdit] of the entry, or nothing when left unchanged.
class WorldbookEntryEditorPage extends StatefulWidget {
  const WorldbookEntryEditorPage({
    super.key,
    required this.entry,
    this.isNew = false,
    this.contentLimit = ResourceCatalogLimits.entryContent,
  });

  final WorldbookEntry entry;

  /// An entry that is not in the worldbook yet, so there is none to delete.
  final bool isNew;
  final int contentLimit;

  @override
  State<WorldbookEntryEditorPage> createState() =>
      _WorldbookEntryEditorPageState();
}

class _WorldbookEntryEditorPageState extends State<WorldbookEntryEditorPage> {
  final _form = GlobalKey<FormState>();
  final _contentFocus = FocusNode();
  late final _draft = WorldbookEntryDraft(widget.entry);
  var _tab = _WorldbookEntryTab.basic;

  /// Open from the start when the entry already uses what is in there.
  late bool _advanced = _usesAdvanced(widget.entry);

  static bool _usesAdvanced(WorldbookEntry entry) =>
      entry.scanDepth != null ||
      entry.caseSensitive != null ||
      entry.matchWholeWords != null ||
      entry.excludeRecursion ||
      entry.preventRecursion ||
      entry.delayUntilRecursion ||
      entry.sticky != null ||
      entry.cooldown != null ||
      entry.delay != null ||
      entry.ignoreBudget ||
      entry.compatibility.matchSources.isNotEmpty ||
      entry.group.isNotEmpty;

  @override
  void dispose() {
    _contentFocus.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _done() {
    final content = _draft.content.text;
    final basicInvalid =
        content.trim().isEmpty ||
        content.length > widget.contentLimit ||
        content.contains('\u0000') ||
        _draft.name.text.contains(_controls);
    if (basicInvalid && _tab != _WorldbookEntryTab.basic) {
      setState(() => _tab = _WorldbookEntryTab.basic);
    }
    if (!validateAndReveal(context, _form.currentState!)) return;
    Navigator.of(context).pop(ItemChanged(_draft.value));
  }

  Future<void> _remove() async {
    final s = NyxStrings.of(context);
    if (!await confirmDelete(
      context,
      worldbookEntryTitle(widget.entry, s),
      message: s.text('保存世界书后生效。', 'Takes effect after saving the worldbook.'),
    )) {
      return;
    }
    if (mounted) Navigator.of(context).pop(const ItemRemoved<WorldbookEntry>());
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    return DraftPageScaffold(
      title: widget.isNew
          ? s.text('添加词条', 'Add Entry')
          : s.text('编辑词条', 'Edit Entry'),
      changes: _draft.changes,
      hasChanges: () => _draft.value != _draft.initial,
      onSave: _done,
      saveLabel: s.text('完成', 'Done'),
      actions: [
        if (!widget.isNew)
          IconButton(
            tooltip: s.delete,
            onPressed: _remove,
            icon: const Icon(Icons.delete_outline),
          ),
      ],
      body: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: NyxSegmentedControl<_WorldbookEntryTab>(
                compact: true,
                segments: [
                  NyxSegment(
                    value: _WorldbookEntryTab.basic,
                    label: s.text('内容与触发', 'Content & Trigger'),
                  ),
                  NyxSegment(
                    value: _WorldbookEntryTab.advanced,
                    label: s.text('位置与进阶', 'Position & Advanced'),
                  ),
                ],
                selected: _tab,
                onChanged: (next) => setState(() => _tab = next),
              ),
            ),
            Divider(
              height: 1,
              thickness: 0.6,
              color: nyx.border.withValues(alpha: 0.55),
            ),
            Expanded(
              child: IndexedStack(
                index: _tab.index,
                children: [
                  FormScrollView(
                    children: [
                      ValueListenableBuilder(
                        valueListenable: _draft.choices,
                        builder: (context, entry, _) =>
                            WorldbookCompatibilityNotice(entry: entry),
                      ),
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ValueListenableBuilder(
                                valueListenable: _draft.choices,
                                builder: (context, entry, _) => SwitchListTile(
                                  key: const Key('worldbook-entry-enabled'),
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(s.text('启用词条', 'Enable Entry')),
                                  value: entry.enabled,
                                  onChanged: (enabled) => _draft.choose(
                                    (entry) => entry.copyWith(enabled: enabled),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                key: const Key('worldbook-entry-name'),
                                controller: _draft.name,
                                maxLength: ResourceCatalogLimits.name,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: s.text('名称', 'Name'),
                                  floatingLabelBehavior:
                                      FloatingLabelBehavior.always,
                                  helperText: s.text('只用于列表，不发送', 'List display only; not sent to model'),
                                  helperMaxLines: 2,
                                  errorMaxLines: 2,
                                  counterText: '',
                                ),
                                validator: (value) =>
                                    (value ?? '').contains(_controls)
                                    ? s.text('名称包含无效字符', 'Name contains invalid characters')
                                    : null,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                key: const Key('worldbook-entry-content'),
                                controller: _draft.content,
                                focusNode: _contentFocus,
                                minLines: 3,
                                maxLines: 9,
                                maxLength: widget.contentLimit == 0
                                    ? null
                                    : widget.contentLimit,
                                maxLengthEnforcement: MaxLengthEnforcement.none,
                                keyboardType: TextInputType.multiline,
                                decoration: InputDecoration(
                                  label: Text(
                                    s.text('正文 *', 'Content *'),
                                    semanticsLabel: s.text('正文，必填', 'Content, required'),
                                  ),
                                  floatingLabelBehavior:
                                      FloatingLabelBehavior.always,
                                  alignLabelWithHint: true,
                                  hintText: s.text('触发时注入到对话中的世界设定内容…', 'World info injected when triggered…'),
                                  errorMaxLines: 2,
                                  counterText: '',
                                ),
                                validator: (value) {
                                  final text = value ?? '';
                                  if (text.trim().isEmpty) {
                                    return s.text('请填写正文', 'Please enter content');
                                  }
                                  if (text.length > widget.contentLimit) {
                                    return s.text(
                                      '正文最多 ${widget.contentLimit} 个字符（受世界书总长度限制）',
                                      'Up to ${widget.contentLimit} characters (worldbook size limit)',
                                    );
                                  }
                                  return text.contains('\u0000')
                                      ? s.text('正文包含无效字符', 'Content contains invalid characters')
                                      : null;
                                },
                              ),
                              const SizedBox(height: 6),
                              MacroInsertionButton(
                                controller: _draft.content,
                                focusNode: _contentFocus,
                                maxLength: widget.contentLimit,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: WorldbookTriggerFields(draft: _draft),
                        ),
                      ),
                    ],
                  ),
                  FormScrollView(
                    children: [
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: WorldbookPlacementFields(draft: _draft),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: FoldedFields(
                            toggleKey: const Key('worldbook-entry-advanced'),
                            title: s.text('进阶匹配、节奏与分组', 'Advanced Matching, Timing & Groups'),
                            open: _advanced,
                            onToggle: () =>
                                setState(() => _advanced = !_advanced),
                            child: WorldbookAdvancedFields(draft: _draft),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
