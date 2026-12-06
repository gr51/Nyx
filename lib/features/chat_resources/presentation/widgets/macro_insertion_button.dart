// 显式选择并在有效选区插入受支持宏，不展开宏，不打断输入法或覆盖迟到编辑。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/editing/selection_insertion.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/models/macro_context.dart';

const _tokens = <String, List<(String, String)>>{
  '名称': [('{{user}}', '用户名称'), ('{{char}}', '角色名称')],
  '角色与人设': [
    ('{{${MacroValue.persona}}}', '用户人设'),
    ('{{${MacroValue.description}}}', '角色描述'),
    ('{{${MacroValue.personality}}}', '角色性格'),
    ('{{${MacroValue.scenario}}}', '场景'),
    ('{{${MacroValue.charPrompt}}}', '主提示词'),
    ('{{${MacroValue.charInstruction}}}', '后置指令'),
    ('{{${MacroValue.messageExamples}}}', '对话示例'),
    ('{{${MacroValue.depthPrompt}}}', '深度提示词'),
    ('{{${MacroValue.creatorNotes}}}', '创作者备注'),
    ('{{${MacroValue.greeting}}}', '开场白'),
    ('{{${MacroValue.charVersion}}}', '角色版本'),
    ('{{${MacroValue.original}}}', '被替换的原提示词'),
  ],
  '消息': [
    ('{{${MacroValue.lastMessage}}}', '最近消息'),
    ('{{${MacroValue.lastUserMessage}}}', '最近用户消息'),
    ('{{${MacroValue.lastCharMessage}}}', '最近角色消息'),
  ],
  '日期时间': [
    ('{{time}}', '当前时间'),
    ('{{time::UTC+8}}', 'UTC+8时间'),
    ('{{isotime}}', 'ISO时间'),
    ('{{date}}', '当前日期'),
    ('{{isodate}}', 'ISO日期'),
    ('{{weekday}}', '星期'),
  ],
  '文本工具': [
    ('{{newline::1}}', '换行'),
    ('{{space::1}}', '空格'),
    ('{{trim}}', '去除相邻换行'),
    ('{{reverse::文字}}', '反转文字'),
    ('{{comment::备注}}', '注释'),
    ('{{//备注}}', '简写注释'),
    ('{{noop}}', '空文字'),
  ],
  '随机': [
    ('{{random::选项一::选项二}}', '随机选择'),
    ('{{pick::选项一::选项二}}', '会话固定选择'),
    ('{{roll::1d20}}', '掷骰'),
  ],
};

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
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('插入后超出字数限制。')));
      return;
    }
    editable.userUpdateTextEditingValue(
      updated,
      SelectionChangedCause.keyboard,
    );
    editable.requestKeyboard();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) => TextFieldTapRegion(
          child: Align(
            alignment: Alignment.centerRight,
            child: Tooltip(
              message: value.composing.isCollapsed ? '在正文选区插入宏' : '请先完成输入法输入',
              child: TextButton.icon(
                onPressed: !_picking && _canInsert(value) ? _open : null,
                icon: const Icon(Icons.code, size: 18),
                label: const Text('插入宏'),
              ),
            ),
          ),
        ),
      );
}

class _MacroPicker extends StatefulWidget {
  const _MacroPicker();
  @override
  State<_MacroPicker> createState() => _MacroPickerState();
}

class _MacroPickerState extends State<_MacroPicker> {
  String _category = '名称';
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight = MediaQuery.sizeOf(context).height - viewInsets;
    final sheetHeight = (availableHeight * 0.55).clamp(200.0, 380.0);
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
                        '插入宏',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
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
                    for (final category in _tokens.keys)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: NyxOptionChip(
                          label: category,
                          compact: true,
                          selected: category == _category,
                          onTap: () => setState(() => _category = category),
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
                    for (final token in _tokens[_category]!)
                      ListTile(
                        title: Text(
                          token.$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface,
                          ),
                        ),
                        subtitle: Text(
                          token.$2,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(context, token.$1),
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
