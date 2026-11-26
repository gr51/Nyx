// 词条编辑页的三组字段：触发方式与关键词、发送位置与次序、进阶的匹配、递归与分组选项。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/resource_catalog_limits.dart';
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
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: Text('关键词')),
            ButtonSegment(value: true, label: Text('常驻')),
          ],
          selected: {chosen.constant},
          onSelectionChanged: (value) =>
              draft.choose((entry) => entry.copyWith(constant: value.single)),
        ),
        RevealedFields(
          visible: !chosen.constant,
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('worldbook-entry-keys'),
                  controller: draft.keys,
                  minLines: 2,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: '关键词',
                    helperText: '每行一个，对话中出现任意一个即触发',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) => _checkKeys(value, required: true),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('worldbook-entry-secondary'),
                  controller: draft.secondaryKeys,
                  minLines: 1,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: '附加关键词',
                    helperText: '每行一个，留空则不检查',
                    alignLabelWithHint: true,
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
      ],
    ),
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
        OptionField<WorldbookPosition?>(
          key: const Key('worldbook-entry-position'),
          label: '位置',
          value: chosen.compatibility.position == null ? chosen.position : null,
          options: [
            if (chosen.compatibility.position case final external?)
              (null, '${worldbookExternalPositionLabel(external)}（暂不支持）'),
            ...worldbookPositionOptions,
          ],
          onChanged: (value) {
            if (value == null) {
              return;
            }
            draft.choose((entry) => entry.copyWith(
              position: value,
              compatibility: entry.compatibility.copyWith(position: () => null),
            ));
          },
        ),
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
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: PromptNumberField(
                key: const Key('worldbook-entry-order'),
                controller: draft.order,
                max: WorldbookEntry.maxOrder,
                label: '次序',
                helper: '数值大的更靠后',
              ),
            ),
            if (chosen.compatibility.useProbability) ...[
              const SizedBox(width: 12),
              Expanded(
                child: PromptNumberField(
                  key: const Key('worldbook-entry-probability'),
                  controller: draft.probability,
                  max: 100,
                  label: '触发概率（%）',
                  helper: null,
                ),
              ),
            ],
          ],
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
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    value: value,
    onChanged: (value) => draft.choose((entry) => change(entry, value)),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: draft.choices,
    builder: (context, chosen, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PromptNumberField(
          key: const Key('worldbook-entry-scan-depth'),
          controller: draft.scanDepth,
          max: WorldbookEntry.maxScanDepth,
          optional: true,
          label: '扫描深度',
          helper: '在最近几条消息里找关键词，留空用默认值',
        ),
        const SizedBox(height: 16),
        OptionField<bool?>(
          key: const Key('worldbook-entry-case'),
          label: '区分大小写',
          value: chosen.caseSensitive,
          options: _followOptions,
          onChanged: (value) => draft.choose(
            (entry) => entry.copyWith(caseSensitive: () => value),
          ),
        ),
        const SizedBox(height: 16),
        OptionField<bool?>(
          key: const Key('worldbook-entry-whole-words'),
          label: '全词匹配',
          value: chosen.matchWholeWords,
          options: _followOptions,
          onChanged: (value) => draft.choose(
            (entry) => entry.copyWith(matchWholeWords: () => value),
          ),
        ),
        const SizedBox(height: 8),
        _switch(
          '不被其他词条触发',
          chosen.excludeRecursion,
          (entry, value) => entry.copyWith(excludeRecursion: value),
        ),
        _switch(
          '不触发其他词条',
          chosen.preventRecursion,
          (entry, value) => entry.copyWith(preventRecursion: value),
        ),
        _switch(
          '仅由其他词条触发',
          chosen.delayUntilRecursion,
          (entry, value) => entry.copyWith(delayUntilRecursion: value),
        ),
        _switch(
          '不受长度预算限制',
          chosen.ignoreBudget,
          (entry, value) => entry.copyWith(ignoreBudget: value),
        ),
        const SizedBox(height: 16),
        PromptNumberField(
          key: const Key('worldbook-entry-sticky'),
          controller: draft.sticky,
          max: WorldbookEntry.maxTiming,
          optional: true,
          label: '粘滞（消息槽）',
          helper: '开场计 1，每回合计 2（含失败）；留空或 0 关闭',
        ),
        const SizedBox(height: 16),
        PromptNumberField(
          key: const Key('worldbook-entry-cooldown'),
          controller: draft.cooldown,
          max: WorldbookEntry.maxTiming,
          optional: true,
          label: '冷却（消息槽）',
          helper: '触发或粘滞结束后暂停，留空或 0 关闭',
        ),
        const SizedBox(height: 16),
        PromptNumberField(
          key: const Key('worldbook-entry-delay'),
          controller: draft.delay,
          max: WorldbookEntry.maxTiming,
          optional: true,
          label: '延迟（消息槽）',
          helper: '会话达到此消息数才可触发，留空或 0 关闭',
        ),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('worldbook-entry-group'),
          controller: draft.group,
          maxLength: ResourceCatalogLimits.keyLength,
          decoration: const InputDecoration(
            labelText: '互斥分组',
            helperText: '同组词条同时触发时只发送一条，多个分组用逗号分隔',
            helperMaxLines: 2,
          ),
          validator: (value) =>
              (value ?? '').contains(_controls) ? '分组包含无效字符' : null,
        ),
        ListenableBuilder(
          listenable: draft.group,
          builder: (context, _) => RevealedFields(
            visible: draft.group.text.trim().isNotEmpty,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    '优先于同组词条',
                    chosen.groupOverride,
                    (entry, value) => entry.copyWith(groupOverride: value),
                    key: const Key('worldbook-entry-group-override'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
