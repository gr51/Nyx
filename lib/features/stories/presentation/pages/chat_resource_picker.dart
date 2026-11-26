// 只在当前会话选择资源引用，取消不提交，缺失引用可移除，快捷短语只插入草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/preset_compatibility_notice.dart';

import '../../domain/models/chat_resource_selection.dart';
import '../widgets/chat_resource_catalog.dart';

class ChatResourcePicker extends StatefulWidget {
  const ChatResourcePicker({
    super.key,
    required this.kind,
    required this.title,
    required this.repository,
    required this.initialSelection,
    this.characterWorldbookId,
    this.characterId,
    required this.enabledQuickPhraseIds,
    required this.canChange,
    required this.onConfirm,
    this.onInsertQuickPhrase,
    this.onWorldbookSettings,
  });

  final ResourceKind kind;
  final String title;
  final ResourceCatalogRepository? repository;
  final ChatResourceSelection initialSelection;

  /// What the worldbook of this conversation's character is known as, should
  /// the catalog have one.
  final String? characterWorldbookId;
  final String? characterId;
  final List<String> enabledQuickPhraseIds;
  final bool canChange;
  final bool Function(ChatResourceSelection) onConfirm;
  final Future<bool> Function(String)? onInsertQuickPhrase;
  final VoidCallback? onWorldbookSettings;

  @override
  State<ChatResourcePicker> createState() => _ChatResourcePickerState();
}

class _ChatResourcePickerState extends State<ChatResourcePicker> {
  late ChatResourceSelection _selected = widget.initialSelection;
  bool _inserting = false;
  bool _confirming = false;

  Future<void> _confirm() async {
    if (_confirming || !widget.canChange) return;
    final selection = _selected;
    setState(() => _confirming = true);
    try {
      final requiresConsent = widget.kind == ResourceKind.regex && selection.regexRuleIds.any(
        (id) => isCharacterRegexRuleId(id) && !widget.initialSelection.regexRuleIds.contains(id),
      );
      if (requiresConsent) {
        final accepted = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
          title: const Text('使用角色卡自带正则？'),
          content: const Text('这些规则可能改写消息、显示内容或发送给模型的文字。仅应用于当前会话。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('使用')),
          ],
        ));
        if (!mounted || accepted != true) return;
      }
      if (mounted && widget.canChange && widget.onConfirm(selection)) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  void _preset(ChatPresetMode mode, [String? id]) {
    setState(() => _selected = _selected.withPreset(mode, id));
  }

