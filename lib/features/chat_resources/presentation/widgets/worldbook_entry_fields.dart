// 组装词条触发、角色筛选、发送位置与进阶匹配字段。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/worldbook_compatibility.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';
import 'option_field.dart';
import 'worldbook_entry_draft.dart';
import 'worldbook_labels.dart';

String? _localizedKeyProblem(String? problem, NyxStrings? s) {
  if (problem == null || s == null || !s.isEnglish) return problem;
  return switch (problem) {
    '最多 ${ResourceCatalogLimits.keys} 个关键词' =>
      'Use no more than ${ResourceCatalogLimits.keys} keywords',
    '每个关键词最多 ${ResourceCatalogLimits.keyLength} 个字符，不能包含控制字符' =>
      'Each keyword must be at most ${ResourceCatalogLimits.keyLength} characters and contain no control characters',
    '最多 ${ResourceCatalogLimits.keys} 项' =>
      'Use no more than ${ResourceCatalogLimits.keys} items',
    '每项最多 ${ResourceCatalogLimits.keyLength} 个字符，不能包含控制字符' =>
      'Each item must be at most ${ResourceCatalogLimits.keyLength} characters and contain no control characters',
    _ => problem,
  };
}

/// Whether an entry activates always or by keys, and those keys.
class WorldbookTriggerFields extends StatelessWidget {
  const WorldbookTriggerFields({super.key, required this.draft});

  final WorldbookEntryDraft draft;

  String? _checkKeys(String? value, {required bool required, NyxStrings? s}) {
    final keys = worldbookKeysFromText(value ?? '');
    if (required && keys.isEmpty) {
      return s?.text('请填写至少一个关键词', 'Please enter at least one keyword') ??
          '请填写至少一个关键词';
    }
    return _localizedKeyProblem(worldbookKeysProblem(keys), s);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ValueListenableBuilder(
      valueListenable: draft.choices,
      builder: (context, chosen, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.text('触发', 'Trigger'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          NyxSegmentedControl<bool>(
            segments: [
              NyxSegment(value: false, label: s.text('关键词', 'Keywords')),
              NyxSegment(value: true, label: s.text('常驻', 'Constant')),
            ],
            selected: chosen.constant,
            onChanged: (value) =>
                draft.choose((entry) => entry.copyWith(constant: value)),
          ),
          RevealedFields(
            visible: !chosen.constant,
            child: Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NyxFieldLabel(s.text('关键词', 'Keywords'), required: true),
                  TextFormField(
                    key: const Key('worldbook-entry-keys'),
                    controller: draft.keys,
                    minLines: 2,
                    maxLines: 6,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      hintText: s.text('每行一个触发词', 'One keyword per line'),
                      helperText: s.text(
                        '每行一个，扫描内容中出现任意一个即触发',
                        'One per line; triggers when any appears in scanned text',
                      ),
                      helperMaxLines: 2,
                      errorMaxLines: 2,
                    ),
                    validator: (value) =>
                        _checkKeys(value, required: true, s: s),
                  ),
                  const SizedBox(height: 16),
                  NyxFieldLabel(s.text('附加关键词', 'Secondary Keywords')),
                  TextFormField(
                    key: const Key('worldbook-entry-secondary'),
                    controller: draft.secondaryKeys,
                    minLines: 1,
                    maxLines: 6,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      hintText: s.text('可选，每行一个', 'Optional, one per line'),
                      helperText: s.text(
                        '每行一个，留空则不检查',
                        'One per line; leave empty to skip',
                      ),
                      helperMaxLines: 2,
                      errorMaxLines: 2,
                    ),
                    validator: (value) =>
                        _checkKeys(value, required: false, s: s),
                  ),
                  const SizedBox(height: 16),
                  OptionField<WorldbookKeyLogic>(
                    key: const Key('worldbook-entry-logic'),
                    label: s.text('附加关键词需要', 'Secondary Keyword Logic'),
                    value: chosen.logic,
                    options: worldbookLogicOptionsFor(s),
                    onChanged: (value) =>
                        draft.choose((entry) => entry.copyWith(logic: value)),
                  ),
                ],
              ),
            ),
          ),
          if (!chosen.compatibility.characterFilter) ...[
            const SizedBox(height: 16),
            _CharacterFilterFields(
              draft: draft,
              mode: chosen.compatibility.characterFilterRule?.isExclude,
            ),
          ],
        ],
      ),
    );
  }
}

class _CharacterFilterFields extends StatelessWidget {
  const _CharacterFilterFields({required this.draft, required this.mode});

