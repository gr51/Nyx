// 为摘要、翻译、后台决策和记忆向量通过底部面板快速分配模型或路由；记忆向量未指定时关闭。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_target.dart';
import '../../domain/models/model_usage_purpose.dart';
import '../view_models/model_settings_view_model.dart';
import '../widgets/model_choices.dart';
import '../widgets/model_connection_failure_notice.dart';

String modelPurposeLabel(ModelUsagePurpose purpose, [BuildContext? context]) {
  String tr(String zh, String en) =>
      context == null ? zh : NyxStrings.tr(context, zh, en);
  return switch (purpose) {
    ModelUsagePurpose.chat => tr('主聊天', 'Main chat'),
    ModelUsagePurpose.summary => tr('记忆摘要', 'Memory summary'),
    ModelUsagePurpose.translate => tr('翻译', 'Translation'),
    ModelUsagePurpose.decision => tr('后台决策', 'Background decision'),
    ModelUsagePurpose.embedding => tr('记忆向量', 'Memory embedding'),
    ModelUsagePurpose.imagePrompt => tr('生图提炼', 'Image prompt extraction'),
  };
}

String _purposeHint(BuildContext context, ModelUsagePurpose purpose) =>
    switch (purpose) {
      ModelUsagePurpose.chat => '',
      ModelUsagePurpose.summary =>
        NyxStrings.tr(context, '生成长期记忆摘要', 'Generate long-term memory summaries'),
      ModelUsagePurpose.translate =>
        NyxStrings.tr(context, '翻译消息和输入', 'Translate messages and input'),
      ModelUsagePurpose.decision =>
        NyxStrings.tr(context, '插件辅助与条件判断', 'Plugin assistance and condition checks'),
      ModelUsagePurpose.embedding => NyxStrings.tr(
        context,
        '仅支持 OpenAI 兼容与 Gemini 的 embedding 模型',
        'Supports OpenAI-compatible and Gemini embedding models only',
      ),
      ModelUsagePurpose.imagePrompt => NyxStrings.tr(
        context,
        '提炼剧情画面、固定画风与出场角色',
        'Extract scene prompts, style, and cast from story',
      ),
    };

String unassignedPurposeLabel(
  ModelUsagePurpose purpose,
  String? main, [
  BuildContext? context,
]) {
  String tr(String zh, String en) =>
      context == null ? zh : NyxStrings.tr(context, zh, en);
  return purpose.inheritsCurrentTarget
      ? tr(
          '沿用主模型${main == null ? '' : '（$main）'}',
          'Inherit main model${main == null ? '' : ' ($main)'}',
        )
      : tr('不使用', 'Disabled');
}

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
    final picked = await showModalBottomSheet<_PurposeChoice>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PurposeTargetSheet(
        purpose: purpose,
        configuration: configuration,
        selected: current,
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
      final theme = Theme.of(context);
      final nyx = context.nyx;
      final s = NyxStrings.of(context);
      final configuration = _model.configuration;
      final main = configuration.label(configuration.currentTarget);
      return PopScope<void>(
        canPop: !_model.saving,
        child: NyxPageScaffold(
          title: s.text('按用途分配模型', 'Assign Models by Purpose'),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              if (_model.busy)
                LinearProgressIndicator(
                  semanticsLabel: s.text('正在保存', 'Saving'),
                ),
              if (_model.error != null)
                ModelConnectionFailureNotice(message: _model.error),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, purpose)
                        in ModelUsagePurpose.assignable.indexed) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 16,
                          color: nyx.border.withValues(alpha: 0.45),
                        ),
                      ListTile(
                        key: ValueKey('model-purpose:${purpose.name}'),
                        title: Text(
                          modelPurposeLabel(purpose, context),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          _purposeHint(context, purpose),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: nyx.muted,
                          ),
                        ),
                        trailing: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: (MediaQuery.sizeOf(context).width * 0.42)
                                .clamp(100.0, 200.0),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              Flexible(
                                child: Text(
                                  configuration.purposeTargets[purpose] == null
                                      ? unassignedPurposeLabel(
                                          purpose,
                                          main,
                                          context,
                                        )
                                      : configuration.label(
                                              configuration
                                                  .purposeTargets[purpose],
                                            ) ??
                                            unassignedPurposeLabel(
                                              purpose,
                                              null,
                                              context,
                                            ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color:
                                        configuration.purposeTargets[purpose] !=
                                            null
                                        ? nyx.accent
                                        : nyx.muted,
                                    fontWeight:
                                        configuration.purposeTargets[purpose] !=
                                            null
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.unfold_more_rounded,
                                size: 18,
                                color: nyx.muted,
                              ),
                            ],
                          ),
                        ),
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

class _PurposeTargetSheet extends StatelessWidget {
  const _PurposeTargetSheet({
    required this.purpose,
    required this.configuration,
    required this.selected,
  });

  final ModelUsagePurpose purpose;
  final ModelConfiguration configuration;
  final ModelTarget? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final choices = configuredTargets(configuration, NyxStrings.of(context));
    final maxHeight = MediaQuery.sizeOf(context).height * 0.65;
    void pop(ModelTarget? target) =>
        Navigator.of(context).pop(_PurposeChoice(target));

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  modelPurposeLabel(purpose, context),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  _purposeHint(context, purpose),
                  style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: nyx.border.withValues(alpha: 0.5)),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.fromLTRB(
                12,
                6,
                12,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                ModelChoiceTile<ModelTarget?>(
                  choice: ModelChoice<ModelTarget?>(
                    value: null,
                    label: purpose.inheritsCurrentTarget
                        ? NyxStrings.tr(context, '沿用主模型', 'Inherit main model')
                        : NyxStrings.tr(context, '不使用', 'Disabled'),
                    keyValue: 'model-purpose-inherit',
                  ),
                  selected: selected == null,
                  onTap: () => pop(null),
                ),
                for (final choice in choices) ...[
                  Divider(
                    height: 1,
                    indent: 16,
                    color: nyx.border.withValues(alpha: 0.4),
                  ),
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
