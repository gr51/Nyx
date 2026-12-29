// 以分段标签页组织角色卡编辑字段（基础、开场白、立绘、高级），按导入上限校验 UTF-16 长度并保留完整输入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/character_depth_prompt.dart';
import '../../domain/models/character_import_limits.dart';
import '../view_models/character_editor_view_model.dart';
import 'character_expression_field.dart';
import 'character_portrait_field.dart';

enum _CharacterSectionTab { basic, greetings, expressions, advanced }

class CharacterCardFields extends StatefulWidget {
  const CharacterCardFields({super.key, required this.draft});
  final CharacterEditorViewModel draft;

  @override
  State<CharacterCardFields> createState() => _CharacterCardFieldsState();
}

class _CharacterCardFieldsState extends State<CharacterCardFields> {
  var _tab = _CharacterSectionTab.basic;
  int _activeGreeting = 0;

  int _compactLines(CharacterField field) => switch (field) {
    CharacterField.name ||
    CharacterField.creator ||
    CharacterField.version ||
    CharacterField.depth => 1,
    CharacterField.description => 3,
    CharacterField.personality ||
    CharacterField.scenario ||
    CharacterField.postHistory ||
    CharacterField.depthPrompt ||
    CharacterField.notes => 2,
    CharacterField.opening ||
    CharacterField.system ||
    CharacterField.example => 3,
  };