  final WorldbookEntryDraft draft;
  final bool? mode;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionField<bool?>(
          key: const Key('worldbook-entry-character-filter'),
          label: s.text('角色筛选', 'Character Filter'),
          value: mode,
          options: [
            (null, s.text('不限', 'Any')),
            (false, s.text('仅包含', 'Include Only')),
            (true, s.text('排除', 'Exclude')),
          ],
          onChanged: draft.setFilterMode,
        ),
        if (mode != null) ...[
          const SizedBox(height: 16),
          TextFormField(
            key: const Key('worldbook-entry-filter-names'),
            controller: draft.filterNames,
            maxLines: 4,
            minLines: 1,
            decoration: InputDecoration(
              labelText: s.text('角色名称', 'Character Names'),
              helperText: s.text(
                '每行一个角色名或头像文件名（不含后缀）',
                'One character name or avatar filename (without extension) per line',
              ),
              helperMaxLines: 2,
              errorMaxLines: 2,
              alignLabelWithHint: true,
            ),
            validator: (value) {
              final names = worldbookFilterSelectorsFromText(value ?? '');
              return _localizedKeyProblem(
                    worldbookFilterSelectorsProblem(names),
                    s,
                  ) ??
                  (names.isEmpty &&
                          worldbookFilterSelectorsFromText(draft.filterTags.text).isEmpty
                      ? s.text('请填写角色名称或标签', 'Please enter character names or tags')
                      : null);
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const Key('worldbook-entry-filter-tags'),
            controller: draft.filterTags,
            maxLines: 4,
            minLines: 1,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(
              labelText: s.text('角色标签', 'Character Tags'),
              helperText: s.text(
                '每行一个，按角色卡标签原值匹配。两栏都填写时，需分别通过。',
                'One per line, matched literally against card tags. Both fields must pass when set.',
              ),
              helperMaxLines: 2,
              errorMaxLines: 2,
              alignLabelWithHint: true,
            ),
            validator: (value) => _localizedKeyProblem(
              worldbookFilterSelectorsProblem(
                worldbookFilterSelectorsFromText(value ?? ''),
              ),
              s,
            ),
          ),
        ],
      ],
    );
  }
}

/// Where an activated entry is sent, in what order, and how likely.
class WorldbookPlacementFields extends StatelessWidget {
  const WorldbookPlacementFields({super.key, required this.draft});

