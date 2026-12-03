// 在可见的插件面板上方确认本次模型请求，不把确认权交给插件自己的界面。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/plugin_generation_request.dart';

class ChatPluginGenerationConfirmation extends StatelessWidget {
  const ChatPluginGenerationConfirmation({
    super.key,
    required this.name,
    required this.spec,
    required this.onApprove,
    required this.onDecline,
  });

  final String name;
  final PluginGenerationSpec spec;
  final VoidCallback? onApprove;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final raw = spec.rawPrompts;
    final input = spec.userInput;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$name 请求生成',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              raw == null ? '使用当前会话上下文与已启用的记忆' : '只发送以下提示词',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (raw != null || input.isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 104),
                child: SingleChildScrollView(
                  primary: false,
                  child: Text(
                    raw == null ? input : raw.map(_display).join('\n\n'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
            ],
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              children: [
                TextButton(onPressed: onDecline, child: const Text('拒绝')),
                FilledButton.tonal(
                  onPressed: onApprove,
                  child: const Text('允许本次生成'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _display(PluginPrompt prompt) {
    final role = switch (prompt.role) {
      'system' => '系统',
      'assistant' => '助手',
      _ => '用户',
    };
    return '$role：\n${prompt.content}';
  }
}
