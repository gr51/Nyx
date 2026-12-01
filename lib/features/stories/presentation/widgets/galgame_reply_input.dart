// 提供舞台模式的回复输入与语音输入，加载会话期间禁用编辑和提交。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/speech_input/presentation/widgets/speech_input_button.dart';

class GalgameReplyInput extends StatelessWidget {
  const GalgameReplyInput({
    super.key,
    required this.controller,
    required this.focusNode,
    this.onSend,
    this.onSubmit,
    this.inputEnabled = true,
    this.editor,
    this.onExpand,
    this.onOpenActions,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final bool inputEnabled;
  final Widget? editor;
  final VoidCallback? onExpand;
  final VoidCallback? onOpenActions;

  bool get _canSend => inputEnabled && (onSubmit != null || onSend != null);

  void _submit() {
    final text = controller.text.trim();
    if (text.isEmpty || !_canSend) return;
    if (onSubmit != null) {
      onSubmit!(text);
    } else {
      onSend!(text);
      controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: nyx.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (onOpenActions != null) ...[
              IconButton(
                tooltip: '快捷动作',
                onPressed: inputEnabled ? onOpenActions : null,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  fixedSize: const Size(48, 48),
                  minimumSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: colors.surfaceContainerHigh,
                  foregroundColor: colors.onSurface,
                  disabledBackgroundColor: colors.onSurface.withValues(
                    alpha: 0.08,
                  ),
                  disabledForegroundColor: colors.onSurfaceVariant.withValues(
                    alpha: 0.55,
                  ),
                  shape: const CircleBorder(),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child:
                  editor ??
                  Semantics(
                    label: '消息',
                    child: TextField(
                      controller: controller,
                      enabled: inputEnabled,
                      focusNode: focusNode,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      minLines: 1,
                      maxLines: 4,
                      onTapOutside: (_) => focusNode.unfocus(),
                      decoration: InputDecoration(
                        hintText: '输入你的台词或动作…',
                        hintStyle: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.78,
                          ),
                          fontSize: 14,
                        ),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        isDense: true,
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        height: 1.45,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
            ),
            if (onExpand != null) ...[
              const SizedBox(width: 2),
              TextFieldTapRegion(
                child: IconButton(
                  tooltip: '展开草稿编辑器',
                  onPressed: inputEnabled ? onExpand : null,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    fixedSize: const Size(36, 36),
                    minimumSize: const Size(36, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: colors.onSurfaceVariant,
                    shape: const CircleBorder(),
                  ),
                  icon: const Icon(Icons.open_in_full_rounded, size: 17),
                ),
              ),
            ],
            TextFieldTapRegion(
              child: SpeechInputButton(
                controller: controller,
                enabled: inputEnabled,
              ),
            ),
            const SizedBox(width: 4),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, child) => IconButton.filled(
                tooltip: _canSend ? '发送' : '发送（暂不可用）',
                onPressed: _canSend && value.text.trim().isNotEmpty
                    ? _submit
                    : null,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  fixedSize: const Size(36, 36),
                  minimumSize: const Size(36, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const CircleBorder(),
                ),
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
