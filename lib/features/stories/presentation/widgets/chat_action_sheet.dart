// 展示快捷短语、文本格式插入及续写/代写等生成动作，未满足条件时清晰禁用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

import 'chat_resource_catalog.dart';

class ChatActionSheet extends StatefulWidget {
  const ChatActionSheet({
    super.key,
    this.repository,
    this.enabledQuickPhraseIds = const [],
    this.onInsertQuickPhrase,
    this.onInsertAction,
    this.onInsertDialogue,
    this.onContinue,
    this.onImpersonate,
  });

  final ResourceCatalogRepository? repository;
  final List<String> enabledQuickPhraseIds;
  final Future<bool> Function(String)? onInsertQuickPhrase;
  final VoidCallback? onInsertAction;
  final VoidCallback? onInsertDialogue;
  final VoidCallback? onContinue;
  final VoidCallback? onImpersonate;

  @override
  State<ChatActionSheet> createState() => _ChatActionSheetState();
}

class _ChatActionSheetState extends State<ChatActionSheet> {
  bool _inserting = false;

  Future<void> _insert(String id) async {
    if (_inserting || widget.onInsertQuickPhrase == null) return;
    setState(() => _inserting = true);
    final inserted = await widget.onInsertQuickPhrase!(id);
    if (!mounted) return;
    setState(() => _inserting = false);
    if (inserted) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('短语不可用，请重新读取或检查会话选择')),
      );
    }
  }

  void _runAndClose(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('快捷动作', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            ChatResourceCatalog(
              repository: widget.repository,
              builder: (context, catalog) {
                if (catalog == null) return const SizedBox.shrink();
                final actions = [
                  for (final id in widget.enabledQuickPhraseIds)
                    for (final plugin in catalog.quickPhrases)
                      if (plugin.id == id) plugin,
                ];
                if (actions.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('未启用快捷短语，可在会话快捷短语中选择'),
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final plugin in actions)
                      ListTile(
                        key: ValueKey('chat-quick-phrase-action-${plugin.id}'),
                        leading: const Icon(Icons.add_comment_outlined),
                        title: Text(plugin.actionName),
                        subtitle: const Text('插入当前草稿'),
                        enabled:
                            !_inserting && widget.onInsertQuickPhrase != null,
                        onTap: !_inserting && widget.onInsertQuickPhrase != null
                            ? () => _insert(plugin.id)
                            : null,
                      ),
                  ],
                );
              },
            ),
            _SheetActionTile(
              key: const Key('chat-action-insert-action'),
              icon: Icons.format_italic_rounded,
              label: '插入动作',
              subtitle: '在草稿中插入 *动作* 标记',
              colors: colors,
              onTap: widget.onInsertAction == null
                  ? null
                  : () => _runAndClose(widget.onInsertAction!),
            ),
            _SheetActionTile(
              key: const Key('chat-action-insert-dialogue'),
              icon: Icons.format_quote_rounded,
              label: '插入对话',
              subtitle: '在草稿中插入「对话」引号',
              colors: colors,
              onTap: widget.onInsertDialogue == null
                  ? null
                  : () => _runAndClose(widget.onInsertDialogue!),
            ),
            const Divider(height: 16),
            _SheetActionTile(
              key: const Key('chat-action-continue'),
              icon: Icons.auto_awesome_outlined,
              label: '继续生成',
              subtitle: '接续最后一条角色回复末尾继续写作',
              colors: colors,
              onTap: widget.onContinue == null
                  ? null
                  : () => _runAndClose(widget.onContinue!),
            ),
            _SheetActionTile(
              key: const Key('chat-action-impersonate'),
              icon: Icons.edit_note_rounded,
              label: '帮我回复',
              subtitle: '以当前人设视角起草回复并填入输入框',
              colors: colors,
              onTap: widget.onImpersonate == null
                  ? null
                  : () => _runAndClose(widget.onImpersonate!),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetActionTile extends StatelessWidget {
  const _SheetActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final ColorScheme colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return ListTile(
      enabled: enabled,
      leading: Icon(
        icon,
        color: enabled ? colors.primary : colors.onSurfaceVariant,
      ),
      title: Text(label),
      subtitle: enabled ? Text(subtitle) : null,
      onTap: onTap,
    );
  }
}
