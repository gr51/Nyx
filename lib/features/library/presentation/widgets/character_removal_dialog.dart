// 确认只从角色库移除，保留聊天历史并提供失败重试。
import 'package:material_ui/material_ui.dart';
import '../view_models/library_view_model.dart';

class CharacterRemovalDialog extends StatelessWidget {
  const CharacterRemovalDialog({super.key, required this.viewModel, required this.name});
  final LibraryViewModel viewModel;
  final String name;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: viewModel,
    builder: (context, _) => PopScope(
      canPop: !viewModel.removing,
      child: AlertDialog(
        title: Text('移除「$name」？'), scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('仅从角色库移除，已有会话及聊天记录会保留。'),
          if (viewModel.removalFailed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '无法移除，请重试。',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
        ]),
        actions: [
          TextButton(onPressed: viewModel.removing ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: viewModel.removing ? null : () async {
              if (await viewModel.confirmRemoval() && context.mounted) Navigator.of(context).pop();
            },
            child: Text(viewModel.removalFailed ? '重试' : '移除'),
          ),
        ],
      ),
    ),
  );
}
