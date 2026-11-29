// 根据选角和历史状态提示开始或选择对话，提供直接进入历史的入口。
import 'package:material_ui/material_ui.dart';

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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final chooseHistory = onOpenHistory != null;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.onSurfaceVariant,
                  size: 22,
                ),
              ),
              const SizedBox(height: 14),
              Semantics(
                header: true,
                child: Text(
                  chooseHistory ? '选择一段对话' : '还没有对话',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                chooseHistory
                    ? '打开历史对话，继续上次的故事。'
                    : (hasCharacter ? '在下方输入消息，开始对话。' : '选择一位角色，开始新的对话。'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (greetingControls != null) ...[
                const SizedBox(height: 14),
                greetingControls!,
              ],
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: onOpenHistory ?? onOpenCharacters,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(112, 42),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      chooseHistory ? '打开历史对话' : '浏览角色',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  TextButton(
                    onPressed: chooseHistory ? onOpenCharacters : onOpenImport,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(112, 42),
                      foregroundColor: colors.primary,
                    ),
                    child: Text(
                      chooseHistory ? '浏览角色' : '导入角色卡',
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
