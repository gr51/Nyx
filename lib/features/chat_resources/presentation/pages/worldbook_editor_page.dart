// 编辑一本世界书：名称与可整体收起展开并分页的词条列表，可搜索、筛选、多选与试算；保存失败时保留草稿。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_pagination_bar.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';
import '../../domain/services/worldbook_trial.dart';
import '../view_models/worldbook_editor_view_model.dart';
import '../widgets/item_edit.dart';
import '../widgets/resource_form.dart';
import '../widgets/worldbook_entry_selection.dart';
import '../widgets/worldbook_labels.dart';
import '../widgets/worldbook_trial_sheet.dart';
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
  static const _pageSize = 15;

  final _form = GlobalKey<FormState>();
  late final Worldbook _initial =
      widget.worldbook ??
      Worldbook(id: newOpaqueId(), name: '', entries: const []);
  late final _name = TextEditingController(text: _initial.name);
  final _search = TextEditingController();
  late final _model = WorldbookEditorViewModel(_initial.entries);
  bool _entriesCollapsed = false;
  int _page = 0;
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
      final s = NyxStrings.of(context);
      return failSave(s.text('词条正文总长度超出限制。', 'Total entry content length exceeds limit.'));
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
      final s = NyxStrings.of(context);
      _report(s.text('无法添加词条，请重试。', 'Unable to add entry, please retry.'));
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

  void _toggleEntriesCollapsed() {
    setState(() => _entriesCollapsed = !_entriesCollapsed);
  }

  Widget _note(String text, {String? hint}) =>
      SliverToBoxAdapter(child: NyxEmptyNote(text, hint: hint));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final searchable = _model.searchable;
    final filtered = _model.shown
        .where(
          (entry) => switch (_filter) {
            _WorldbookEntryFilter.all => true,
            _WorldbookEntryFilter.enabled => entry.enabled,
            _WorldbookEntryFilter.constant => entry.constant,
          },
        )
        .toList(growable: false);
    final enabledCount = _model.entries.where((e) => e.enabled).length;
    final totalCount = filtered.length;
    final totalPages =
        totalCount == 0 ? 1 : (totalCount / _pageSize).ceil();
    final currentPage = _page.clamp(0, totalPages - 1);
    final pageStart = currentPage * _pageSize;
    final pageItems = totalCount == 0
        ? const <WorldbookEntry>[]
        : filtered.sublist(pageStart, math.min(totalCount, pageStart + _pageSize));

    return DraftPageScaffold(
      title: widget.worldbook == null
          ? s.text('新建世界书', 'New Worldbook')
          : s.text('编辑世界书', 'Edit Worldbook'),
      changes: Listenable.merge([_name, _model]),
      hasChanges: () => _draft != _initial,
      busy: saving,
      error: saveError,
      onSave: _save,
      actions: [
        if (widget.createTrialRunner != null)
          TextButton.icon(
            key: const Key('worldbook-trial-open'),
            onPressed: saving ? null : _trial,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(s.text('试算', 'Trial')),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 38),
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
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        NyxFieldLabel(s.text('名称', 'Name'), required: true),
                        TextFormField(
                          key: const Key('worldbook-name'),
                          controller: _name,
                          maxLength: ResourceCatalogLimits.name,
                          decoration: InputDecoration(
                            hintText: s.text('为这本世界书命名', 'Name this worldbook'),
                            counterText: '',
                          ),
                          validator: (value) => checkResourceName(value, s),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: FormSectionHeader(
                s.text(
                  '词条（$enabledCount/${_model.entries.length}）',
                  'Entries ($enabledCount/${_model.entries.length})',
                ),
                action: Flexible(
                  flex: 0,
                  child: Wrap(
                    spacing: 2,
                    runSpacing: 2,
                    alignment: WrapAlignment.end,
                    children: [
                      if (!_model.selecting && _model.entries.isNotEmpty)
                        TextButton.icon(
                          key: const Key('worldbook-toggle-entries-collapse'),
                          onPressed: _toggleEntriesCollapsed,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            _entriesCollapsed
                                ? Icons.unfold_more_rounded
                                : Icons.unfold_less_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _entriesCollapsed
                                ? s.text('展开全部', 'Expand All')
                                : s.text('收起全部', 'Collapse All'),
                          ),
                        ),
                      if (!_model.selecting)
                        TextButton(
                          onPressed: _model.entries.isEmpty
                              ? null
                              : () {
                                  if (_entriesCollapsed) {
                                    _entriesCollapsed = false;
                                  }
                                  _model.setSelecting(true);
                                },
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(s.text('多选', 'Select')),
                        ),
                      TextButton.icon(
                        onPressed: _model.addProblem == null ? _add : null,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: Text(s.text('添加', 'Add')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_entriesCollapsed && !_model.selecting)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Card(
                    key: const Key('worldbook-entries-collapsed-summary'),
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.unfold_more_rounded,
                        size: 19,
                        color: nyx.muted,
                      ),
                      title: Text(
                        s.text(
                          '已收起全部词条（共 ${_model.entries.length} 项，已启用 $enabledCount 项）',
                          'All entries collapsed (${_model.entries.length} total, $enabledCount enabled)',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        s.text('展开', 'Expand'),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: nyx.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onTap: _toggleEntriesCollapsed,
                    ),
                  ),
                ),
              )
            else ...[
              if (_model.entries.isNotEmpty)
                SliverFormFields(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  children: [
                    NyxSegmentedControl<_WorldbookEntryFilter>(
                      compact: true,
                      segments: [
                        NyxSegment(
                          value: _WorldbookEntryFilter.all,
                          label: s.text('全部', 'All'),
                        ),
                        NyxSegment(
                          value: _WorldbookEntryFilter.enabled,
                          label: s.text('已启用', 'Enabled'),
                        ),
                        NyxSegment(
                          value: _WorldbookEntryFilter.constant,
                          label: s.text('常驻', 'Constant'),
                        ),
                      ],
                      selected: _filter,
                      onChanged: (mode) => setState(() {
                        _filter = mode;
                        _page = 0;
                      }),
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
                      compact: true,
                      onChanged: (value) {
                        if (_page != 0) setState(() => _page = 0);
                        _model.search(value);
                      },
                      hintText: s.text('搜索名称、关键词或正文', 'Search name, keywords, or content'),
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
              if (pageItems.isEmpty)
                _model.entries.isEmpty
                    ? _note(s.text('还没有词条', 'No entries yet'))
                    : _note(s.text('没有匹配的词条', 'No matching entries'))
              else ...[
                SliverList.builder(
                  itemCount: pageItems.length,
                  itemBuilder: (context, index) {
                    final entry = pageItems[index];
                    return _WorldbookEntryRow(
                      key: ValueKey(entry.id),
                      entry: entry,
                      isFirst: index == 0,
                      isLast: index == pageItems.length - 1,
                      selecting: _model.selecting,
                      selected: _model.selectedIds.contains(entry.id),
                      onTap: () => _model.selecting
                          ? _model.toggleSelection(entry.id)
                          : _edit(entry.id),
                      onToggleSelected: () => _model.toggleSelection(entry.id),
                      onToggleEnabled: _model.selecting
                          ? null
                          : (enabled) => _model.setEnabled([entry.id], enabled),
                      onDuplicate: () => _report(_model.duplicate(entry.id)),
                    );
                  },
                ),
                if (totalPages > 1)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: NyxPaginationBar(
                        currentPage: currentPage,
                        totalPages: totalPages,
                        totalItems: totalCount,
                        onSelectPage: (next) => setState(() => _page = next),
                      ),
                    ),
                  ),
              ],
            ],
            const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
          ],
        ),
      ),
    );
  }
}

