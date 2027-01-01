// 展示共享草稿的全高编辑界面；收起只返回对话，发送和停止始终由独立按钮触发。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'chat_image_strip.dart';

class ChatExpandedDraftEditor extends StatelessWidget {
  const ChatExpandedDraftEditor({
    super.key,
    required this.editor,
    required this.controller,
    required this.onClose,
    this.onSend,
    this.onStop,
    this.status,
  });

  final Widget editor;
  final TextEditingController controller;
  final VoidCallback onClose;
  final VoidCallback? onSend;
  final VoidCallback? onStop;
  final Widget? status;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              _toolbar(context),
              const Divider(height: 1),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: ChatDraftImageStrip(),
              ),
              Expanded(child: editor),
              if (status != null)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.3,
                  ),
                  child: SingleChildScrollView(child: status),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _toolbar(BuildContext context) {
    final s = NyxStrings.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: s.text('收起编辑器', 'Collapse editor'),
            onPressed: onClose,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.close_rounded),
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                s.text('编辑草稿', 'Edit draft'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, child) => IconButton.filled(
              tooltip: onStop != null
                  ? s.text('停止生成', 'Stop generating')
                  : (onSend != null
                        ? s.text('发送', 'Send')
                        : s.text('发送（暂不可用）', 'Send (unavailable)')),
              onPressed: onStop ??
                  ((value.text.trim().isNotEmpty ||
                          ChatImageDraftScope.hasImages(context))
                      ? onSend
                      : null),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                onStop != null ? Icons.stop_rounded : Icons.send_rounded,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
