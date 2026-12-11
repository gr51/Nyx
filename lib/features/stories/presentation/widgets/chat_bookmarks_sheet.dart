// 展示当前会话书签与失效目标移除，不展示隐藏或删除的正文。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_skeleton.dart';

import '../../domain/models/chat_bookmark.dart';
import '../view_models/chat_bookmarks_view_model.dart';

class ChatBookmarksSheet extends StatelessWidget {
  const ChatBookmarksSheet({
    super.key,
    required this.model,
    required this.isCurrent,
    required this.onNavigate,
  });
  final ChatBookmarksViewModel model;
  final bool isCurrent;
  final ValueChanged<ChatBookmark> onNavigate;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => SizedBox(
      height: MediaQuery.sizeOf(context).height * .6,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '会话书签',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '关闭书签',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (!isCurrent)
            const Expanded(child: Center(child: Text('会话已切换')))
          else ...[
            if (model.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(child: Text(error)),
                    TextButton(onPressed: model.retry, child: const Text('重试')),
                  ],
                ),
              ),
            Expanded(
              child: model.loading
                  ? const NyxListSkeleton(
                      itemCount: 4,
                      showLeadingAvatar: false,
                    )
                  : model.bookmarks.isEmpty
                  ? const Center(child: Text('暂无书签'))
                  : ListView.builder(
                      itemCount: model.bookmarks.length,
                      itemBuilder: (context, index) {
                        final bookmark = model.bookmarks[index];
                        final exists = model.exists(bookmark);
                        return ListTile(
                          key: ValueKey(bookmark),
                          leading: Icon(
                            exists ? Icons.bookmark : Icons.link_off,
                          ),
                          title: Text(model.label(bookmark)),
                          onTap: exists ? () => onNavigate(bookmark) : null,
                          trailing: IconButton(
                            tooltip: '移除书签',
                            icon: const Icon(Icons.bookmark_remove_outlined),
                            onPressed: model.canChange
                                ? () => model.set(bookmark, added: false)
                                : null,
                          ),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    ),
  );
}