  void _selectTab(_CharacterSectionTab tab) {
    if (_tab != tab && mounted) {
      setState(() => _tab = tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final draft = widget.draft;
    final hasExpressions = draft.canEditExpressions;
    final tabs = <_CharacterSectionTab>[
      _CharacterSectionTab.basic,
      _CharacterSectionTab.greetings,
      if (hasExpressions) _CharacterSectionTab.expressions,
      _CharacterSectionTab.advanced,
    ];
    final currentTab = tabs.contains(_tab) ? _tab : _CharacterSectionTab.basic;
    final tabIndex = tabs.indexOf(currentTab);
    final totalGreetings = 1 + draft.greetings.length;
    final greetingsLength = draft.greetings.fold<int>(
      0,
      (length, controller) => length + controller.text.length,
    );
    final activeIndex = _activeGreeting.clamp(0, totalGreetings - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        NyxSegmentedControl<_CharacterSectionTab>(
          compact: true,
          segments: [
            NyxSegment(
              value: _CharacterSectionTab.basic,
              label: s.text('基础', 'Basic'),
            ),
            NyxSegment(
              value: _CharacterSectionTab.greetings,
              label: totalGreetings > 1
                  ? s.text('开场白($totalGreetings)', 'Greetings ($totalGreetings)')
                  : s.text('开场白', 'Greetings'),
            ),
            if (hasExpressions)
              NyxSegment(
                value: _CharacterSectionTab.expressions,
                label: s.text('立绘', 'Sprites'),
              ),
            NyxSegment(
              value: _CharacterSectionTab.advanced,
              label: s.text('高级', 'Advanced'),
            ),
          ],
          selected: currentTab,
          onChanged: (next) => setState(() => _tab = next),
        ),
        IndexedStack(
          index: tabIndex,
          children: [
            _EditorSectionCard(
              title: s.text('基础设定', 'Basic Info'),
              children: [
                if (draft.canEditPortrait) CharacterPortraitField(draft: draft),
                _fieldWidget(
                  CharacterField.name,
                  requiredName: true,
                  onInvalidSection: () =>
                      _selectTab(_CharacterSectionTab.basic),
                ),
                _fieldWidget(
                  CharacterField.description,
                  onInvalidSection: () =>
                      _selectTab(_CharacterSectionTab.basic),
                ),
                _fieldWidget(
                  CharacterField.personality,
                  onInvalidSection: () =>
                      _selectTab(_CharacterSectionTab.basic),
                ),
                _fieldWidget(
                  CharacterField.scenario,
                  onInvalidSection: () =>
                      _selectTab(_CharacterSectionTab.basic),
                ),
              ],
            ),
            _GreetingCarouselCard(
              draft: draft,
              activeIndex: activeIndex,
              onSelect: (index) => setState(() => _activeGreeting = index),
              onAdd: draft.greetings.length < maxCardAlternateGreetings
                  ? () {
                      final nextIndex = 1 + draft.greetings.length;
                      draft.addGreeting();
                      setState(() => _activeGreeting = nextIndex);
                    }
                  : null,
              onRemoveCurrent: activeIndex > 0
                  ? () {
                      final controller = draft.greetings[activeIndex - 1];
                      draft.removeGreeting(controller);
                      setState(() {
                        _activeGreeting = (activeIndex - 1).clamp(
                          0,
                          draft.greetings.length,
                        );
                      });
                    }
                  : null,
              fieldBuilder: (controller, label, {bool allowEmpty = false}) =>
                  _text(
                    controller,
                    label,
                    4,
                    maxCardLongFieldLength,
                    allowEmptyGreeting: allowEmpty,
                    greetingTotalExceeded:
                        allowEmpty && greetingsLength > maxCardGreetingsLength,
                    onInvalid: (greetingIdx) {
                      setState(() {
                        _tab = _CharacterSectionTab.greetings;
                        _activeGreeting = greetingIdx;
                      });
                    },
                    tabIndex: activeIndex,
                  ),
            ),
            if (hasExpressions)
              _EditorSectionCard(
                title: s.text('立绘与表情', 'Sprites & Expressions'),
                children: [
                  CharacterExpressionField(
                    draft: draft,
                    expressions: draft.expressionLabels,
                  ),
                ],
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                _EditorSectionCard(
                  title: s.text('提示词与深度注入', 'Prompts & Depth Injection'),
                  children: [
                    _fieldWidget(
                      CharacterField.system,
                      onInvalidSection: () =>
                          _selectTab(_CharacterSectionTab.advanced),
                    ),
                    _fieldWidget(
                      CharacterField.postHistory,
                      onInvalidSection: () =>
                          _selectTab(_CharacterSectionTab.advanced),
                    ),
                    _fieldWidget(
                      CharacterField.example,
                      onInvalidSection: () =>
                          _selectTab(_CharacterSectionTab.advanced),
                    ),
                    if (draft.supportsDepthPrompt) ...[
                      _fieldWidget(
                        CharacterField.depthPrompt,
                        onInvalidSection: () =>
                            _selectTab(_CharacterSectionTab.advanced),
                      ),
                      PromptNumberField(
                        controller: draft.fields[CharacterField.depth]!,
                        max: CharacterDepthPrompt.maxDepth,
                        optional: draft
                            .text(CharacterField.depthPrompt)
                            .trim()
                            .isEmpty,
                      ),
                      PromptRoleSelector(
                        role: draft.role,
                        onChanged: draft.changeRole,
                      ),
                    ],
                  ],
                ),
                _EditorSectionCard(
                  title: s.text('创作者信息', 'Creator Info'),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [
                        Expanded(
                          child: _fieldWidget(
                            CharacterField.creator,
                            onInvalidSection: () =>
                                _selectTab(_CharacterSectionTab.advanced),
                          ),
                        ),
                        Expanded(
                          child: _fieldWidget(
                            CharacterField.version,
                            onInvalidSection: () =>
                                _selectTab(_CharacterSectionTab.advanced),
                          ),
                        ),
                      ],
                    ),
                    _fieldWidget(
                      CharacterField.notes,
                      onInvalidSection: () =>
                          _selectTab(_CharacterSectionTab.advanced),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  String _fieldLabel(NyxStrings s, CharacterField field) => switch (field) {
    CharacterField.name => s.text('角色名', 'Name'),
    CharacterField.description => s.text('描述', 'Description'),
    CharacterField.personality => s.text('性格', 'Personality'),
    CharacterField.scenario => s.text('场景', 'Scenario'),
    CharacterField.opening => s.text('开场白', 'First Message'),
    CharacterField.system => s.text('系统提示词', 'System Prompt'),
    CharacterField.postHistory => s.text('历史后提示词', 'Post-History Instructions'),
    CharacterField.example => s.text('示例对话', 'Example Dialogue'),
    CharacterField.depthPrompt => s.text('深度提示词', 'Depth Prompt'),
    CharacterField.depth => s.text('深度', 'Depth'),
    CharacterField.notes => s.text('创作者备注', 'Creator Notes'),
    CharacterField.creator => s.text('创作者', 'Creator'),
    CharacterField.version => s.text('版本', 'Version'),
  };

  Widget _fieldWidget(
    CharacterField field, {
    bool requiredName = false,
    VoidCallback? onInvalidSection,
  }) => _text(
    widget.draft.fields[field]!,
    _fieldLabel(NyxStrings.of(context), field),
    _compactLines(field),
    field.limit,
    requiredName: requiredName,
    onInvalidSection: onInvalidSection,
  );

  Widget _text(
    TextEditingController controller,
    String label,
    int lines,
    int limit, {
    bool requiredName = false,
    bool allowEmptyGreeting = false,
    bool greetingTotalExceeded = false,
    ValueChanged<int>? onInvalid,
    VoidCallback? onInvalidSection,
    int? tabIndex,
  }) {
    final s = NyxStrings.of(context);
    final length = requiredName
        ? controller.text.trim().length
        : controller.text.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 2, bottom: 5),
          child: Text(
            requiredName ? '$label *' : label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: context.nyx.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Semantics(
          label: label,
          hint: requiredName
              ? s.text(
                  '必填角色名，去除首尾空白后计数',
                  'Required character name, counted after trimming whitespace',
                )
              : lines == 1
              ? s.text('单行文本', 'Single-line text')
              : s.text('多行正文，支持换行', 'Multi-line text, line breaks supported'),
          child: TextFormField(
            controller: controller,
            minLines: lines,
            maxLines: lines == 1 ? 1 : lines + 3,
            // 仅校验导入器使用的代码单元长度，不按字素限制或截断输入。
            keyboardType: requiredName
                ? TextInputType.name
                : lines == 1
                ? TextInputType.text
                : TextInputType.multiline,
            textInputAction: lines == 1
                ? TextInputAction.next
                : TextInputAction.newline,
            decoration: InputDecoration(
              hintText: s.text('填写$label…', 'Enter $label...'),
              errorMaxLines: 3,
              counter: length > limit || length >= (limit * 0.8).round()
                  ? Text(
                      '$length / $limit',
                      semanticsLabel: s.text(
                        '已输入 $length，最多 $limit 个 UTF-16 代码单元',
                        '$length entered, maximum $limit UTF-16 code units',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: length > limit
                            ? Theme.of(context).colorScheme.error
                            : context.nyx.muted,
                      ),
                    )
                  : const SizedBox.shrink(),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
            ),
            validator: (value) {
              final text = value ?? '';
              String? error;
              if (requiredName && text.trim().isEmpty) {
                error = s.text('请填写$label', 'Please enter $label');
              }
              if (allowEmptyGreeting && text.isNotEmpty && text.trim().isEmpty) {
                error = s.text('开场白不能仅包含空白', 'Greeting cannot be whitespace only');
              }
              final length = requiredName ? text.trim().length : text.length;
              if (length > limit) {
                error = s.text(
                  '最多 $limit 个 UTF-16 代码单元',
                  'Maximum $limit UTF-16 code units',
                );
              }
              if (greetingTotalExceeded) {
                error = s.text(
                  '备选开场白合计最多 $maxCardGreetingsLength 个 UTF-16 代码单元',
                  'Alternate greetings total at most $maxCardGreetingsLength UTF-16 code units',
                );
              }
              if (error != null) {
                if (onInvalid != null && tabIndex != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) onInvalid(tabIndex);
                  });
                }
                if (onInvalidSection != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) onInvalidSection();
                  });
                }
              }
              return error;
            },
          ),
        ),
      ],
    );
  }
}

