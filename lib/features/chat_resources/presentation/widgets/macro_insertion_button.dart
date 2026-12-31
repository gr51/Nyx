// 显式选择并在有效选区插入受支持宏，不展开宏，不打断输入法或覆盖迟到编辑。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/editing/selection_insertion.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/models/macro_context.dart';

typedef _MacroCategory = ({
  String id,
  String zh,
  String en,
  List<({String token, String zh, String en})> items,
});

String _englishMacroToken(String token) => switch (token) {
  '{{reverse::文字}}' => '{{reverse::text}}',
  '{{comment::备注}}' => '{{comment::note}}',
  '{{//备注}}' => '{{//note}}',
  '{{random::选项一::选项二}}' => '{{random::option1::option2}}',
  '{{pick::选项一::选项二}}' => '{{pick::option1::option2}}',
  _ => token,
};

const _macroCategories = <_MacroCategory>[
  (
    id: 'name',
    zh: '名称',
    en: 'Names',
    items: [
      (token: '{{user}}', zh: '用户名称', en: 'User name'),
      (token: '{{char}}', zh: '角色名称', en: 'Character name'),
    ],
  ),
  (
    id: 'character',
    zh: '角色与人设',
    en: 'Character & Persona',
    items: [
      (token: '{{${MacroValue.persona}}}', zh: '用户人设', en: 'User persona'),
      (token: '{{${MacroValue.description}}}', zh: '角色描述', en: 'Character description'),
      (token: '{{${MacroValue.personality}}}', zh: '角色性格', en: 'Character personality'),
      (token: '{{${MacroValue.scenario}}}', zh: '场景', en: 'Scenario'),
      (token: '{{${MacroValue.charPrompt}}}', zh: '主提示词', en: 'Main prompt'),
      (token: '{{${MacroValue.charInstruction}}}', zh: '后置指令', en: 'Post-history instructions'),
      (token: '{{${MacroValue.messageExamples}}}', zh: '对话示例', en: 'Example dialogue'),
      (token: '{{${MacroValue.depthPrompt}}}', zh: '深度提示词', en: 'Depth prompt'),
      (token: '{{${MacroValue.creatorNotes}}}', zh: '创作者备注', en: 'Creator notes'),
      (token: '{{${MacroValue.greeting}}}', zh: '开场白', en: 'Greeting'),
      (token: '{{${MacroValue.charVersion}}}', zh: '角色版本', en: 'Character version'),
      (token: '{{${MacroValue.original}}}', zh: '被替换的原提示词', en: 'Replaced original prompt'),
    ],
  ),
  (
    id: 'message',
    zh: '消息',
    en: 'Messages',
    items: [
      (token: '{{${MacroValue.lastMessage}}}', zh: '最近消息', en: 'Last message'),
      (token: '{{${MacroValue.lastUserMessage}}}', zh: '最近用户消息', en: 'Last user message'),
      (token: '{{${MacroValue.lastCharMessage}}}', zh: '最近角色消息', en: 'Last character message'),
    ],
  ),
  (
    id: 'datetime',
    zh: '日期时间',
    en: 'Date & Time',
    items: [
      (token: '{{time}}', zh: '当前时间', en: 'Current time'),
      (token: '{{time::UTC+8}}', zh: 'UTC+8时间', en: 'UTC+8 time'),
      (token: '{{isotime}}', zh: 'ISO时间', en: 'ISO time'),
      (token: '{{date}}', zh: '当前日期', en: 'Current date'),
      (token: '{{isodate}}', zh: 'ISO日期', en: 'ISO date'),
      (token: '{{weekday}}', zh: '星期', en: 'Weekday'),
    ],
  ),
  (
    id: 'text',
    zh: '文本工具',
    en: 'Text Utilities',
    items: [
      (token: '{{newline::1}}', zh: '换行', en: 'Newline'),
      (token: '{{space::1}}', zh: '空格', en: 'Space'),
      (token: '{{trim}}', zh: '去除相邻换行', en: 'Trim adjacent newlines'),
      (token: '{{reverse::文字}}', zh: '反转文字', en: 'Reverse text'),
      (token: '{{comment::备注}}', zh: '注释', en: 'Comment'),
      (token: '{{//备注}}', zh: '简写注释', en: 'Short comment'),
      (token: '{{noop}}', zh: '空文字', en: 'Empty string'),
    ],
  ),
  (
    id: 'random',
    zh: '随机',
    en: 'Random',
    items: [
      (token: '{{random::选项一::选项二}}', zh: '随机选择', en: 'Random choice'),
      (token: '{{pick::选项一::选项二}}', zh: '会话固定选择', en: 'Session-fixed pick'),
      (token: '{{roll::1d20}}', zh: '掷骰', en: 'Dice roll'),
    ],
  ),
];

