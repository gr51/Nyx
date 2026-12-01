// 为摘要、翻译、后台决策和记忆向量分别指定模型或路由；记忆向量未指定时关闭。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_target.dart';
import '../../domain/models/model_usage_purpose.dart';
import '../view_models/model_settings_view_model.dart';
import '../widgets/model_choices.dart';
import '../widgets/model_connection_failure_notice.dart';

String modelPurposeLabel(ModelUsagePurpose purpose) => switch (purpose) {
  ModelUsagePurpose.chat => '主聊天',
  ModelUsagePurpose.summary => '记忆摘要',
  ModelUsagePurpose.translate => '翻译',
  ModelUsagePurpose.decision => '后台决策',
  ModelUsagePurpose.embedding => '记忆向量',
};

String _purposeHint(ModelUsagePurpose purpose) => switch (purpose) {
  ModelUsagePurpose.chat => '',
  ModelUsagePurpose.summary => '生成长期记忆摘要',
  ModelUsagePurpose.translate => '翻译消息和输入',
  ModelUsagePurpose.decision => '插件辅助、条件判断等后台请求',
  ModelUsagePurpose.embedding =>
    '为长期记忆计算向量，仅支持 OpenAI 兼容与 Gemini 的 embedding 模型',
};

String unassignedPurposeLabel(ModelUsagePurpose purpose, String? main) =>
    purpose.inheritsCurrentTarget
    ? '沿用主模型${main == null ? '' : '（$main）'}'
    : '不使用';

class ModelPurposePage extends StatefulWidget {
  const ModelPurposePage({super.key, required this.model, this.onChanged});

  final ModelSettingsViewModel model;
  final ValueChanged<ModelConfiguration>? onChanged;

  @override
  State<ModelPurposePage> createState() => _ModelPurposePageState();
}

class _ModelPurposePageState extends State<ModelPurposePage> {
  ModelSettingsViewModel get _model => widget.model;

  Future<void> _pick(ModelUsagePurpose purpose) async {
    if (_model.busy) return;
    final configuration = _model.configuration;
    final current = configuration.purposeTargets[purpose];
    final picked = await Navigator.of(context).push<_PurposeChoice>(
      MaterialPageRoute(
        builder: (_) => _PurposeTargetPicker(
          purpose: purpose,
          configuration: configuration,
          selected: current,
        ),
      ),
    );
    if (!mounted || picked == null || picked.target == current) return;
    final saved = await _model.assignPurpose(purpose, picked.target);
    if (mounted && saved != null) widget.onChanged?.call(saved);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final configuration = _model.configuration;
      final main = configuration.label(configuration.currentTarget);
      return PopScope<void>(
        canPop: !_model.saving,
        child: NyxPageScaffold(
          title: '按用途分配模型',
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              if (_model.busy)
                const LinearProgressIndicator(semanticsLabel: '正在保存'),
              if (_model.error != null)
                ModelConnectionFailureNotice(message: _model.error),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, purpose)
                        in ModelUsagePurpose.assignable.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        key: ValueKey('model-purpose:${purpose.name}'),
                        title: Text(modelPurposeLabel(purpose)),
                        subtitle: Text(
                          configuration.purposeTargets[purpose] == null
                              ? unassignedPurposeLabel(purpose, main)
                              : configuration.label(
                                      configuration.purposeTargets[purpose],
                                    ) ??
                                    unassignedPurposeLabel(purpose, null),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _model.busy ? null : () => _pick(purpose),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 选择结果；target 为 null 表示沿用主模型。
final class _PurposeChoice {
  const _PurposeChoice(this.target);
  final ModelTarget? target;
}

class _PurposeTargetPicker extends StatelessWidget {
  const _PurposeTargetPicker({
    required this.purpose,
    required this.configuration,
    required this.selected,
  });

  final ModelUsagePurpose purpose;
  final ModelConfiguration configuration;
  final ModelTarget? selected;

  @override
  Widget build(BuildContext context) {
    final choices = configuredTargets(configuration);
    void pop(ModelTarget? target) =>
        Navigator.of(context).pop(_PurposeChoice(target));
    return NyxPageScaffold(
      title: modelPurposeLabel(purpose),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(
              _purposeHint(purpose),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ModelChoiceTile<ModelTarget?>(
                  choice: ModelChoice<ModelTarget?>(
                    value: null,
                    label: purpose.inheritsCurrentTarget ? '沿用主模型' : '不使用',
                    keyValue: 'model-purpose-inherit',
                  ),
                  selected: selected == null,
                  onTap: () => pop(null),
                ),
                for (final choice in choices) ...[
                  const Divider(height: 1),
                  ModelChoiceTile<ModelTarget>(
                    choice: choice,
                    selected: choice.value == selected,
                    onTap: () => pop(choice.value),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