class _EditorSectionCard extends StatelessWidget {
  const _EditorSectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: nyx.border, width: 0.9),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _GreetingCarouselCard extends StatelessWidget {
  const _GreetingCarouselCard({
    required this.draft,
    required this.activeIndex,
    required this.onSelect,
    required this.onAdd,
    required this.onRemoveCurrent,
    required this.fieldBuilder,
  });

  final CharacterEditorViewModel draft;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback? onAdd;
  final VoidCallback? onRemoveCurrent;
  final Widget Function(
    TextEditingController controller,
    String label, {
    bool allowEmpty,
  })
  fieldBuilder;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final total = 1 + draft.greetings.length;
    final controllers = <TextEditingController>[
      draft.fields[CharacterField.opening]!,
      ...draft.greetings,
    ];
    final duration = NyxMotion.duration(context, NyxMotion.short);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: nyx.border, width: 0.9),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    s.text('开场白', 'Greetings'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${activeIndex + 1} / $total',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: s.text('上一条开场白', 'Previous greeting'),
                  onPressed: activeIndex > 0
                      ? () => onSelect(activeIndex - 1)
                      : null,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.chevron_left_rounded, size: 20),
                ),
                IconButton(
                  tooltip: s.text('下一条开场白', 'Next greeting'),
                  onPressed: activeIndex + 1 < total
                      ? () => onSelect(activeIndex + 1)
                      : null,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.chevron_right_rounded, size: 20),
                ),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 6,
                children: [
                  for (var i = 0; i < total; i++)
                    _GreetingTabPill(
                      label: i == 0
                          ? s.text('默认', 'Default')
                          : s.text('备选 $i', 'Alt $i'),
                      selected: i == activeIndex,
                      duration: duration,
                      onTap: () => onSelect(i),
                    ),
                  NyxOptionChip(
                    icon: Icons.add_rounded,
                    label: s.text('添加开场白', 'Add Greeting'),
                    selected: false,
                    compact: true,
                    onTap: onAdd,
                  ),
                ],
              ),
            ),
            IndexedStack(
              index: activeIndex,
              children: [
                for (var i = 0; i < controllers.length; i++)
                  KeyedSubtree(
                    key: ObjectKey(controllers[i]),
                    child: fieldBuilder(
                      controllers[i],
                      i == 0
                          ? s.text('默认开场白', 'Default Greeting')
                          : s.text('备选开场白 $i', 'Alternate Greeting $i'),
                      allowEmpty: i > 0,
                    ),
                  ),
              ],
            ),
            if (onRemoveCurrent != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Semantics(
                  label: s.text(
                    '移除备选开场白 $activeIndex',
                    'Remove alternate greeting $activeIndex',
                  ),
                  child: TextButton.icon(
                    onPressed: onRemoveCurrent,
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: Text(s.text('移除此开场白', 'Remove Greeting')),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GreetingTabPill extends StatelessWidget {
  const _GreetingTabPill({
    required this.label,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedContainer(
        duration: duration,
        curve: NyxMotion.curve,
        decoration: BoxDecoration(
          color: selected ? nyx.accent : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              child: Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? nyx.accentText : nyx.text,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
