// 展示已启用的本地短语动作，未接入的生成动作保持禁用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

import 'chat_resource_catalog.dart';

class ChatActionSheet extends StatefulWidget {
  const ChatActionSheet({
    super.key,
    this.repository,
    this.enabledQuickPhraseIds = const [],
    this.onInsertQuickPhrase,
  });

  final ResourceCatalogRepository? repository;
  final List<String> enabledQuickPhraseIds;
  final Future<bool> Function(String)? onInsertQuickPhrase;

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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('短语不可用，请重新读取或检查会话选择')));
    }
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
            _DisabledAction(
              icon: Icons.format_italic_rounded,
              label: '插入动作',
              colors: colors,
            ),
            _DisabledAction(
              icon: Icons.format_quote_rounded,
              label: '插入对话',
              colors: colors,
            ),
            _DisabledAction(
              icon: Icons.auto_awesome_outlined,
              label: '继续生成',
              colors: colors,
            ),
            _DisabledAction(
              icon: Icons.edit_note_rounded,
              label: '帮我回复',
              colors: colors,
            ),
          ],
        ),
      ),
    );
  }
}

class _DisabledAction extends StatelessWidget {
  const _DisabledAction({
    required this.icon,
    required this.label,
    required this.colors,
  });

  final IconData icon;
  final String label;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: false,
    leading: Icon(icon, color: colors.onSurfaceVariant),
    title: Text(label),
  );
}
