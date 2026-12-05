// 在输入框上方展示当前会话的卡片脚本按钮，点击后交由卡片运行时派发对应脚本事件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../view_models/chat_view_model.dart';
import '../services/chat_card_surface_runtime.dart';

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
        final nyx = context.nyx;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SingleChildScrollView(
              key: const Key('chat-script-buttons'),
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  for (final button in buttons)
                    OutlinedButton(
                      key: ValueKey(('chat-script-button', button.id)),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: nyx.surface,
                        foregroundColor: nyx.text,
                        side: BorderSide(
                          color: nyx.border.withValues(alpha: 0.85),
                          width: 0.75,
                        ),
                        minimumSize: const Size(44, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        textStyle: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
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
