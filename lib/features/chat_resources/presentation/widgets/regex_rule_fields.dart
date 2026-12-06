// 正则规则编辑页的字段：查找与替换、作用的文本与改写范围、进阶的深度、剔除与宏选项。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/services/regex_rules.dart';
import 'option_field.dart';
import 'regex_labels.dart';
import 'regex_rule_draft.dart';

/// Patterns are read character by character, so they are set in a face that
/// tells them apart.
const _code = TextStyle(fontFamily: 'monospace', height: 1.5);

/// What a rule looks for and what it puts there.
class RegexReplaceFields extends StatelessWidget {
  const RegexReplaceFields({super.key, required this.draft});

  final RegexRuleDraft draft;

  String? _checkPattern(String? value) {
    final text = value ?? '';
    if (text.isEmpty) return '请填写查找式';
    if (text.contains('\u0000')) return '查找式包含无效字符';
    if (text.length > ResourceCatalogLimits.pattern) return '查找式超出长度限制';
    final problem = diagnoseRegexRulePattern(text, draft.choices.value.macroMode);
    return problem == null ? null : regexPatternProblemMessage(problem);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const NyxFieldLabel('查找', required: true),
      TextFormField(
        key: const Key('regex-pattern'),
        controller: draft.pattern,
        style: _code,
        minLines: 1,
        maxLines: 6,
        maxLength: ResourceCatalogLimits.pattern,
        keyboardType: TextInputType.multiline,
        autocorrect: false,
        enableSuggestions: false,
        autovalidateMode: draft.initial.pattern.isNotEmpty
            ? AutovalidateMode.always
            : AutovalidateMode.disabled,
        decoration: const InputDecoration(
          hintText: '/表达式/g',
          helperText: '斜杠后可写 g、i、m、s、u；不加 g 只替换第一处',
          helperMaxLines: 2,
          errorMaxLines: 2,
          counterText: '',
        ),
        validator: _checkPattern,
      ),
      const SizedBox(height: 14),
      const NyxFieldLabel('替换为'),
      TextFormField(
        key: const Key('regex-replacement'),
        controller: draft.replacement,
        style: _code,
        minLines: 2,
        maxLines: 10,
        maxLength: ResourceCatalogLimits.replacement,
        keyboardType: TextInputType.multiline,
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(
          hintText: r'例：$1 或留空删除匹配内容',
          helperText: r'$1、$<名称> 代入分组，{{match}} 代入整段；留空即删除',
          helperMaxLines: 2,
          errorMaxLines: 2,
          counterText: '',
        ),
        validator: (value) =>
            (value ?? '').contains('\u0000') ? '替换文本包含无效字符' : null,
      ),
    ],
  );
}

/// Whose text a rule reads and what its result takes the place of.
class RegexTargetFields extends StatelessWidget {
  const RegexTargetFields({super.key, required this.draft});

  final RegexRuleDraft draft;

  void _toggle(RegexPlacement placement, bool selected) => draft.choose(
    (rule) => rule.copyWith(
      placements: [
        // Kept in the order they are listed, however they were tapped.
        for (final (candidate, _) in regexPlacementOptions)
          if (candidate == placement
              ? selected
              : rule.placements.contains(candidate))
            candidate,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: draft.choices,
    builder: (context, chosen, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('作用于', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        FormField<void>(
          // Checked against the draft, which the chips change directly.
          validator: (_) =>
              draft.choices.value.placements.isEmpty ? '至少选择一项' : null,
          builder: (field) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (placement, label) in regexPlacementOptions)
                    NyxOptionChip(
                      key: Key('regex-placement-${placement.name}'),
                      label: label,
                      selected: chosen.placements.contains(placement),
                      onTap: () {
                        _toggle(
                          placement,
                          !chosen.placements.contains(placement),
                        );
                        field.didChange(null);
                      },
                    ),
                ],
              ),
              if (field.errorText case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 12),
                  child: Text(
                    error,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        OptionField<RegexScope>(
          key: const Key('regex-scope'),
          label: '改写范围',
          value: chosen.scope,
          options: regexScopeOptions,
          onChanged: (value) =>
              draft.choose((rule) => rule.copyWith(scope: value)),
        ),
        SwitchListTile(
          key: const Key('regex-enabled'),
          contentPadding: EdgeInsets.zero,
          title: const Text('启用'),
          value: chosen.enabled,
          onChanged: (value) =>
              draft.choose((rule) => rule.copyWith(enabled: value)),
        ),
      ],
    ),
  );
}

/// Which messages a rule reaches by depth, what it trims from groups, and
/// how macros in its pattern are read.
class RegexAdvancedFields extends StatelessWidget {
  const RegexAdvancedFields({super.key, required this.draft});

  final RegexRuleDraft draft;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: draft.choices,
    builder: (context, chosen, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(
              context,
            ).scale(1).clamp(1.0, 1.5);
            final singleColumn =
                (constraints.maxWidth - 12) / 2 < 140 * textScale;
            final minField = PromptNumberField(
              key: const Key('regex-min-depth'),
              controller: draft.minDepth,
              max: ResourceCatalogLimits.regexDepth,
              optional: true,
              label: '最小深度',
              helper: '最新一条为 0，留空不限',
            );
            final maxField = PromptNumberField(
              key: const Key('regex-max-depth'),
              controller: draft.maxDepth,
              max: ResourceCatalogLimits.regexDepth,
              optional: true,
              label: '最大深度',
              helper: null,
            );
            if (singleColumn) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [minField, const SizedBox(height: 12), maxField],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: minField),
                const SizedBox(width: 12),
                Expanded(child: maxField),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          key: const Key('regex-trim'),
          controller: draft.trimStrings,
          style: _code,
          minLines: 1,
          maxLines: 6,
          keyboardType: TextInputType.multiline,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: '从分组中剔除',
            helperText: '每行一段文字，代入分组前先删去',
            helperMaxLines: 2,
            errorMaxLines: 2,
            alignLabelWithHint: true,
          ),
          validator: (value) =>
              regexTrimStringsProblem(regexTrimStringsFromText(value ?? '')),
        ),
        SwitchListTile(
          key: const Key('regex-literal-replacement'),
          contentPadding: EdgeInsets.zero,
          title: const Text('替换文本按原文插入'),
          value: chosen.literalReplacement,
          onChanged: (value) =>
              draft.choose((rule) => rule.copyWith(literalReplacement: value)),
        ),
        SwitchListTile(
          key: const Key('regex-run-on-edit'),
          contentPadding: EdgeInsets.zero,
          title: const Text('手动编辑消息时运行'),
          value: chosen.runOnEdit,
          onChanged: (value) =>
              draft.choose((rule) => rule.copyWith(runOnEdit: value)),
        ),
        const SizedBox(height: 16),
        OptionField<RegexMacroMode>(
          key: const Key('regex-macros'),
          label: '查找式里的宏',
          value: chosen.macroMode,
          options: regexMacroOptions,
          onChanged: (value) =>
              draft.choose((rule) => rule.copyWith(macroMode: value)),
        ),
      ],
    ),
  );
}
