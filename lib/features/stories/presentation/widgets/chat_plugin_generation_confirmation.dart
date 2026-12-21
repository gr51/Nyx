// 在可见的插件面板上方确认本次模型请求，不把确认权交给插件自己的界面。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
    final s = NyxStrings.of(context);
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
              s.text('$name 请求生成', '$name requested generation'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              raw == null
                  ? s.text(
                      '使用当前会话上下文与已启用的记忆',
                      'Uses current session context and active memory',
                    )
                  : s.text('只发送以下提示词', 'Sends only the following prompts'),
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
                    raw == null ? input : raw.map((p) => _display(s, p)).join('\n\n'),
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
                TextButton(
                  onPressed: onDecline,
                  child: Text(s.text('拒绝', 'Deny')),
                ),
                FilledButton.tonal(
                  onPressed: onApprove,
                  child: Text(s.text('允许本次生成', 'Allow once')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _display(NyxStrings s, PluginPrompt prompt) {
    final role = switch (prompt.role) {
      'system' => s.text('系统', 'System'),
      'assistant' => s.text('助手', 'Assistant'),
      _ => s.text('用户', 'User'),
    };
    return s.text('$role：\n${prompt.content}', '$role:\n${prompt.content}');
  }
}
