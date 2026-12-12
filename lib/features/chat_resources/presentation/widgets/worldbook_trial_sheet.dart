// 展示世界书草稿的独立离线试算，只接受上层注入的运行器，不访问会话或存储。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_book_setting.dart';
import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';
import '../../domain/services/worldbook_trial.dart';
import '../view_models/worldbook_trial_view_model.dart';

class WorldbookTrialSheet extends StatefulWidget {
  const WorldbookTrialSheet({
    super.key,
    required this.book,
    required this.createRunner,
  });
  final Worldbook book;
  final WorldbookTrialRunner Function() createRunner;
  @override
  State<WorldbookTrialSheet> createState() => _WorldbookTrialSheetState();
}

class _WorldbookTrialSheetState extends State<WorldbookTrialSheet> {
  final _characterForm = GlobalKey<FormState>();
  final _sample = TextEditingController();
  final _characterName = TextEditingController();
  final _characterAlias = TextEditingController();
  final _characterTags = TextEditingController();
  late final _model = WorldbookTrialViewModel(widget.createRunner());
  late final _showCharacter = _model.supportsCharacter && widget.book.entries.any(
    (entry) => entry.enabled && entry.runtimeSupported &&
        entry.compatibility.characterFilterRule != null,
  );

  @override
  void dispose() {
    _model.dispose();
    _sample.dispose();
    _characterName.dispose();
    _characterAlias.dispose();
    _characterTags.dispose();
    super.dispose();
  }

  String? _unavailableReason(NyxStrings s) {
    if (widget.book.entries.isEmpty) {
      return s.text('还没有词条，请返回编辑器添加。', 'No entries yet. Return to the editor to add some.');
    }
    final enabled = widget.book.entries.where((entry) => entry.enabled);
    if (enabled.isEmpty) {
      return s.text('所有词条均已停用，请返回编辑器启用。', 'All entries are disabled. Return to the editor to enable them.');
    }
    final supported = enabled.where((entry) => entry.runtimeSupported);
    if (supported.isEmpty) {
      return s.text('已启用的词条都含暂不支持的设置，请返回编辑器调整。', 'All enabled entries use unsupported settings. Return to the editor to adjust them.');
    }
    if (!supported.any((entry) => entry.content.trim().isNotEmpty)) {
      return s.text('词条正文为空，请返回编辑器填写。', 'Entry content is empty. Return to the editor to fill it in.');
    }
    return null;
  }

  bool get _canRun {
    final enabled = widget.book.entries.where((entry) => entry.enabled);
    final supported = enabled.where((entry) => entry.runtimeSupported);
    return widget.book.entries.isNotEmpty &&
        enabled.isNotEmpty &&
        supported.isNotEmpty &&
        supported.any((entry) => entry.content.trim().isNotEmpty) &&
        _sample.text.trim().isNotEmpty;
  }

  Future<void> _run() async {
    if (!_canRun) return;
    final form = _characterForm.currentState;
    if (_showCharacter && (form == null || !validateAndReveal(context, form))) {
      return;
    }
    final name = _characterName.text;
    final alias = _characterAlias.text;
    final tags = worldbookFilterSelectorsFromText(_characterTags.text);
    final character = _showCharacter &&
            (name.isNotEmpty || alias.isNotEmpty || tags.isNotEmpty)
        ? WorldbookCharacterContext(name: name, aliases: [alias], tags: tags)
        : null;
    FocusManager.instance.primaryFocus?.unfocus();
    await _model.run(widget.book, character: character);
  }

