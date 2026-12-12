// 根据选角和历史状态提示开始或选择对话，提供直接进入历史的入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({
    super.key,
    required this.onOpenCharacters,
    required this.onOpenImport,
    this.hasCharacter = false,
    this.onOpenHistory,
    this.greetingControls,
  });

  final VoidCallback onOpenCharacters;
  final VoidCallback onOpenImport;
  final bool hasCharacter;
  final VoidCallback? onOpenHistory;
  final Widget? greetingControls;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final chooseHistory = onOpenHistory != null;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: nyx.surfaceAlt,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: nyx.border,
                      width: 0.75,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    chooseHistory
                        ? Icons.forum_outlined
                        : Icons.auto_awesome_outlined,
                    color: nyx.accent,
                    size: 22,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(
                  chooseHistory
                      ? s.text('选择一段对话', 'Choose a conversation')
                      : s.text('还没有对话', 'No conversations yet'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: nyx.text,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                chooseHistory
                    ? s.text(
                        '打开历史对话，继续上次的故事。',
                        'Open conversation history to continue your story.',
                      )
                    : (hasCharacter
                          ? s.text(
                              '在下方输入消息，开始对话。',
                              'Type a message below to start chatting.',
                            )
                          : s.text(
                              '选择一位角色，开始新的对话。',
                              'Choose a character to start a new conversation.',
                            )),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: nyx.muted,
                  height: 1.45,
                ),
              ),
              if (greetingControls != null) ...[
                const SizedBox(height: 16),
                greetingControls!,
              ],
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: onOpenHistory ?? onOpenCharacters,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      chooseHistory
                          ? s.text('打开历史对话', 'Open history')
                          : s.text('浏览角色', 'Browse characters'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: chooseHistory ? onOpenCharacters : onOpenImport,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: nyx.text,
                      side: BorderSide(color: nyx.border, width: 0.8),
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      chooseHistory
                          ? s.text('浏览角色', 'Browse characters')
                          : s.text('导入角色卡', 'Import character'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
