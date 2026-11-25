// 编辑一本世界书：名称与词条列表，可搜索、开关、添加并进入单个词条；保存失败时保留草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';
import '../../domain/services/worldbook_trial.dart';
import '../widgets/worldbook_trial_sheet.dart';
import '../widgets/editable_item_tile.dart';
import '../widgets/item_edit.dart';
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

class _WorldbookEditorPageState extends State<WorldbookEditorPage>
    with DraftSave {
  final _form = GlobalKey<FormState>();
  late final Worldbook _initial =
      widget.worldbook ??
      Worldbook(id: newOpaqueId(), name: '', entries: const []);
  late final _name = TextEditingController(text: _initial.name);
  final _search = TextEditingController();
  late final List<WorldbookEntry> _entries = List.of(_initial.entries);

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  Worldbook get _draft =>
      _initial.copyWith(name: _name.text.trim(), entries: _entries);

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
      builder: (_) => WorldbookEntryEditorPage(entry: entry, isNew: isNew),
    ),
  );

  Future<void> _edit(String id) async {
    final edit = await _open(_entries.firstWhere((entry) => entry.id == id));
    if (!mounted || edit == null) return;
    setState(() {
      final index = _entries.indexWhere((entry) => entry.id == id);
      if (index >= 0) applyItemEdit(_entries, index, edit);
    });
  }

  Future<void> _add() async {
    final edit = await _open(WorldbookEntry(id: newOpaqueId()), isNew: true);
    if (!mounted || edit is! ItemChanged<WorldbookEntry>) return;
    setState(() => _entries.add(edit.value));
  }

  void _toggle(String id, bool enabled) => setState(() {
    final index = _entries.indexWhere((entry) => entry.id == id);
    if (index < 0) return;
    _entries[index] = _entries[index].copyWith(enabled: enabled);
  });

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
  Widget build(BuildContext context) {
    final searchable = _entries.length >= WorldbookEditorPage.searchFrom;
    return DraftPageScaffold(
      title: widget.worldbook == null ? '新建世界书' : '编辑世界书',
      changes: _name,
      hasChanges: () => _draft != _initial,
      busy: saving,
      error: saveError,
      onSave: _save,
      actions: [
        if (widget.createTrialRunner != null)
          TextButton(
            key: const Key('worldbook-trial-open'),
            onPressed: saving ? null : _trial,
            child: const Text('离线试算'),
          ),
      ],
      body: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverFormFields(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              children: [
                TextFormField(
                  key: const Key('worldbook-name'),
                  controller: _name,
                  maxLength: ResourceCatalogLimits.name,
                  decoration: const InputDecoration(labelText: '名称'),
                  validator: checkResourceName,
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: FormSectionHeader(
                '词条',
                action: TextButton.icon(
                  onPressed: _entries.length < ResourceCatalogLimits.entries
                      ? _add
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('添加'),
                ),
              ),
            ),
            if (searchable)
              SliverFormFields(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                children: [
                  TextField(
                    key: const Key('worldbook-search'),
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: '搜索名称、关键词或正文',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            if (_entries.isEmpty)
              _note('还没有词条')
            else
              ListenableBuilder(
                listenable: _search,
                builder: (context, _) {
                  final shown = [
                    for (final entry in _entries)
                      if (!searchable ||
                          worldbookEntryMentions(entry, _search.text))
                        entry,
                  ];
                  if (shown.isEmpty) return _note('没有匹配的词条');
                  return SliverList.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, index) {
                      final entry = shown[index];
                      return EditableItemTile(
                        key: ValueKey(entry.id),
                        title: worldbookEntryTitle(entry),
                        summary: worldbookEntrySummary(entry),
                        enabled: entry.enabled,
                        onTap: () => _edit(entry.id),
                        onToggle: (enabled) => _toggle(entry.id, enabled),
                      );
                    },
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