  Widget _inputs(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);
    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('worldbook-trial-sample'),
          controller: _sample,
          onChanged: _model.setSample,
          minLines: 3,
          maxLines: 6,
          maxLength: ResourceCatalogLimits.sample,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            labelText: s.text('最近对话', 'Recent Messages'),
            helperText: s.text('每行一条消息，从旧到新', 'One message per line, oldest to newest'),
            helperMaxLines: 2,
            alignLabelWithHint: true,
          ),
        ),
        if (_showCharacter) ...[
          const SizedBox(height: 12),
          _characterFields(s),
        ],
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          expandedAlignment: Alignment.centerLeft,
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text(s.text('试算范围', 'Trial Scope')),
          children: [
            if (_showCharacter)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  s.text('不填角色时，跳过限定了角色的词条。', 'Entries filtered by character are skipped when empty.'),
                  style: mutedStyle,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (widget.book.source?.bookSettings.scanDepth) {
                  final depth? => s.text(
                    '在最近 $depth 条消息里找关键词。',
                    'Scanning keywords in the last $depth messages.',
                  ),
                  null => s.text('扫描范围使用默认值。', 'Using default scan depth.'),
                },
                style: mutedStyle,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (widget.book.source?.bookSettings.recursiveScanning) {
                  true => s.text('词条可以触发其他词条。', 'Entries can trigger other entries.'),
                  false => s.text('词条不会触发其他词条。', 'Entries will not trigger other entries.'),
                  null => s.text('词条连锁触发使用默认设置。', 'Recursive scanning uses default settings.'),
                },
                style: mutedStyle,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (widget.book.source?.bookSettings.tokenBudget) {
                  final budget? => s.text('长度上限 $budget Token。', 'Token budget: $budget tokens.'),
                  null => s.text('未设长度上限。', 'No token budget set.'),
                },
                style: mutedStyle,
              ),
            ),
            Text(
              s.text('试算不保存、不联网，只扫描上面填写的对话。', 'Trial runs locally without saving or network access.'),
              style: mutedStyle,
            ),
          ],
        ),
        if (_unavailableReason(s) case final reason?) ...[
          const SizedBox(height: 8),
          Text(
            reason,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('worldbook-trial-run'),
              onPressed: _canRun ? _run : null,
              icon: const Icon(Icons.play_arrow),
              label: Text(
                _model.busy
                    ? s.text('重新试算', 'Run Again')
                    : s.text('开始试算', 'Run Trial'),
              ),
            ),
            if (_model.busy)
              TextButton(
                onPressed: _model.cancel,
                child: Text(s.text('取消试算', 'Cancel Trial')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _characterFields(NyxStrings s) => Form(
    key: _characterForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: const Key('worldbook-trial-character-name'),
          controller: _characterName,
          onChanged: (_) => _model.cancel(),
          decoration: InputDecoration(
            labelText: s.text('角色名', 'Character Name'),
            errorMaxLines: 2,
          ),
          validator: _characterLabelProblem,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('worldbook-trial-character-alias'),
          controller: _characterAlias,
          onChanged: (_) => _model.cancel(),
          decoration: InputDecoration(
            labelText: s.text('头像文件名', 'Avatar Filename'),
            helperText: s.text('不含后缀', 'Without extension'),
            helperMaxLines: 2,
            errorMaxLines: 2,
          ),
          validator: _characterLabelProblem,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('worldbook-trial-character-tags'),
          controller: _characterTags,
          onChanged: (_) => _model.cancel(),
          maxLines: 4,
          minLines: 1,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            labelText: s.text('角色标签', 'Character Tags'),
            helperText: s.text('每行一个', 'One per line'),
            helperMaxLines: 2,
            errorMaxLines: 2,
            alignLabelWithHint: true,
          ),
          validator: (value) => worldbookFilterSelectorsProblem(
            worldbookFilterSelectorsFromText(value ?? ''),
          ),
        ),
      ],
    ),
  );

  String? _characterLabelProblem(String? value) => value == null || value.isEmpty
      ? null : worldbookFilterSelectorsProblem([value]);

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.text('试算世界书', 'Worldbook Trial'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: s.text('关闭试算', 'Close Trial'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListenableBuilder(
                listenable: _model,
                builder: (context, _) => ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    _inputs(context),
                    if (_model.busy)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: LinearProgressIndicator(),
                      ),
                    if (_model.error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: NyxStatusBanner(compact: true, message: error),
                      ),
                    if (_model.result case final result?) _TrialResult(result),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrialResult extends StatelessWidget {
  const _TrialResult(this.result);
  final WorldbookTrialResult result;

  int get _scanDepth => (result.scanSettings.scanDepthOverride ??
      result.bookSettings.scanDepth ?? result.scanSettings.scanDepth).clamp(
        0, WorldbookEntry.maxScanDepth,
      ).toInt();

  String _scanDepthSource(NyxStrings s) => result.scanSettings.scanDepthOverride != null
      ? s.text('会话设置', 'Session Setting')
      : result.bookSettings.scanDepth != null
      ? s.text('世界书设置', 'Worldbook Setting')
      : s.text('默认值', 'Default');

  String _recursion(NyxStrings s) =>
      (result.bookSettings.recursiveScanning ?? result.scanSettings.recursive)
          ? s.text('开启', 'On')
          : s.text('关闭', 'Off');

  bool get _missingTokenizer => !result.tokenizerAvailable ||
      result.unappliedTokenBudgetBookIds.isNotEmpty;

  String _tokenBudgetStatus(NyxStrings s) {
    final budget = result.bookSettings.tokenBudget;
    if (budget == null) {
      return result.unappliedBookSettings.contains(WorldbookBookSetting.tokenBudget)
          ? s.text('原文件的长度上限无效，未采用。', 'Original file token budget was invalid and ignored.')
          : s.text('未设长度上限。', 'No token budget set.');
    }
    if (_missingTokenizer) {
      return s.text(
        '长度上限 $budget Token 未生效：当前模型无法计算 Token。',
        'Token budget ($budget) inactive: current model cannot count tokens.',
      );
    }
    return s.text(
      '长度上限 $budget Token 已生效。',
      'Token budget ($budget) active.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);
    final sep = s.isEnglish ? ', ' : '、';
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              s.text('已激活 ${result.entries.length} 个词条', '${result.entries.length} entries activated'),
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: 6),
          Text(s.text('共 ${result.usedCharacters} 字', '${result.usedCharacters} chars total'), style: metaStyle),
          const SizedBox(height: 2),
          Text(
            s.text(
              '扫描最近 $_scanDepth 条消息（${_scanDepthSource(s)}）',
              'Scanned last $_scanDepth messages (${_scanDepthSource(s)})',
            ),
            style: metaStyle,
          ),
          const SizedBox(height: 2),
          Text(
            s.text('连锁触发：${_recursion(s)}', 'Recursive scanning: ${_recursion(s)}'),
            style: metaStyle,
          ),
          if (!result.tokenizerAvailable) ...[
            const SizedBox(height: 2),
            Text(
              s.text('当前模型无法计算 Token 数。', 'Current model cannot count tokens.'),
              style: metaStyle,
            ),
          ],
          const SizedBox(height: 2),
          Text(_tokenBudgetStatus(s), style: metaStyle),
          if (result.unappliedBookSettings.any(
            (setting) => setting != WorldbookBookSetting.tokenBudget,
          ))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                s.text(
                  '原书的${result.unappliedBookSettings.where((setting) => setting != WorldbookBookSetting.tokenBudget).map((setting) => switch (setting) {
                    WorldbookBookSetting.scanDepth => '扫描范围',
                    WorldbookBookSetting.recursiveScanning => '连锁触发',
                    WorldbookBookSetting.tokenBudget => '长度上限',
                  }).join(sep)}设置无效，已按上方设置试算。',
                  'Invalid original settings (${result.unappliedBookSettings.where((setting) => setting != WorldbookBookSetting.tokenBudget).map((setting) => switch (setting) {
                    WorldbookBookSetting.scanDepth => 'scan depth',
                    WorldbookBookSetting.recursiveScanning => 'recursive scanning',
                    WorldbookBookSetting.tokenBudget => 'token budget',
                  }).join(sep)}) ignored; using settings above.',
                ),
                style: metaStyle,
              ),
            ),
          if (result.entries.isNotEmpty) const SizedBox(height: 10),
          for (final entry in result.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${entry.name.isEmpty ? s.text('未命名词条', 'Untitled Entry') : entry.name} · '
                '${s.text('扫描最近 ${entry.scanDepth ?? _scanDepth} 条', 'Scan last ${entry.scanDepth ?? _scanDepth}')}'
                '${entry.ignoreBudget ? s.text(' · 不受长度上限', ' · Ignores budget') : ''}',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          if (result.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                s.text('没有词条被触发，可修改对话或调整关键词。', 'No entries triggered. Try editing messages or keywords.'),
                style: metaStyle,
              ),
            ),
          for (final (title, text) in [
            (s.text('角色设定之前', 'Before Character'), result.lore.before.join('\n')),
            (s.text('角色设定之后', 'After Character'), result.lore.after.join('\n')),
            (s.text('示例对话之前', 'Before Examples'), result.lore.examplesTop.join('\n')),
            (s.text('示例对话之后', 'After Examples'), result.lore.examplesBottom.join('\n')),
            (s.text('作者注释之前', "Before Author's Note"), result.lore.beforeAuthorNote.join('\n')),
            (s.text('作者注释之后', "After Author's Note"), result.lore.afterAuthorNote.join('\n')),
            for (final outlet in result.lore.outlets.entries)
              (s.text('插槽 · ${outlet.key}', 'Outlet · ${outlet.key}'), outlet.value.join('\n')),
            for (final block in result.lore.atDepth)
              (
                s.text(
                  '插入对话 · 深度 ${block.depth} · ${switch (block.role.name) {
                    'user' => '用户',
                    'assistant' => '角色',
                    _ => '系统',
                  }}',
                  'In-Chat · Depth ${block.depth} · ${switch (block.role.name) {
                    'user' => 'User',
                    'assistant' => 'Assistant',
                    _ => 'System',
                  }}',
                ),
                block.text,
              ),
          ])
            if (text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: SelectableText(text),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