  void _toggle(String id) {
    final ids = [..._selected.idsFor(widget.kind)];
    if (ids.contains(id)) {
      ids.remove(id);
    } else if (ids.length < 32) {
      ids.add(id);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('最多选择 32 项')));
      return;
    }
    setState(() => _selected = _selected.withIds(widget.kind, ids));
  }

  /// Nothing of this kind is in use, the character's own worldbook included.
  bool get _allOff =>
      _selected.idsFor(widget.kind).isEmpty &&
      (widget.kind != ResourceKind.worldbook ||
          _selected.characterWorldbookId == null);

  void _turnAllOff() => setState(() {
    _selected = _selected.withIds(widget.kind, const []);
    if (widget.kind == ResourceKind.worldbook) {
      _selected = _selected.withCharacterWorldbook(null);
    }
  });

  void _move(String id, int delta) {
    final ids = [..._selected.idsFor(widget.kind)];
    final index = ids.indexOf(id);
    final next = index + delta;
    if (index < 0 || next < 0 || next >= ids.length) return;
    ids.removeAt(index);
    ids.insert(next, id);
    setState(() => _selected = _selected.withIds(widget.kind, ids));
  }

  void _remove(String id) {
    if (widget.kind == ResourceKind.preset) {
      _preset(ChatPresetMode.none);
    } else {
      _toggle(id);
    }
  }

  Future<void> _insert(String id) async {
    if (_inserting || widget.onInsertQuickPhrase == null) return;
    setState(() => _inserting = true);
    final inserted = await widget.onInsertQuickPhrase!(id);
    if (!mounted) return;
    setState(() => _inserting = false);
    if (inserted) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('短语不可用，请重新读取或检查会话选择')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: '取消选择',
        onPressed: () => Navigator.of(context).pop(),
        icon: const Icon(Icons.close_rounded),
      ),
      title: Text('会话${widget.title}'),
      actions: [
        if (widget.kind == ResourceKind.worldbook && widget.onWorldbookSettings != null)
          IconButton(
            tooltip: '扫描与预算',
            icon: const Icon(Icons.tune_rounded),
            onPressed: widget.canChange ? widget.onWorldbookSettings : null,
          ),
      ],
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (widget.kind == ResourceKind.preset) ...[
            _presetOption('沿用全局', ChatPresetMode.inherit),
            _presetOption('不使用预设', ChatPresetMode.none),
          ] else
            ListTile(
              key: const Key('chat-resource-off'),
              title: const Text('全部关闭'),
              selected: _allOff,
              trailing: _allOff
                  ? const Icon(Icons.check_rounded, semanticLabel: '当前选择')
                  : null,
              onTap: widget.canChange ? _turnAllOff : null,
            ),
          ChatResourceCatalog(repository: widget.repository, builder: _catalog),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: FilledButton(
        key: const Key('chat-resource-confirm'),
        onPressed: widget.canChange && !_inserting && !_confirming ? _confirm : null,
        child: const Text('使用此选择'),
      ),
    ),
  );

  Widget _presetOption(String label, ChatPresetMode mode) => ListTile(
    key: ValueKey('chat-resource-preset-${mode.name}'),
    title: Text(label),
    selected: _selected.presetMode == mode,
    trailing: _selected.presetMode == mode
        ? const Icon(Icons.check_rounded, semanticLabel: '当前选择')
        : null,
    onTap: widget.canChange ? () => _preset(mode) : null,
  );

  Widget _catalog(BuildContext context, ResourceCatalogSnapshot? catalog) {
    final entries = catalog == null
        ? <({String id, String name})>[]
        : switch (widget.kind) {
            ResourceKind.preset => [
              for (final value in catalog.presets)
                (id: value.id, name: value.name),
            ],
            ResourceKind.worldbook => [
              for (final value in catalog.worldbooks)
                (id: value.id, name: value.name),
            ],
            ResourceKind.regex => [
              for (final value in catalog.regexRules)
                (id: value.id, name: value.name),
            ],
            ResourceKind.quickPhrase => [
              for (final value in catalog.quickPhrases)
                (id: value.id, name: value.name),
            ],
          };
    final presetId = switch (_selected.presetMode) {
      ChatPresetMode.inherit => catalog?.defaultPresetId,
      ChatPresetMode.none => null,
      ChatPresetMode.selected => _selected.presetId,
    };
    final selectedPreset = widget.kind == ResourceKind.preset
        ? catalog?.presets.where((preset) => preset.id == presetId).firstOrNull
        : null;
    final availableIds = {for (final entry in entries) entry.id};
    final selectedIds = _selected.idsFor(widget.kind);
    if (widget.kind == ResourceKind.regex) {
      bool own(String id) => widget.characterId != null &&
          characterRegexRuleIndex(widget.characterId!, id) != null;
      final embedded = entries.where((entry) => own(entry.id)).toList()
        ..sort((a, b) => characterRegexRuleIndex(widget.characterId!, a.id)!
            .compareTo(characterRegexRuleIndex(widget.characterId!, b.id)!));
      entries.removeWhere((entry) => own(entry.id) ||
          (isCharacterRegexRuleId(entry.id) && !selectedIds.contains(entry.id)));
      entries.insertAll(0, embedded);
    }
    // The character's own worldbook has a switch of its own, above the rest.
    final own = widget.kind == ResourceKind.worldbook
        ? entries
              .where((entry) => entry.id == widget.characterWorldbookId)
              .firstOrNull
        : null;
    entries.remove(own);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (own != null)
          SwitchListTile(
            key: const Key('chat-resource-character-worldbook'),
            title: Text(own.name),
            subtitle: const Text('角色卡自带'),
            value:
                _selected.characterWorldbookId == own.id ||
                selectedIds.contains(own.id),
            onChanged: widget.canChange
                ? (value) => setState(() {
                    // One switch, however the book came to be in use.
                    _selected = _selected
                        .withIds(
                          widget.kind,
                          selectedIds.where((id) => id != own.id).toList(),
                        )
                        .withCharacterWorldbook(value ? own.id : null);
                  })
                : null,
          ),
        if (catalog != null && widget.kind == ResourceKind.preset)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Text(
              _globalPresetLabel(catalog),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (selectedPreset != null && selectedPreset.stSource != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: PresetCompatibilityNotice(
              key: ValueKey(selectedPreset.id),
              preset: selectedPreset,
              currentCharacter: true,
              characterId: widget.characterId,
              showOrder: true,
            ),
          ),
        for (final id in selectedIds.where((id) => !availableIds.contains(id)))
          ListTile(
            title: Text(catalog == null ? '已选引用' : '资源已失效'),
            subtitle: Text(id),
            trailing: IconButton(
              tooltip: '移除引用',
              onPressed: widget.canChange ? () => _remove(id) : null,
              icon: const Icon(Icons.link_off_rounded),
            ),
          ),
        if (catalog != null && entries.isEmpty && own == null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text('暂无${widget.title}，可在工坊创建'),
          ),
        for (final entry in entries)
          if (widget.kind == ResourceKind.preset)
            ListTile(
              key: ValueKey('chat-resource-${entry.id}'),
              title: Text(entry.name),
              selected:
                  _selected.presetMode == ChatPresetMode.selected &&
                  _selected.presetId == entry.id,
              trailing: _selected.presetId == entry.id
                  ? const Icon(Icons.check_rounded, semanticLabel: '当前选择')
                  : null,
              onTap: widget.canChange
                  ? () => _preset(ChatPresetMode.selected, entry.id)
                  : null,
            )
          else
            CheckboxListTile(
              key: ValueKey('chat-resource-${entry.id}'),
              title: Text(entry.name),
              subtitle: selectedIds.contains(entry.id)
                  ? Text('顺序 ${selectedIds.indexOf(entry.id) + 1}')
                  : widget.kind == ResourceKind.regex && isCharacterRegexRuleId(entry.id)
                    ? const Text('角色卡自带') : null,
              value: selectedIds.contains(entry.id),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: widget.canChange ? (_) => _toggle(entry.id) : null,
            ),
        if (widget.kind == ResourceKind.regex && selectedIds.isNotEmpty)
          for (var index = 0; index < selectedIds.length; index++)
            ListTile(
              title: Text('执行顺序 ${index + 1}'),
              subtitle: Text(
                entries
                        .where((entry) => entry.id == selectedIds[index])
                        .firstOrNull
                        ?.name ??
                    '资源已失效',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '上移规则',
                    onPressed: widget.canChange && index > 0
                        ? () => _move(selectedIds[index], -1)
                        : null,
                    icon: const Icon(Icons.arrow_upward),
                  ),
                  IconButton(
                    tooltip: '下移规则',
                    onPressed:
                        widget.canChange && index + 1 < selectedIds.length
                        ? () => _move(selectedIds[index], 1)
                        : null,
                    icon: const Icon(Icons.arrow_downward),
                  ),
                ],
              ),
            ),
        if (catalog != null && widget.kind == ResourceKind.quickPhrase)
          for (final id in widget.enabledQuickPhraseIds)
            for (final plugin in catalog.quickPhrases.where((p) => p.id == id))
              ListTile(
                leading: const Icon(Icons.add_comment_outlined),
                title: Text(plugin.actionName),
                subtitle: const Text('插入当前草稿'),
                onTap: !_inserting && widget.onInsertQuickPhrase != null
                    ? () => _insert(plugin.id)
                    : null,
              ),
      ],
    );
  }

  String _globalPresetLabel(ResourceCatalogSnapshot catalog) {
    final id = catalog.defaultPresetId;
    if (id == null) return '全局未设预设';
    for (final preset in catalog.presets) {
      if (preset.id == id) return '全局预设：${preset.name}';
    }
    return '全局预设已失效';
  }
}
