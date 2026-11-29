// 编辑一本世界书：名称与词条列表，可搜索、开关、添加并进入单个词条；保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';
import '../../domain/services/worldbook_trial.dart';
import '../widgets/worldbook_trial_sheet.dart';
import '../widgets/editable_item_tile.dart';
import '../widgets/item_edit.dart';
import '../view_models/worldbook_editor_view_model.dart';
import '../widgets/worldbook_entry_selection.dart';
import '../widgets/resource_form.dart';
import '../widgets/worldbook_labels.dart';
import 'worldbook_entry_editor_page.dart';

class WorldbookEditorPage extends StatefulWidget {
  const WorldbookEditorPage({
    super.key,
    this.worldbook,
    required this.onSave,
    this.createTrialRunner,
  });

  /// The worldbook to change, or null to start an empty one.
  final Worldbook? worldbook;
  final WorldbookTrialRunner Function()? createTrialRunner;

  /// Stores the worldbook. Returns null on success, otherwise the reason to
  /// show; the page then stays open with the draft intact.
  final Future<String?> Function(Worldbook worldbook) onSave;

  /// From this many entries on the list can be searched.
  static const searchFrom = 8;

  @override
  State<WorldbookEditorPage> createState() => _WorldbookEditorPageState();
}

enum _WorldbookEntryFilter { all, enabled, constant }