class _WorldbookEntryRow extends StatelessWidget {
  const _WorldbookEntryRow({
    super.key,
    required this.entry,
    required this.isFirst,
    required this.isLast,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onToggleSelected,
    required this.onToggleEnabled,
    required this.onDuplicate,
  });

  final WorldbookEntry entry;
  final bool isFirst;
  final bool isLast;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onToggleSelected;
  final ValueChanged<bool>? onToggleEnabled;
  final VoidCallback onDuplicate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(14) : Radius.zero,
      bottom: isLast ? const Radius.circular(14) : Radius.zero,
    );
    final title = worldbookEntryTitle(entry, s);
    final summary = worldbookEntrySummary(entry, s);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: selected ? nyx.surfaceAlt : nyx.surface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border(
              top: isFirst
                  ? BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8)
                  : BorderSide.none,
              left: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
              right: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
              bottom: BorderSide(
                color: nyx.border.withValues(alpha: isLast ? 0.7 : 0.45),
                width: isLast ? 0.8 : 0.6,
              ),
            ),
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                selecting ? 6 : 14,
                8,
                8,
                8,
              ),
              child: Row(
                children: [
                  if (selecting)
                    Checkbox(
                      value: selected,
                      onChanged: (_) => onToggleSelected(),
                      semanticLabel: s.text('选择$title', 'Select $title'),
                    ),
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: entry.enabled ? 1 : 0.48,
                      duration: NyxMotion.duration(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              if (entry.constant) ...[
                                Icon(
                                  Icons.push_pin_rounded,
                                  size: 13,
                                  color: nyx.accent,
                                ),
                                const SizedBox(width: 4),
                              ],
                              Expanded(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (summary.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (!selecting)
                    IconButton(
                      tooltip: s.text('复制', 'Duplicate'),
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 34,
                        height: 34,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onDuplicate,
                      icon: Icon(
                        Icons.copy_outlined,
                        size: 16,
                        color: nyx.muted,
                      ),
                    ),
                  if (onToggleEnabled != null) ...[
                    const SizedBox(width: 2),
                    Transform.scale(
                      scale: 0.84,
                      child: Semantics(
                        label: s.text('启用$title', 'Enable $title'),
                        child: Switch(
                          value: entry.enabled,
                          onChanged: onToggleEnabled,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