class MacroInsertionButton extends StatefulWidget {
  const MacroInsertionButton({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.maxLength,
    this.enabled = true,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final int maxLength;
  final bool enabled;
  @override
  State<MacroInsertionButton> createState() => _MacroInsertionButtonState();
}

class _MacroInsertionButtonState extends State<MacroInsertionButton> {
  bool _picking = false;
  bool _canInsert(TextEditingValue value) =>
      widget.enabled &&
      value.selection.isValid &&
      value.selection.end <= value.text.length &&
      value.composing.isCollapsed;
  Future<void> _open() async {
    if (_picking || !_canInsert(widget.controller.value)) return;
    final initial = widget.controller.value;
    setState(() => _picking = true);
    final token = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      requestFocus: false,
      sheetAnimationStyle: NyxMotion.reduced(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => const _MacroPicker(),
    );
    if (mounted) setState(() => _picking = false);
    if (!mounted ||
        token == null ||
        !widget.enabled ||
        widget.controller.value != initial) {
      return;
    }
    final editable = widget.focusNode.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editable == null ||
        !editable.mounted ||
        editable.widget.controller != widget.controller ||
        editable.widget.readOnly) {
      return;
    }
    final updated = insertAtSelection(
      initial,
      token,
      maxLength: widget.maxLength,
    );
    if (updated == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            NyxStrings.tr(context, '插入后超出字数限制。', 'Exceeds character limit after insertion.'),
          ),
        ),
      );
      return;
    }
    editable.userUpdateTextEditingValue(
      updated,
      SelectionChangedCause.keyboard,
    );
    editable.requestKeyboard();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, _) => TextFieldTapRegion(
        child: Align(
          alignment: Alignment.centerRight,
          child: Tooltip(
            message: value.composing.isCollapsed
                ? s.text('在正文选区插入宏', 'Insert macro at cursor')
                : s.text('请先完成输入法输入', 'Finish composing text first'),
            child: TextButton.icon(
              onPressed: !_picking && _canInsert(value) ? _open : null,
              icon: const Icon(Icons.code, size: 18),
              label: Text(s.text('插入宏', 'Insert Macro')),
            ),
          ),
        ),
      ),
    );
  }
}

class _MacroPicker extends StatefulWidget {
  const _MacroPicker();
  @override
  State<_MacroPicker> createState() => _MacroPickerState();
}

class _MacroPickerState extends State<_MacroPicker> {
  String _categoryId = 'name';
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight = MediaQuery.sizeOf(context).height - viewInsets;
    final sheetHeight = (availableHeight * 0.55).clamp(200.0, 380.0);
    final activeCategory = _macroCategories.firstWhere(
      (cat) => cat.id == _categoryId,
      orElse: () => _macroCategories.first,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: viewInsets),
        child: SizedBox(
          height: sheetHeight,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.text('插入宏', 'Insert Macro'),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: s.close,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    for (final category in _macroCategories)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: NyxOptionChip(
                          label: s.text(category.zh, category.en),
                          compact: true,
                          selected: category.id == _categoryId,
                          onTap: () =>
                              setState(() => _categoryId = category.id),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    for (final item in activeCategory.items)
                      ListTile(
                        title: Text(
                          s.isEnglish
                              ? _englishMacroToken(item.token)
                              : item.token,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface,
                          ),
                        ),
                        subtitle: Text(
                          s.text(item.zh, item.en),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(
                          context,
                          s.isEnglish
                              ? _englishMacroToken(item.token)
                              : item.token,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