  final WorldbookEntryDraft draft;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ValueListenableBuilder(
      valueListenable: draft.choices,
      builder: (context, chosen, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OptionField<(WorldbookPosition?, WorldbookExternalPosition?)>(
            key: const Key('worldbook-entry-position'),
            label: s.text('位置', 'Position'),
            value: (
              chosen.compatibility.position == null ? chosen.position : null,
              chosen.compatibility.position,
            ),
            options: [
              for (final (position, label) in worldbookPositionOptionsFor(s))
                ((position, null), label),
              for (final external in [
                WorldbookExternalPosition.beforeAuthorNote,
                WorldbookExternalPosition.afterAuthorNote,
                WorldbookExternalPosition.outlet,
              ])
                ((null, external), worldbookExternalPositionLabel(external, s)),
              if (chosen.compatibility.position == WorldbookExternalPosition.unknown)
                (
                  (null, WorldbookExternalPosition.unknown),
                  s.text('未识别的位置（暂不支持）', 'Unrecognized Position (unsupported)'),
                ),
            ],
            onChanged: (value) => draft.choose((entry) => entry.copyWith(
              position: value.$1 ?? entry.position,
              compatibility: entry.compatibility.copyWith(position: () => value.$2),
            )),
          ),
          if (chosen.compatibility.position == WorldbookExternalPosition.beforeAuthorNote ||
              chosen.compatibility.position == WorldbookExternalPosition.afterAuthorNote)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                s.text(
                  '需启用作者注释；跟随其深度和身份。',
                  "Enable Author's Note to use this position; it follows its depth and role.",
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (chosen.compatibility.position == WorldbookExternalPosition.outlet) ...[
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('worldbook-entry-outlet-name'),
              controller: draft.outletName,
              maxLength: ResourceCatalogLimits.keyLength,
              decoration: InputDecoration(
                labelText: s.text('插槽名称', 'Outlet Name'),
                helperText: s.text('在提示词中用 {{outlet::名称}} 引用', 'Reference in prompts with {{outlet::name}}'),
                helperMaxLines: 2,
                errorMaxLines: 2,
              ),
              validator: (value) {
                final name = value ?? '';
                final initial = draft.initial.compatibility;
                if (name == initial.outletName &&
                    initial.position == WorldbookExternalPosition.outlet &&
                    (name.trim().isEmpty ||
                        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name))) {
                  return null;
                }
                if (name.trim().isEmpty) {
                  return s.text('请填写插槽名称', 'Please enter an outlet name');
                }
                return name.trim().isEmpty || name != name.trim() ||
                    RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)
                    ? s.text('插槽名称无效', 'Invalid outlet name')
                    : null;
              },
              onChanged: (value) => draft.choose((entry) => entry.copyWith(
                compatibility: entry.compatibility.copyWith(outletName: value),
              )),
            ),
          ],
          RevealedFields(
            visible: chosen.compatibility.position == null &&
                chosen.position == WorldbookPosition.atDepth,
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PromptNumberField(
                    key: const Key('worldbook-entry-depth'),
                    controller: draft.depth,
                    max: WorldbookEntry.maxDepth,
                  ),
                  const SizedBox(height: 20),
                  PromptRoleSelector(
                    role: chosen.role,
                    onChanged: (value) =>
                        draft.choose((entry) => entry.copyWith(role: value)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            key: const Key('worldbook-entry-use-probability'),
            contentPadding: EdgeInsets.zero,
            title: Text(s.text('按概率触发', 'Trigger by Probability')),
            value: chosen.compatibility.useProbability,
            onChanged: (value) => draft.choose((entry) => entry.copyWith(
              compatibility: entry.compatibility.copyWith(useProbability: value),
            )),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final orderField = PromptNumberField(
                key: const Key('worldbook-entry-order'),
                controller: draft.order,
                max: WorldbookEntry.maxOrder,
                label: s.text('次序', 'Order'),
                helper: s.text('数值大的更靠后', 'Higher values appear later'),
              );
              if (!chosen.compatibility.useProbability) {
                return orderField;
              }
              final probabilityField = PromptNumberField(
                key: const Key('worldbook-entry-probability'),
                controller: draft.probability,
                max: 100,
                label: s.text('触发概率（%）', 'Trigger Probability (%)'),
                helper: null,
              );
              final stackVertically =
                  constraints.maxWidth < 300 ||
                  (MediaQuery.textScalerOf(context).scale(14) > 20 &&
                      constraints.maxWidth < 380);
              if (stackVertically) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    orderField,
                    const SizedBox(height: 12),
                    probabilityField,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: orderField),
                  const SizedBox(width: 12),
                  Expanded(child: probabilityField),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

final _controls = RegExp(r'[\x00-\x1f\x7f]');

List<(bool?, String)> _followOptionsFor(NyxStrings s) => [
  (null, s.text('跟随默认', 'Follow Default')),
  (true, s.text('开启', 'On')),
  (false, s.text('关闭', 'Off')),
];

/// How an entry is matched, how it takes part in recursion, and its group.
class WorldbookAdvancedFields extends StatelessWidget {
  const WorldbookAdvancedFields({super.key, required this.draft});

  final WorldbookEntryDraft draft;

  Widget _switch(
    String title,
    bool value,
    WorldbookEntry Function(WorldbookEntry entry, bool value) change, {
    Key? key,
  }) => SwitchListTile(
    key: key,
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    value: value,
    onChanged: (value) => draft.choose((entry) => change(entry, value)),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final followOptions = _followOptionsFor(s);
    return ValueListenableBuilder(
      valueListenable: draft.choices,
      builder: (context, chosen, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          PromptNumberField(
            key: const Key('worldbook-entry-scan-depth'),
            controller: draft.scanDepth,
            max: WorldbookEntry.maxScanDepth,
            optional: true,
            label: s.text('扫描深度', 'Scan Depth'),
            helper: s.text('最近几条消息内查找，留空沿用默认', 'Recent messages to scan; leave empty for default'),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Expanded(
                child: OptionField<bool?>(
                  key: const Key('worldbook-entry-case'),
                  label: s.text('区分大小写', 'Case Sensitive'),
                  value: chosen.caseSensitive,
                  options: followOptions,
                  onChanged: (value) => draft.choose(
                    (entry) => entry.copyWith(caseSensitive: () => value),
                  ),
                ),
              ),
              Expanded(
                child: OptionField<bool?>(
                  key: const Key('worldbook-entry-whole-words'),
                  label: s.text('全词匹配', 'Match Whole Words'),
                  value: chosen.matchWholeWords,
                  options: followOptions,
                  onChanged: (value) => draft.choose(
                    (entry) => entry.copyWith(matchWholeWords: () => value),
                  ),
                ),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(s.text('同时扫描', 'Also Scan'), style: theme.textTheme.labelMedium),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final source in WorldbookMatchSource.values)
                    NyxOptionChip(
                      key: ValueKey('worldbook-entry-match-${source.name}'),
                      label: worldbookMatchSourceLabel(source, s),
                      selected: chosen.compatibility.matchSources.contains(
                        source,
                      ),
                      compact: true,
                      onTap: () {
                        final active = chosen.compatibility.matchSources
                            .contains(source);
                        draft.choose(
                          (entry) => entry.copyWith(
                            compatibility: entry.compatibility.copyWith(
                              matchSources: {
                                ...entry.compatibility.matchSources.where(
                                  (item) => item != source,
                                ),
                                if (!active) source,
                              },
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(s.text('递归与预算', 'Recursion & Budget'), style: theme.textTheme.labelMedium),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  NyxOptionChip(
                    label: s.text('不被其他词条触发', 'Non-Recursable'),
                    selected: chosen.excludeRecursion,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(excludeRecursion: !e.excludeRecursion),
                    ),
                  ),
                  NyxOptionChip(
                    label: s.text('不触发其他词条', 'Prevent Recursion'),
                    selected: chosen.preventRecursion,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(preventRecursion: !e.preventRecursion),
                    ),
                  ),
                  NyxOptionChip(
                    label: s.text('仅由其他词条触发', 'Delay Until Recursion'),
                    selected: chosen.delayUntilRecursion,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(
                        delayUntilRecursion: !e.delayUntilRecursion,
                      ),
                    ),
                  ),
                  NyxOptionChip(
                    label: s.text('不受长度预算限制', 'Ignore Budget'),
                    selected: chosen.ignoreBudget,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(ignoreBudget: !e.ignoreBudget),
                    ),
                  ),
                ],
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final stickyField = PromptNumberField(
                key: const Key('worldbook-entry-sticky'),
                controller: draft.sticky,
                max: WorldbookEntry.maxTiming,
                optional: true,
                label: s.text('粘滞', 'Sticky'),
                helper: null,
              );
              final cooldownField = PromptNumberField(
                key: const Key('worldbook-entry-cooldown'),
                controller: draft.cooldown,
                max: WorldbookEntry.maxTiming,
                optional: true,
                label: s.text('冷却', 'Cooldown'),
                helper: null,
              );
              final delayField = PromptNumberField(
                key: const Key('worldbook-entry-delay'),
                controller: draft.delay,
                max: WorldbookEntry.maxTiming,
                optional: true,
                label: s.text('延迟', 'Delay'),
                helper: null,
              );
              if (constraints.maxWidth < 300) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [stickyField, cooldownField, delayField],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      Expanded(child: stickyField),
                      Expanded(child: cooldownField),
                      Expanded(child: delayField),
                    ],
                  ),
                  Text(
                    s.text(
                      '单位为消息槽（开场 1，每回合 2），留空或 0 关闭',
                      'In message slots (greeting = 1, turn = 2); empty or 0 to disable',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              );
            },
          ),
          TextFormField(
            key: const Key('worldbook-entry-group'),
            controller: draft.group,
            maxLength: ResourceCatalogLimits.keyLength,
            decoration: InputDecoration(
              labelText: s.text('互斥分组', 'Inclusion Group'),
              helperText: s.text('同组同时触发时只发送一条，逗号分隔', 'Only one entry per group fires at once; comma-separated'),
              helperMaxLines: 2,
              errorMaxLines: 2,
            ),
            validator: (value) => (value ?? '').contains(_controls)
                ? s.text('分组包含无效字符', 'Group contains invalid characters')
                : null,
          ),
          ListenableBuilder(
            listenable: draft.group,
            builder: (context, _) => RevealedFields(
              visible: draft.group.text.trim().isNotEmpty,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  PromptNumberField(
                    key: const Key('worldbook-entry-group-weight'),
                    controller: draft.groupWeight,
                    min: 1,
                    max: WorldbookEntry.maxGroupWeight,
                    label: s.text('分组权重', 'Group Weight'),
                    helper: s.text('权重越大越容易被选中', 'Higher weight increases selection chance'),
                  ),
                  _switch(
                    s.text('按命中关键词计分', 'Use Group Scoring'),
                    chosen.compatibility.useGroupScoring,
                    (entry, value) => entry.copyWith(
                      compatibility: entry.compatibility.copyWith(
                        useGroupScoring: value,
                      ),
                    ),
                    key: const Key('worldbook-entry-group-scoring'),
                  ),
                  _switch(
                    s.text('优先于同组词条', 'Prioritize in Group'),
                    chosen.groupOverride,
                    (entry, value) => entry.copyWith(groupOverride: value),
                    key: const Key('worldbook-entry-group-override'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
