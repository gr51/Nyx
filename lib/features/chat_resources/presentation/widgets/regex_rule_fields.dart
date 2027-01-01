// 正则规则编辑页的字段：查找与替换、作用的文本与改写范围、进阶的深度、剔除与宏选项。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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

  String? _checkPattern(String? value, NyxStrings s) {
    final text = value ?? '';
    if (text.isEmpty) return s.text('请填写查找式', 'Please enter a pattern');
    if (text.contains('\u0000')) {
      return s.text('查找式包含无效字符', 'Pattern contains invalid characters');
    }
    if (text.length > ResourceCatalogLimits.pattern) {
      return s.text('查找式超出长度限制', 'Pattern exceeds maximum length');
    }
    final problem = diagnoseRegexRulePattern(text, draft.choices.value.macroMode);
    return problem == null ? null : regexPatternProblemMessage(problem, s);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NyxFieldLabel(s.text('查找', 'Find'), required: true),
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
          decoration: InputDecoration(
            hintText: s.text('/表达式/g', '/pattern/g'),
            helperText: s.text(
              '斜杠后可写 g、i、m、s、u；不加 g 只替换第一处',
              'Flags g, i, m, s, u allowed after slash; omit g to replace first match only',
            ),
            helperMaxLines: 2,
            errorMaxLines: 2,
            counterText: '',
          ),
          validator: (value) => _checkPattern(value, s),
        ),
        const SizedBox(height: 14),
        NyxFieldLabel(s.text('替换为', 'Replace With')),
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
          decoration: InputDecoration(
            hintText: s.text(r'例：$1 或留空删除匹配内容', r'e.g. $1, or leave empty to delete'),
            helperText: s.text(
              r'$1、$<名称> 代入分组，{{match}} 代入整段；留空即删除',
              r'Use $1 or $<name> for groups, {{match}} for full match; empty deletes',
            ),
            helperMaxLines: 2,
            errorMaxLines: 2,
            counterText: '',
          ),
          validator: (value) => (value ?? '').contains('\u0000')
              ? s.text('替换文本包含无效字符', 'Replacement contains invalid characters')
              : null,
        ),
      ],
    );
  }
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ValueListenableBuilder(
      valueListenable: draft.choices,
      builder: (context, chosen, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.text('作用于', 'Applies To'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          FormField<void>(
            // Checked against the draft, which the chips change directly.
            validator: (_) => draft.choices.value.placements.isEmpty
                ? s.text('至少选择一项', 'Select at least one')
                : null,
            builder: (field) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final (placement, label) in regexPlacementOptionsFor(s))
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
            label: s.text('改写范围', 'Rewrite Scope'),
            value: chosen.scope,
            options: regexScopeOptionsFor(s),
            onChanged: (value) =>
                draft.choose((rule) => rule.copyWith(scope: value)),
          ),
          SwitchListTile(
            key: const Key('regex-enabled'),
            contentPadding: EdgeInsets.zero,
            title: Text(s.text('启用', 'Enabled')),
            value: chosen.enabled,
            onChanged: (value) =>
                draft.choose((rule) => rule.copyWith(enabled: value)),
          ),
        ],
      ),
    );
  }
}

/// Which messages a rule reaches by depth, what it trims from groups, and
/// how macros in its pattern are read.
class RegexAdvancedFields extends StatelessWidget {
  const RegexAdvancedFields({super.key, required this.draft});

  final RegexRuleDraft draft;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ValueListenableBuilder(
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
                label: s.text('最小深度', 'Min Depth'),
                helper: s.text('最新一条为 0，留空不限', '0 for latest; empty for unlimited'),
              );
              final maxField = PromptNumberField(
                key: const Key('regex-max-depth'),
                controller: draft.maxDepth,
                max: ResourceCatalogLimits.regexDepth,
                optional: true,
                label: s.text('最大深度', 'Max Depth'),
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
            decoration: InputDecoration(
              labelText: s.text('从分组中剔除', 'Trim Out Strings'),
              helperText: s.text('每行一段文字，代入分组前先删去', 'One per line; stripped from groups before substitution'),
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
            title: Text(s.text('替换文本按原文插入', 'Literal Replacement')),
            value: chosen.literalReplacement,
            onChanged: (value) =>
                draft.choose((rule) => rule.copyWith(literalReplacement: value)),
          ),
          SwitchListTile(
            key: const Key('regex-run-on-edit'),
            contentPadding: EdgeInsets.zero,
            title: Text(s.text('手动编辑消息时运行', 'Run on Edit')),
            value: chosen.runOnEdit,
            onChanged: (value) =>
                draft.choose((rule) => rule.copyWith(runOnEdit: value)),
          ),
          const SizedBox(height: 16),
          OptionField<RegexMacroMode>(
            key: const Key('regex-macros'),
            label: s.text('查找式里的宏', 'Macros in Pattern'),
            value: chosen.macroMode,
            options: regexMacroOptionsFor(s),
            onChanged: (value) =>
                draft.choose((rule) => rule.copyWith(macroMode: value)),
          ),
        ],
      ),
    );
  }
}
