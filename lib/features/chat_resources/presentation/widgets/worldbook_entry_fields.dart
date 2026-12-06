// 组装词条触发、角色筛选、发送位置与进阶匹配字段。
import 'package:material_ui/material_ui.dart';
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

/// Whether an entry activates always or by keys, and those keys.
class WorldbookTriggerFields extends StatelessWidget {
  const WorldbookTriggerFields({super.key, required this.draft});

  final WorldbookEntryDraft draft;

  String? _checkKeys(String? value, {required bool required}) {
    final keys = worldbookKeysFromText(value ?? '');
    if (required && keys.isEmpty) return '请填写至少一个关键词';
    return worldbookKeysProblem(keys);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: draft.choices,
    builder: (context, chosen, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('触发', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        NyxSegmentedControl<bool>(
          segments: const [
            NyxSegment(value: false, label: '关键词'),
            NyxSegment(value: true, label: '常驻'),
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
                const NyxFieldLabel('关键词', required: true),
                TextFormField(
                  key: const Key('worldbook-entry-keys'),
                  controller: draft.keys,
                  minLines: 2,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    hintText: '每行一个触发词',
                    helperText: '每行一个，扫描内容中出现任意一个即触发',
                    helperMaxLines: 2,
                    errorMaxLines: 2,
                  ),
                  validator: (value) => _checkKeys(value, required: true),
                ),
                const SizedBox(height: 16),
                const NyxFieldLabel('附加关键词'),
                TextFormField(
                  key: const Key('worldbook-entry-secondary'),
                  controller: draft.secondaryKeys,
                  minLines: 1,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    hintText: '可选，每行一个',
                    helperText: '每行一个，留空则不检查',
                    helperMaxLines: 2,
                    errorMaxLines: 2,
                  ),
                  validator: (value) => _checkKeys(value, required: false),
                ),
                const SizedBox(height: 16),
                OptionField<WorldbookKeyLogic>(
                  key: const Key('worldbook-entry-logic'),
                  label: '附加关键词需要',
                  value: chosen.logic,
                  options: worldbookLogicOptions,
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

class _CharacterFilterFields extends StatelessWidget {
  const _CharacterFilterFields({required this.draft, required this.mode});

  final WorldbookEntryDraft draft;
  final bool? mode;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OptionField<bool?>(
        key: const Key('worldbook-entry-character-filter'),
        label: '角色筛选',
        value: mode,
        options: const [(null, '不限'), (false, '仅包含'), (true, '排除')],
        onChanged: draft.setFilterMode,
      ),
      if (mode != null) ...[
        const SizedBox(height: 16),
        TextFormField(
          key: const Key('worldbook-entry-filter-names'),
          controller: draft.filterNames,
          maxLines: 4,
          minLines: 1,
          decoration: const InputDecoration(
            labelText: '角色名称',
            helperText: '每行一个角色名或头像文件名（不含后缀）',
            helperMaxLines: 2,
            errorMaxLines: 2,
            alignLabelWithHint: true,
          ),
          validator: (value) {
            final names = worldbookFilterSelectorsFromText(value ?? '');
            return worldbookFilterSelectorsProblem(names) ??
                (names.isEmpty &&
                    worldbookFilterSelectorsFromText(draft.filterTags.text).isEmpty
                    ? '请填写角色名称或标签' : null);
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          key: const Key('worldbook-entry-filter-tags'),
          controller: draft.filterTags,
          maxLines: 4,
          minLines: 1,
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
            labelText: '角色标签',
            helperText: '每行一个，按角色卡标签原值匹配。两栏都填写时，需分别通过。',
            helperMaxLines: 2,
            errorMaxLines: 2,
            alignLabelWithHint: true,
          ),
          validator: (value) => worldbookFilterSelectorsProblem(
            worldbookFilterSelectorsFromText(value ?? ''),
          ),
        ),
      ],
    ],
  );
}

/// Where an activated entry is sent, in what order, and how likely.
class WorldbookPlacementFields extends StatelessWidget {
  const WorldbookPlacementFields({super.key, required this.draft});

  final WorldbookEntryDraft draft;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: draft.choices,
    builder: (context, chosen, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionField<(WorldbookPosition?, WorldbookExternalPosition?)>(
          key: const Key('worldbook-entry-position'),
          label: '位置',
          value: (
            chosen.compatibility.position == null ? chosen.position : null,
            chosen.compatibility.position,
          ),
          options: [
            for (final (position, label) in worldbookPositionOptions)
              ((position, null), label),
            for (final external in [
              WorldbookExternalPosition.beforeAuthorNote,
              WorldbookExternalPosition.afterAuthorNote,
              WorldbookExternalPosition.outlet,
            ])
              ((null, external), worldbookExternalPositionLabel(external)),
            if (chosen.compatibility.position == WorldbookExternalPosition.unknown)
              ((null, WorldbookExternalPosition.unknown), '未识别的位置（暂不支持）'),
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
              '需启用作者注释；跟随其深度和身份。',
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
            decoration: const InputDecoration(
              labelText: '插槽名称',
              helperText: '在提示词中用 {{outlet::名称}} 引用',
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
              if (name.trim().isEmpty) return '请填写插槽名称';
              return name.trim().isEmpty || name != name.trim() ||
                  RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)
                  ? '插槽名称无效' : null;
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
          title: const Text('按概率触发'),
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
              label: '次序',
              helper: '数值大的更靠后',
            );
            if (!chosen.compatibility.useProbability) {
              return orderField;
            }
            final probabilityField = PromptNumberField(
              key: const Key('worldbook-entry-probability'),
              controller: draft.probability,
              max: 100,
              label: '触发概率（%）',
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

final _controls = RegExp(r'[\x00-\x1f\x7f]');

const List<(bool?, String)> _followOptions = [
  (null, '跟随默认'),
  (true, '开启'),
  (false, '关闭'),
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
            label: '扫描深度',
            helper: '最近几条消息内查找，留空沿用默认',
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Expanded(
                child: OptionField<bool?>(
                  key: const Key('worldbook-entry-case'),
                  label: '区分大小写',
                  value: chosen.caseSensitive,
                  options: _followOptions,
                  onChanged: (value) => draft.choose(
                    (entry) => entry.copyWith(caseSensitive: () => value),
                  ),
                ),
              ),
              Expanded(
                child: OptionField<bool?>(
                  key: const Key('worldbook-entry-whole-words'),
                  label: '全词匹配',
                  value: chosen.matchWholeWords,
                  options: _followOptions,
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
              Text('同时扫描', style: theme.textTheme.labelMedium),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final source in WorldbookMatchSource.values)
                    NyxOptionChip(
                      key: ValueKey('worldbook-entry-match-${source.name}'),
                      label: worldbookMatchSourceLabel(source),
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
              Text('递归与预算', style: theme.textTheme.labelMedium),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  NyxOptionChip(
                    label: '不被其他词条触发',
                    selected: chosen.excludeRecursion,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(excludeRecursion: !e.excludeRecursion),
                    ),
                  ),
                  NyxOptionChip(
                    label: '不触发其他词条',
                    selected: chosen.preventRecursion,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(preventRecursion: !e.preventRecursion),
                    ),
                  ),
                  NyxOptionChip(
                    label: '仅由其他词条触发',
                    selected: chosen.delayUntilRecursion,
                    compact: true,
                    onTap: () => draft.choose(
                      (e) => e.copyWith(
                        delayUntilRecursion: !e.delayUntilRecursion,
                      ),
                    ),
                  ),
                  NyxOptionChip(
                    label: '不受长度预算限制',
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
                label: '粘滞',
                helper: null,
              );
              final cooldownField = PromptNumberField(
                key: const Key('worldbook-entry-cooldown'),
                controller: draft.cooldown,
                max: WorldbookEntry.maxTiming,
                optional: true,
                label: '冷却',
                helper: null,
              );
              final delayField = PromptNumberField(
                key: const Key('worldbook-entry-delay'),
                controller: draft.delay,
                max: WorldbookEntry.maxTiming,
                optional: true,
                label: '延迟',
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
                    '单位为消息槽（开场 1，每回合 2），留空或 0 关闭',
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
            decoration: const InputDecoration(
              labelText: '互斥分组',
              helperText: '同组同时触发时只发送一条，逗号分隔',
              helperMaxLines: 2,
              errorMaxLines: 2,
            ),
            validator: (value) =>
                (value ?? '').contains(_controls) ? '分组包含无效字符' : null,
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
                    label: '分组权重',
                    helper: '权重越大越容易被选中',
                  ),
                  _switch(
                    '按命中关键词计分',
                    chosen.compatibility.useGroupScoring,
                    (entry, value) => entry.copyWith(
                      compatibility: entry.compatibility.copyWith(
                        useGroupScoring: value,
                      ),
                    ),
                    key: const Key('worldbook-entry-group-scoring'),
                  ),
                  _switch(
                    '优先于同组词条',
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