class _WorldbookEditorPageState extends State<WorldbookEditorPage>
    with DraftSave {
  final _form = GlobalKey<FormState>();
  late final Worldbook _initial =
      widget.worldbook ??
      Worldbook(id: newOpaqueId(), name: '', entries: const []);
  late final _name = TextEditingController(text: _initial.name);
  final _search = TextEditingController();
  late final _model = WorldbookEditorViewModel(_initial.entries);
  _WorldbookEntryFilter _filter = _WorldbookEntryFilter.all;

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    _model.dispose();
    super.dispose();
  }

  Worldbook get _draft =>
      _initial.copyWith(name: _name.text.trim(), entries: _model.entries);

  Future<void> _trial() async {
    final factory = widget.createTrialRunner;
    if (saving || factory == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final draft = _draft;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: WorldbookTrialSheet(book: draft, createRunner: factory),
      ),
    );
  }

  Future<void> _save() async {
    if (saving || !validateAndReveal(context, _form.currentState!)) return;
    final draft = _draft;
    if (checkWorldbook(draft) == WorldbookProblem.tooLarge) {
      return failSave('词条正文总长度超出限制。');
    }
    await save(() => widget.onSave(draft));
  }

  Future<ItemEdit<WorldbookEntry>?> _open(
    WorldbookEntry entry, {
    bool isNew = false,
  }) => Navigator.of(context).push<ItemEdit<WorldbookEntry>>(
    MaterialPageRoute(
      builder: (_) => WorldbookEntryEditorPage(
        entry: entry,
        isNew: isNew,
        contentLimit: _model.contentLimitFor(isNew ? null : entry.id),
      ),
    ),
  );

  Future<void> _edit(String id) async {
    if (saving) return;
    final entry = _model.entryById(id);
    if (entry == null) return;
    final edit = await _open(entry);
    if (!mounted || edit == null || saving) return;
    switch (edit) {
      case ItemChanged(:final value):
        _report(_model.update(id, value));
      case ItemRemoved():
        _model.remove([id]);
    }
  }

  void _report(String? problem) {
    if (problem != null) failSave(problem);
  }

  Future<void> _add() async {
    if (saving) return;
    if (_model.addProblem case final problem?) {
      _report(problem);
      return;
    }
    final entry = _model.newEntry();
    if (entry == null) {
      _report('无法生成词条身份，请重试。');
      return;
    }
    final edit = await _open(entry, isNew: true);
    if (!mounted || edit is! ItemChanged<WorldbookEntry> || saving) return;
    _report(_model.add(edit.value));
  }

  Future<void> _removeSelected(Set<String> visibleIds) async {
    if (saving || _model.selected.isEmpty) return;
    final selected = _model.selected;
    final ids = selected.map((entry) => entry.id).toSet();
    final confirmed = await confirmWorldbookEntryDeletion(
      context,
      entries: selected,
      shownIds: visibleIds,
    );
    if (mounted && confirmed && !saving) _model.remove(ids);
  }

  Widget _note(String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final searchable = _model.searchable;
    final filtered = _model.shown.where((entry) => switch (_filter) {
      _WorldbookEntryFilter.all => true,
      _WorldbookEntryFilter.enabled => entry.enabled,
      _WorldbookEntryFilter.constant => entry.constant,
    }).toList(growable: false);
    return DraftPageScaffold(
      title: widget.worldbook == null ? '新建世界书' : '编辑世界书',
      changes: Listenable.merge([_name, _model]),
      hasChanges: () => _draft != _initial,
      busy: saving,
      error: saveError,
      onSave: _save,
      actions: [
        if (widget.createTrialRunner != null)
          OutlinedButton.icon(
            key: const Key('worldbook-trial-open'),
            onPressed: saving ? null : _trial,
            icon: const Icon(Icons.play_arrow_outlined, size: 18),
            label: const Text('离线试算'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
      ],
      body: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const NyxFieldLabel('名称', required: true),
                        TextFormField(
                          key: const Key('worldbook-name'),
                          controller: _name,
                          maxLength: ResourceCatalogLimits.name,
                          decoration: const InputDecoration(
                            hintText: '为这本世界书命名',
                          ),
                          validator: checkResourceName,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: FormSectionHeader(
                '词条',
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_model.selecting)
                      TextButton(
                        onPressed: _model.entries.isEmpty
                            ? null
                            : () => _model.setSelecting(true),
                        child: const Text('多选'),
                      ),
                    TextButton.icon(
                      onPressed: _model.addProblem == null ? _add : null,
                      icon: const Icon(Icons.add),
                      label: const Text('添加'),
                    ),
                  ],
                ),
              ),
            ),
            if (_model.entries.isNotEmpty)
              SliverFormFields(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final (mode, label) in const [
                        (_WorldbookEntryFilter.all, '全部'),
                        (_WorldbookEntryFilter.enabled, '已启用'),
                        (_WorldbookEntryFilter.constant, '常驻'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: _filter == mode,
                          onSelected: (_) => setState(() => _filter = mode),
                        ),
                    ],
                  ),
                ],
              ),
            if (searchable)
              SliverFormFields(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                children: [
                  NyxSearchCapsule(
                    fieldKey: const Key('worldbook-search'),
                    controller: _search,
                    onChanged: _model.search,
                    hintText: '搜索名称、关键词或正文',
                  ),
                ],
              ),
            if (_model.selecting)
              SliverToBoxAdapter(
                child: WorldbookEntrySelection(
                  count: _model.selectedIds.length,
                  hiddenCount: _model.selectedIds
                      .where((id) => !filtered.any((entry) => entry.id == id))
                      .length,
                  onSelectShown: () =>
                      _model.selectShown(filtered.map((entry) => entry.id)),
                  onClear: _model.clearSelection,
                  onEnable: () => _model.setEnabled(_model.selectedIds, true),
                  onDisable: () => _model.setEnabled(_model.selectedIds, false),
                  onDelete: () =>
                      _removeSelected(filtered.map((entry) => entry.id).toSet()),
                  onDone: () => _model.setSelecting(false),
                ),
              ),
            if (filtered.isEmpty)
              _note(_model.entries.isEmpty ? '还没有词条' : '没有匹配的词条')
            else
              SliverList.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final entry = filtered[index];
                  return Padding(
                    key: ValueKey(entry.id),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Card(
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: Row(
                        children: [
                          if (_model.selecting)
                            Checkbox(
                              value: _model.selectedIds.contains(entry.id),
                              onChanged: (_) =>
                                  _model.toggleSelection(entry.id),
                              semanticLabel: '选择${worldbookEntryTitle(entry)}',
                            ),
                          Expanded(
                            child: EditableItemTile(
                              title: worldbookEntryTitle(entry),
                              summary: worldbookEntrySummary(entry),
                              enabled: entry.enabled,
                              onTap: () => _model.selecting
                                  ? _model.toggleSelection(entry.id)
                                  : _edit(entry.id),
                              onToggle: _model.selecting
                                  ? null
                                  : (enabled) =>
                                        _model.setEnabled([entry.id], enabled),
                            ),
                          ),
                          if (!_model.selecting)
                            IconButton(
                              tooltip: '复制词条',
                              onPressed: () =>
                                  _report(_model.duplicate(entry.id)),
                              icon: const Icon(Icons.copy_outlined, size: 20),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
          ],
        ),
      ),
    );
  }
}
