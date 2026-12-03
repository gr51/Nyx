// 在输入框上方展示当前会话的卡片脚本按钮，点击后交由卡片运行时派发对应脚本事件。
import 'package:material_ui/material_ui.dart';

import '../view_models/chat_view_model.dart';
import 'chat_compatibility_surface.dart';

/// 只在当前会话确实有可见按钮时占位；没有按钮、未授权或插件撤销后不渲染任何内容。
class ChatScriptButtonsBar extends StatelessWidget {
  const ChatScriptButtonsBar({
    super.key,
    required this.chat,
    required this.port,
  });

  final ChatViewModel? chat;

  /// 每次构建时重新解析，插件池尚未挂载或已释放时返回 null。
  final ChatCardSessionPort? Function() port;

  @override
  Widget build(BuildContext context) {
    final model = chat;
    return AnimatedBuilder(
      animation: model ?? const _NoopListenable(),
      builder: (context, _) {
        final session = port();
        final buttons = session?.scriptButtons() ?? const [];
        if (session == null || buttons.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SingleChildScrollView(
              key: const Key('chat-script-buttons'),
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  for (final button in buttons)
                    FilledButton.tonal(
                      key: ValueKey(('chat-script-button', button.id)),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 40),
                        tapTargetSize: MaterialTapTargetSize.padded,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        textStyle: theme.textTheme.labelLarge,
                      ),
                      onPressed: () => session.triggerScriptButton(button.id),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(
                          button.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NoopListenable implements Listenable {
  const _NoopListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
