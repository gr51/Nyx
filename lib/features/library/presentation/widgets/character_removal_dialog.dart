// 确认移除角色及其关联会话和插件状态，并提供角色移除失败重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import '../view_models/library_view_model.dart';

class CharacterRemovalDialog extends StatelessWidget {
  const CharacterRemovalDialog({super.key, required this.viewModel, required this.name});
  final LibraryViewModel viewModel;
  final String name;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: viewModel,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return PopScope(
        canPop: !viewModel.removing,
        child: AlertDialog(
          title: Text(s.text('移除「$name」？', 'Remove "$name"?')),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.text(
                  '将移除角色，并删除该角色的会话、聊天记录、插件会话状态及未被引用的角色专属世界书与正则。',
                  'This removes the character and deletes its sessions, chat history, plugin session state, and unreferenced character-bound worldbooks and regex rules.',
                ),
              ),
              if (viewModel.removalFailed)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      s.text('无法移除，请重试。', 'Could not remove. Please retry.'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: viewModel.removing ? null : () => Navigator.of(context).pop(),
              child: Text(s.cancel),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: viewModel.removing
                  ? null
                  : () async {
                      if (await viewModel.confirmRemoval() && context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
              child: Text(
                viewModel.removalFailed ? s.retry : s.text('移除', 'Remove'),
              ),
            ),
          ],
        ),
      );
    },
  );
}
