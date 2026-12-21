// 提供自适应窄屏的舞台回复与语音输入，尾端在空草稿与有草稿间切换麦克风和发送键。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/speech_input/presentation/widgets/speech_input_button.dart';
import 'package:nyx/features/speech_input/presentation/widgets/speech_input_scope.dart';

import 'chat_draft_field.dart';

class GalgameReplyInput extends StatelessWidget {
  const GalgameReplyInput({
    super.key,
    required this.controller,
    required this.focusNode,
    this.onSend,
    this.onSubmit,
    this.inputEnabled = true,
    this.editor,
    this.editorHeight,
    this.editorKey,
    this.onExpand,
    this.onOpenActions,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final bool inputEnabled;
  final Widget? editor;
  final double? editorHeight;
  final Key? editorKey;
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final isDark = theme.brightness == Brightness.dark;
    const buttonSize = 38.0;
    final buttonStyle = IconButton.styleFrom(
      fixedSize: const Size.square(buttonSize),
      minimumSize: const Size.square(buttonSize),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      foregroundColor: colors.onSurfaceVariant,
      shape: const CircleBorder(),
    );
    final leading = onOpenActions == null
        ? null
        : IconButton(
            tooltip: s.text('快捷动作', 'Quick actions'),
            onPressed: inputEnabled ? onOpenActions : null,
            padding: EdgeInsets.zero,
            style: buttonStyle.copyWith(
              backgroundColor: WidgetStatePropertyAll(
                colors.surfaceContainerHigh,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? colors.onSurfaceVariant.withValues(alpha: 0.55)
                    : colors.onSurface,
              ),
            ),
            icon: const Icon(Icons.add_rounded, size: 19),
          );
    final fillHeight = editorHeight != null;
    final input = SizedBox(
      key: editorKey,
      height: editorHeight,
      child: ChatDraftLayout(
        fillHeight: fillHeight,
        child:
            editor ??
            Semantics(
              label: s.text('消息', 'Message'),
              child: TextField(
                controller: controller,
                enabled: inputEnabled,
                focusNode: focusNode,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                minLines: fillHeight ? null : 1,
                maxLines: fillHeight ? null : 4,
                expands: fillHeight,
                textAlignVertical: fillHeight
                    ? TextAlignVertical.top
                    : TextAlignVertical.center,
                onTapOutside: (_) => focusNode.unfocus(),
                decoration: InputDecoration(
                  hintText: s.text('输入你的台词或动作…', 'Type your line or action…'),
                  hintStyle: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontSize: 14,
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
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
    );
    final trailing = <Widget>[
      if (onExpand != null)
        IconButton(
          tooltip: s.text('展开草稿编辑器', 'Expand draft editor'),
          onPressed: inputEnabled ? onExpand : null,
          padding: EdgeInsets.zero,
          style: buttonStyle,
          icon: const Icon(Icons.open_in_full_rounded, size: 17),
        ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, child) {
          final hasText = value.text.trim().isNotEmpty;
          final speech = SpeechInputScope.maybeOf(context);
          final listening = speech?.isListeningTo(controller) ?? false;
          final showSpeechOnly =
              speech != null && !speech.unavailable && (listening || !hasText);
          if (showSpeechOnly) {
            return SpeechInputButton(
              controller: controller,
              enabled: inputEnabled,
              size: buttonSize,
            );
          }
          return IconButton.filled(
            tooltip: _canSend
                ? s.text('发送', 'Send')
                : s.text('发送（暂不可用）', 'Send (unavailable)'),
            onPressed: _canSend && hasText ? _submit : null,
            padding: EdgeInsets.zero,
            style: buttonStyle.copyWith(
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? colors.onSurface.withValues(alpha: 0.38)
                    : colors.onPrimary,
              ),
            ),
            icon: const Icon(Icons.arrow_upward_rounded, size: 19),
          );
        },
      ),
    ];
    return TextFieldTapRegion(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: nyx.surface.withValues(alpha: 0.98),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: nyx.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 3, 6, 3),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 按实际按钮数量和字号保留至少八个字宽，不挤压窄屏编辑区。
              final controlsWidth =
                  (trailing.length + (leading == null ? 0 : 1)) * buttonSize +
                  (leading == null ? 0 : 4);
              final stacked =
                  constraints.maxWidth <
                  controlsWidth +
                      MediaQuery.textScalerOf(context).scale(14) * 8;
              if (stacked) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    input,
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      runSpacing: 4,
                      children: [?leading, ...trailing],
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (leading != null) ...[leading, const SizedBox(width: 4)],
                  Expanded(child: input),
                  ...trailing,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
