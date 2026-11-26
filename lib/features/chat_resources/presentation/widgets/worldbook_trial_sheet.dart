// 展示世界书草稿的独立离线试算，只接受上层注入的运行器，不访问会话或存储。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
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
  final _sample = TextEditingController();
  late final _model = WorldbookTrialViewModel(widget.createRunner());
  @override
  void dispose() {
    _model.dispose();
    _sample.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '世界书离线试算',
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
          Expanded(
            child: ListenableBuilder(
              listenable: _model,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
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
                      labelText: '示例最近对话',
                      helperText: '每个非空行一条消息，由旧到新',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text('试算范围'),
                    children: [
                      Text(
                        '只试算本书草稿，不保存、不联网。使用默认扫描与预算、固定概率种子；角色名“角色”、用户名“用户”、时间固定为 2000-01-01 UTC。没有角色、人设字段或作者备注；Outlet 仅展示聚合。未执行预设与正则，结果可能与会话不同。',
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    children: [
                      FilledButton.icon(
                        key: const Key('worldbook-trial-run'),
                        onPressed: () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          _model.run(widget.book);
                        },
                        icon: const Icon(Icons.play_arrow),
                        label: Text(_model.busy ? '重新试算' : '开始试算'),
                      ),
                      if (_model.busy)
                        TextButton(
                          onPressed: _model.cancel,
                          child: const Text('取消试算'),
                        ),
                    ],
                  ),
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
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            '已激活 ${result.entries.length} 个词条',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '预算计数 ${result.usedCharacters} / ${WorldbookTrial.settings.budget} · 普通位置正文 ${result.injectedCharacters} 字符（UTF-16）',
        ),
        for (final entry in result.entries)
          Text(entry.name.isEmpty ? '未命名词条' : entry.name),
        if (result.entries.isEmpty) const Text('本次没有激活词条。'),
        for (final (title, text) in [
          ('角色设定之前', result.lore.before.join('\n')),
          ('角色设定之后', result.lore.after.join('\n')),
          ('示例对话之前', result.lore.examplesTop.join('\n')),
          ('示例对话之后', result.lore.examplesBottom.join('\n')),
          ('作者注释之前 · 需会话备注启用', result.lore.beforeAuthorNote.join('\n')),
          ('作者注释之后 · 需会话备注启用', result.lore.afterAuthorNote.join('\n')),
          for (final outlet in result.lore.outlets.entries)
            ('Outlet · ${outlet.key} · 仅供宏引用', outlet.value.join('\n')),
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
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  SelectableText(text),
                ],
              ),
            ),
      ],
    ),
  );
}
