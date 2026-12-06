// 以分段标签页组织角色卡编辑字段（基础、开场白、立绘、高级），按导入上限校验 UTF-16 长度并保留完整输入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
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
            const NyxSegment(
              value: _CharacterSectionTab.basic,
              label: '基础',
            ),
            NyxSegment(
              value: _CharacterSectionTab.greetings,
              label: totalGreetings > 1 ? '开场白($totalGreetings)' : '开场白',
            ),
            if (hasExpressions)
              const NyxSegment(
                value: _CharacterSectionTab.expressions,
                label: '立绘',
              ),
            const NyxSegment(
              value: _CharacterSectionTab.advanced,
              label: '高级',
            ),
          ],
          selected: currentTab,
          onChanged: (next) => setState(() => _tab = next),
        ),
        IndexedStack(
          index: tabIndex,
          children: [
            _EditorSectionCard(
              title: '基础设定',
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
                title: '立绘与表情',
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
                  title: '提示词与深度注入',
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
                  title: '创作者信息',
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

  Widget _fieldWidget(
    CharacterField field, {
    bool requiredName = false,
    VoidCallback? onInvalidSection,
  }) => _text(
    widget.draft.fields[field]!,
    field.label,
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
              ? '必填角色名，去除首尾空白后计数'
              : lines == 1
              ? '单行文本'
              : '多行正文，支持换行',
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
              hintText: '填写$label…',
              errorMaxLines: 3,
              counter: Text(
                '$length / $limit',
                semanticsLabel: '已输入 $length，最多 $limit 个 UTF-16 代码单元',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: length > limit
                      ? Theme.of(context).colorScheme.error
                      : context.nyx.muted,
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
            ),
            validator: (value) {
              final text = value ?? '';
              String? error;
              if (requiredName && text.trim().isEmpty) error = '请填写$label';
              if (allowEmptyGreeting && text.isNotEmpty && text.trim().isEmpty) {
                error = '开场白不能仅包含空白';
              }
              final length = requiredName ? text.trim().length : text.length;
              if (length > limit) error = '最多 $limit 个 UTF-16 代码单元';
              if (greetingTotalExceeded) {
                error = '备选开场白合计最多 $maxCardGreetingsLength 个 UTF-16 代码单元';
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
                    '开场白',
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
                  tooltip: '上一条开场白',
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
                  tooltip: '下一条开场白',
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
                      label: i == 0 ? '默认' : '备选 $i',
                      selected: i == activeIndex,
                      duration: duration,
                      onTap: () => onSelect(i),
                    ),
                  NyxOptionChip(
                    icon: Icons.add_rounded,
                    label: '添加开场白',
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
                      i == 0 ? '默认开场白' : '备选开场白 $i',
                      allowEmpty: i > 0,
                    ),
                  ),
              ],
            ),
            if (onRemoveCurrent != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Semantics(
                  label: '移除备选开场白 $activeIndex',
                  child: TextButton.icon(
                    onPressed: onRemoveCurrent,
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: const Text('移除此开场白'),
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
