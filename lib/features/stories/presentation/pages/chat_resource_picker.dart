// 只在当前会话选择资源引用，取消不提交，缺失引用可移除，快捷短语只插入草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
      final requiresConsent =
          widget.kind == ResourceKind.regex &&
          selection.regexRuleIds.any(
            (id) =>
                isCharacterRegexRuleId(id) &&
                !widget.initialSelection.regexRuleIds.contains(id),
          );
      if (requiresConsent) {
        final accepted = await showDialog<bool>(
          context: context,
          builder: (context) {
            final s = NyxStrings.of(context);
            return AlertDialog(
              title: Text(
                s.text('使用角色卡自带正则？', 'Use character card regex rules?'),
              ),
              content: SingleChildScrollView(
                child: Text(
                  s.text(
                    '这些规则可能改写消息、显示内容或发送给模型的文字。仅应用于当前会话。',
                    'These rules may rewrite messages, displayed text, or text sent to the model. Applied to this session only.',
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(s.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(s.text('使用', 'Use')),
                ),
              ],
            );
          },
        );
        if (!mounted || accepted != true) return;
      }
      if (mounted && widget.canChange && widget.onConfirm(selection)) {
        Navigator.of(context).pop();
      }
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            NyxStrings.tr(
              context,
              '最多选择 32 项',
              'Up to 32 items can be selected',
            ),
          ),
        ),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            NyxStrings.tr(
              context,
              '短语不可用，请重新读取或检查会话选择',
              'Phrase unavailable. Reload or check session selection.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: s.text('取消选择', 'Cancel'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(s.text('会话${widget.title}', 'Session ${widget.title}')),
        actions: [
          if (widget.kind == ResourceKind.worldbook &&
              widget.onWorldbookSettings != null)
            IconButton(
              tooltip: s.text('扫描与预算', 'Scan & budget'),
              icon: const Icon(Icons.tune_rounded),
              onPressed: widget.canChange ? widget.onWorldbookSettings : null,
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            _PickerSectionLabel(
              widget.kind == ResourceKind.preset
                  ? s.text('应用方式', 'Mode')
                  : s.text('快捷开关', 'Quick toggle'),
            ),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  if (widget.kind == ResourceKind.preset) ...[
                    _presetOption(
                      s.text('沿用全局', 'Use global'),
                      ChatPresetMode.inherit,
                    ),
                    const Divider(height: 1, indent: 16),
                    _presetOption(
                      s.text('不使用预设', 'No preset'),
                      ChatPresetMode.none,
                    ),
                  ] else
                    ListTile(
                      key: const Key('chat-resource-off'),
                      title: Text(s.text('全部关闭', 'Turn all off')),
                      selected: _allOff,
                      trailing: _allOff
                          ? Icon(
                              Icons.check_rounded,
                              semanticLabel: s.text('当前选择', 'Selected'),
                            )
                          : null,
                      onTap: widget.canChange ? _turnAllOff : null,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ChatResourceCatalog(
              repository: widget.repository,
              builder: _catalog,
            ),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 10, 20, 12),
          child: FilledButton(
            key: const Key('chat-resource-confirm'),
            onPressed: widget.canChange && !_inserting && !_confirming
                ? _confirm
                : null,
            child: Text(s.text('使用此选择', 'Apply selection')),
          ),
        ),
      ),
    );
  }

  Widget _presetOption(String label, ChatPresetMode mode) => ListTile(
    key: ValueKey('chat-resource-preset-${mode.name}'),
    title: Text(label),
    selected: _selected.presetMode == mode,
    trailing: _selected.presetMode == mode
        ? Icon(
            Icons.check_rounded,
            semanticLabel: NyxStrings.tr(context, '当前选择', 'Selected'),
          )
        : null,
    onTap: widget.canChange ? () => _preset(mode) : null,
  );

  Widget _catalog(BuildContext context, ResourceCatalogSnapshot? sharedCatalog) {
    // 右侧选择器必须看见本会话私有正文，不能退回同 ID 的共享源。
    final catalog = sharedCatalog != null
        ? _selected.effectiveCatalog(sharedCatalog)
        : _selected.bodyOverrides != null
        ? _selected.effectiveCatalog(ResourceCatalogSnapshot())
        : null;
    // 预设配套正则需要看到被本会话单独关闭的条目，方便重新开启。
    final unfilteredCatalog = sharedCatalog == null
        ? catalog
        : _selected
              .withBodies(
                _selected.bodyOverrides ?? ResourceCatalogSnapshot(),
                hiddenResourceIds: const [],
              )
              .effectiveCatalog(sharedCatalog);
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
    final presetCompanionIds =
        unfilteredCatalog != null &&
            widget.kind == ResourceKind.regex &&
            _selected.usesPresetRegex
        ? _selected.presetRegexIds(unfilteredCatalog, includeHidden: true)
        : const <String>[];
    final presetCompanionSet = presetCompanionIds.toSet();
    final presetCompanionEntries = [
      for (final id in presetCompanionIds)
        if (unfilteredCatalog!.regexRules
                .where((rule) => rule.id == id)
                .firstOrNull
            case final rule?)
          (
            id: rule.id,
            name: rule.name,
            active: !_selected.hiddenResourceIds.contains(rule.id),
          ),
    ];
    if (widget.kind == ResourceKind.regex) {
      bool own(String id) =>
          widget.characterId != null &&
          characterRegexRuleIndex(widget.characterId!, id) != null;
      final embedded = entries.where((entry) => own(entry.id)).toList()
        ..sort(
          (a, b) => characterRegexRuleIndex(
            widget.characterId!,
            a.id,
          )!.compareTo(characterRegexRuleIndex(widget.characterId!, b.id)!),
        );
      entries.removeWhere(
        (entry) =>
            own(entry.id) ||
            (isCharacterRegexRuleId(entry.id) &&
                !selectedIds.contains(entry.id)) ||
            (entry.id.startsWith('preset-regex-') &&
                !presetCompanionSet.contains(entry.id) &&
                !selectedIds.contains(entry.id)),
      );
      entries.insertAll(0, embedded);
    }
    // The character's own worldbook has a switch of its own, above the rest.
    final own = widget.kind == ResourceKind.worldbook
        ? entries
              .where((entry) => entry.id == widget.characterWorldbookId)
              .firstOrNull
        : null;
    entries.remove(own);
    final unchosenEntries = widget.kind == ResourceKind.regex
        ? entries
              .where(
                (entry) =>
                    !selectedIds.contains(entry.id) &&
                    !presetCompanionSet.contains(entry.id) &&
                    !entry.id.startsWith('preset-regex-'),
              )
              .toList(growable: false)
        : entries;
    final missingSelected = selectedIds
        .where((id) => !availableIds.contains(id))
        .toList(growable: false);
    final activeRegex = widget.kind == ResourceKind.regex
        ? selectedIds.where(availableIds.contains).toList(growable: false)
        : const <String>[];

    final s = NyxStrings.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (own != null) ...[
          _PickerSectionLabel(s.text('角色专属', 'Character-specific')),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              key: const Key('chat-resource-character-worldbook'),
              title: Text(own.name),
              subtitle: Text(s.text('角色卡自带', 'Bundled with character card')),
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
          ),
          const SizedBox(height: 16),
        ],
        if (catalog != null && widget.kind == ResourceKind.preset)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(
              _globalPresetLabel(s, catalog),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (presetCompanionEntries.isNotEmpty) ...[
          _PickerSectionLabel(
            s.text('预设正则（随当前预设生效）', 'Preset regex (active with preset)'),
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, entry) in presetCompanionEntries.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 16),
                  SwitchListTile(
                    key: ValueKey('chat-preset-regex-${entry.id}'),
                    title: Text(entry.name),
                    value: entry.active,
                    onChanged: widget.canChange && !_confirming
                        ? (value) => setState(
                            () => _selected = _selected.withHiddenResource(
                              entry.id,
                              !value,
                            ),
                          )
                        : null,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (selectedPreset != null &&
            (selectedPreset.stSource != null ||
                selectedPreset.promptOrders.isNotEmpty))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: PresetCompatibilityNotice(
              key: ValueKey(selectedPreset.id),
              preset: selectedPreset,
              currentCharacter: true,
              characterId: widget.characterId,
              showOrder: true,
            ),
          ),
        if (missingSelected.isNotEmpty) ...[
          _PickerSectionLabel(s.text('已失效引用', 'Missing references')),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, id) in missingSelected.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 16),
                  ListTile(
                    title: Text(
                      catalog == null
                          ? s.text('已选引用', 'Selected reference')
                          : s.text('资源已失效', 'Resource missing'),
                    ),
                    subtitle: Text(id),
                    trailing: IconButton(
                      tooltip: s.text('移除引用', 'Remove reference'),
                      onPressed: widget.canChange ? () => _remove(id) : null,
                      icon: const Icon(Icons.link_off_rounded),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (activeRegex.isNotEmpty) ...[
          _PickerSectionLabel(
            s.text('已启用规则（按执行顺序）', 'Enabled rules (in execution order)'),
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var index = 0; index < activeRegex.length; index++) ...[
                  if (index > 0) const Divider(height: 1, indent: 16),
                  _ActiveRegexOrderTile(
                    key: ValueKey('chat-resource-${activeRegex[index]}'),
                    order: index + 1,
                    total: activeRegex.length,
                    name: entries
                        .firstWhere((e) => e.id == activeRegex[index])
                        .name,
                    canChange: widget.canChange,
                    onToggle: () => _toggle(activeRegex[index]),
                    onMoveUp: index > 0
                        ? () => _move(activeRegex[index], -1)
                        : null,
                    onMoveDown: index + 1 < activeRegex.length
                        ? () => _move(activeRegex[index], 1)
                        : null,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (catalog != null && entries.isEmpty && own == null)
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                s.text(
                  '暂无${widget.title}，可在工坊创建或导入',
                  'No ${widget.title} yet. Create or import in Workshop.',
                ),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else if (unchosenEntries.isNotEmpty) ...[
          _PickerSectionLabel(
            widget.kind == ResourceKind.regex && activeRegex.isNotEmpty
                ? s.text('可添加规则', 'Available rules')
                : s.text('可用${widget.title}', 'Available ${widget.title}'),
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, entry) in unchosenEntries.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 16),
                  if (widget.kind == ResourceKind.preset)
                    ListTile(
                      key: ValueKey('chat-resource-${entry.id}'),
                      title: Text(entry.name),
                      selected:
                          _selected.presetMode == ChatPresetMode.selected &&
                          _selected.presetId == entry.id,
                      trailing: _selected.presetId == entry.id
                          ? Icon(
                              Icons.check_rounded,
                              semanticLabel: s.text('当前选择', 'Selected'),
                            )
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
                          ? Text(
                              s.text(
                                '顺序 ${selectedIds.indexOf(entry.id) + 1}',
                                'Order ${selectedIds.indexOf(entry.id) + 1}',
                              ),
                            )
                          : widget.kind == ResourceKind.regex &&
                                isCharacterRegexRuleId(entry.id)
                          ? Text(s.text('角色卡自带', 'Bundled with character card'))
                          : null,
                      value: selectedIds.contains(entry.id),
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: widget.canChange
                          ? (_) => _toggle(entry.id)
                          : null,
                    ),
                ],
              ],
            ),
          ),
        ],
        if (catalog != null && widget.kind == ResourceKind.quickPhrase) ...[
          if ([
                for (final id in widget.enabledQuickPhraseIds)
                  ...catalog.quickPhrases.where((p) => p.id == id),
              ]
              case final phrases when phrases.isNotEmpty) ...[
            const SizedBox(height: 16),
            _PickerSectionLabel(s.text('快捷插入', 'Quick insert')),
            for (final plugin in phrases)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.add_comment_outlined),
                  title: Text(plugin.actionName),
                  subtitle: Text(s.text('插入当前草稿', 'Insert into draft')),
                  onTap: !_inserting && widget.onInsertQuickPhrase != null
                      ? () => _insert(plugin.id)
                      : null,
                ),
              ),
          ],
        ],
      ],
    );
  }

  String _globalPresetLabel(NyxStrings s, ResourceCatalogSnapshot catalog) {
    final id = catalog.defaultPresetId;
    if (id == null) return s.text('全局未设预设', 'No global preset set');
    for (final preset in catalog.presets) {
      if (preset.id == id) {
        return s.text('全局预设：${preset.name}', 'Global preset: ${preset.name}');
      }
    }
    return s.text('全局预设已失效', 'Global preset is missing');
  }
}

class _PickerSectionLabel extends StatelessWidget {
  const _PickerSectionLabel(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ActiveRegexOrderTile extends StatelessWidget {
  const _ActiveRegexOrderTile({
    super.key,
    required this.order,
    required this.total,
    required this.name,
    required this.canChange,
    required this.onToggle,
    this.onMoveUp,
    this.onMoveDown,
  });

  final int order;
  final int total;
  final String name;
  final bool canChange;
  final VoidCallback onToggle;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          contentPadding: const EdgeInsetsDirectional.fromSTEB(8, 4, 16, 0),
          controlAffinity: ListTileControlAffinity.leading,
          value: true,
          onChanged: canChange ? (_) => onToggle() : null,
          title: Text(name),
          subtitle: Text(s.text('顺序 $order / $total', 'Order $order / $total')),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 8),
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              IconButton(
                tooltip: s.text('上移规则', 'Move rule up'),
                onPressed: canChange ? onMoveUp : null,
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              ),
              IconButton(
                tooltip: s.text('下移规则', 'Move rule down'),
                onPressed: canChange ? onMoveDown : null,
                icon: const Icon(Icons.arrow_downward_rounded, size: 18),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
