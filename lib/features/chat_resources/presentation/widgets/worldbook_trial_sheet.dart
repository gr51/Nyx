// 展示世界书草稿的独立离线试算，只接受上层注入的运行器，不访问会话或存储。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/form_scroll.dart';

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

  String? get _unavailableReason {
    if (widget.book.entries.isEmpty) {
      return '还没有词条，请返回编辑器添加。';
    }
    final enabled = widget.book.entries.where((entry) => entry.enabled);
    if (enabled.isEmpty) {
      return '所有词条均已停用，请返回编辑器启用。';
    }
    final supported = enabled.where((entry) => entry.runtimeSupported);
    if (supported.isEmpty) {
      return '已启用的词条都含暂不支持的设置，请返回编辑器调整。';
    }
    if (!supported.any((entry) => entry.content.trim().isNotEmpty)) {
      return '词条正文为空，请返回编辑器填写。';
    }
    return null;
  }

  bool get _canRun =>
      _unavailableReason == null && _sample.text.trim().isNotEmpty;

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
          decoration: const InputDecoration(
            labelText: '最近对话',
            helperText: '每行一条消息，从旧到新',
            helperMaxLines: 2,
            alignLabelWithHint: true,
          ),
        ),
        if (_showCharacter) ...[
          const SizedBox(height: 12),
          _characterFields(),
        ],
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          expandedAlignment: Alignment.centerLeft,
          shape: const Border(),
          collapsedShape: const Border(),
          title: const Text('试算范围'),
          children: [
            if (_showCharacter)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('不填角色时，跳过限定了角色的词条。', style: mutedStyle),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (widget.book.source?.bookSettings.scanDepth) {
                  final depth? => '在最近 $depth 条消息里找关键词。',
                  null => '扫描范围使用默认值。',
                },
                style: mutedStyle,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (widget.book.source?.bookSettings.recursiveScanning) {
                  true => '词条可以触发其他词条。',
                  false => '词条不会触发其他词条。',
                  null => '词条连锁触发使用默认设置。',
                },
                style: mutedStyle,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (widget.book.source?.bookSettings.tokenBudget) {
                  final budget? => '长度上限 $budget Token。',
                  null => '未设长度上限。',
                },
                style: mutedStyle,
              ),
            ),
            Text('试算不保存、不联网，只扫描上面填写的对话。', style: mutedStyle),
          ],
        ),
        if (_unavailableReason case final reason?) ...[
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
              label: Text(_model.busy ? '重新试算' : '开始试算'),
            ),
            if (_model.busy)
              TextButton(onPressed: _model.cancel, child: const Text('取消试算')),
          ],
        ),
      ],
    );
  }

  Widget _characterFields() => Form(
    key: _characterForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: const Key('worldbook-trial-character-name'),
          controller: _characterName,
          onChanged: (_) => _model.cancel(),
          decoration: const InputDecoration(
            labelText: '角色名',
            errorMaxLines: 2,
          ),
          validator: _characterLabelProblem,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('worldbook-trial-character-alias'),
          controller: _characterAlias,
          onChanged: (_) => _model.cancel(),
          decoration: const InputDecoration(
            labelText: '头像文件名',
            helperText: '不含后缀',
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
          decoration: const InputDecoration(
            labelText: '角色标签',
            helperText: '每行一个',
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
  Widget build(BuildContext context) => SafeArea(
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
                    '试算世界书',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭试算',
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
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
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

class _TrialResult extends StatelessWidget {
  const _TrialResult(this.result);
  final WorldbookTrialResult result;

  int get _scanDepth => (result.scanSettings.scanDepthOverride ??
      result.bookSettings.scanDepth ?? result.scanSettings.scanDepth).clamp(
        0, WorldbookEntry.maxScanDepth,
      ).toInt();

  String get _scanDepthSource => result.scanSettings.scanDepthOverride != null
      ? '会话设置'
      : result.bookSettings.scanDepth != null ? '世界书设置' : '默认值';

  String get _recursion =>
      (result.bookSettings.recursiveScanning ?? result.scanSettings.recursive)
          ? '开启' : '关闭';

  bool get _missingTokenizer => !result.tokenizerAvailable ||
      result.unappliedTokenBudgetBookIds.isNotEmpty;

  String get _tokenBudgetStatus {
    final budget = result.bookSettings.tokenBudget;
    if (budget == null) {
      return result.unappliedBookSettings.contains(WorldbookBookSetting.tokenBudget)
          ? '原文件的长度上限无效，未采用。'
          : '未设长度上限。';
    }
    if (_missingTokenizer) {
      return '长度上限 $budget Token 未生效：当前模型无法计算 Token。';
    }
    return '长度上限 $budget Token 已生效。';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
              '已激活 ${result.entries.length} 个词条',
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: 6),
          Text('共 ${result.usedCharacters} 字', style: metaStyle),
          const SizedBox(height: 2),
          Text('扫描最近 $_scanDepth 条消息（$_scanDepthSource）', style: metaStyle),
          const SizedBox(height: 2),
          Text('连锁触发：$_recursion', style: metaStyle),
          if (!result.tokenizerAvailable) ...[
            const SizedBox(height: 2),
            Text('当前模型无法计算 Token 数。', style: metaStyle),
          ],
          const SizedBox(height: 2),
          Text(_tokenBudgetStatus, style: metaStyle),
          if (result.unappliedBookSettings.any(
            (setting) => setting != WorldbookBookSetting.tokenBudget,
          ))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '原书的${result.unappliedBookSettings.where((setting) => setting != WorldbookBookSetting.tokenBudget).map((setting) => switch (setting) {
                  WorldbookBookSetting.scanDepth => '扫描范围',
                  WorldbookBookSetting.recursiveScanning => '连锁触发',
                  WorldbookBookSetting.tokenBudget => '长度上限',
                }).join('、')}设置无效，已按上方设置试算。',
                style: metaStyle,
              ),
            ),
          if (result.entries.isNotEmpty) const SizedBox(height: 10),
          for (final entry in result.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${entry.name.isEmpty ? '未命名词条' : entry.name} · '
                '扫描最近 ${entry.scanDepth ?? _scanDepth} 条'
                '${entry.ignoreBudget ? ' · 不受长度上限' : ''}',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          if (result.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '没有词条被触发，可修改对话或调整关键词。',
                style: metaStyle,
              ),
            ),
          for (final (title, text) in [
            ('角色设定之前', result.lore.before.join('\n')),
            ('角色设定之后', result.lore.after.join('\n')),
            ('示例对话之前', result.lore.examplesTop.join('\n')),
            ('示例对话之后', result.lore.examplesBottom.join('\n')),
            ('作者注释之前', result.lore.beforeAuthorNote.join('\n')),
            ('作者注释之后', result.lore.afterAuthorNote.join('\n')),
            for (final outlet in result.lore.outlets.entries)
              ('插槽 · ${outlet.key}', outlet.value.join('\n')),
            for (final block in result.lore.atDepth)
              (
                '插入对话 · 深度 ${block.depth} · ${switch (block.role.name) {
                  'user' => '用户',
                  'assistant' => '角色',
                  _ => '系统',
                }}',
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
