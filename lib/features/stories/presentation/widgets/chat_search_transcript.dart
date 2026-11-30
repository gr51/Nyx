// 组装会话搜索栏与惰性定位的完整记录，只为当前命中消息提供高亮范围。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../view_models/chat_search_view_model.dart';
import 'chat_dialogue_message.dart';
import 'chat_search_text.dart';
import 'in_chat_search_bar.dart';

class ChatSearchTranscript extends StatefulWidget {
  const ChatSearchTranscript({
    super.key,
    required this.header,
    required this.messages,
    required this.emptyState,
    required this.onClose,
    this.onQueryChanged,
    this.status,
  });

  final Widget header;
  final List<Widget> messages;
  final Widget emptyState;
  final Widget? status;
  final VoidCallback onClose;
  final ValueChanged<String>? onQueryChanged;

  @override
  State<ChatSearchTranscript> createState() => _ChatSearchTranscriptState();
}

class _ChatSearchTranscriptState extends State<ChatSearchTranscript> {
  final _search = ChatSearchViewModel();
  final _query = TextEditingController();
  final _focus = FocusNode(debugLabel: '会话搜索');
  final _center = GlobalKey();

  @override
  void initState() {
    super.initState();
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.isCurrentOf(context) ?? true)) {
        _focus.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(ChatSearchTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  // 使用渲染记录本身的顺序与键，独立消息同样参与搜索和定位。
  void _sync() => _search.replaceRows([
    for (final message in widget.messages)
      (
        id: message.key,
        text:
            message is ChatDialogueMessage &&
                !message.isHidden &&
                !message.isFolded
            ? message.body
            : '',
      ),
  ]);

  @override
  void dispose() {
    _focus.dispose();
    _query.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _search,
    builder: (context, _) {
      final match = _search.current;
      final location = _search.location;
      final highlight = location?.match;
      final target = location?.message ?? 0;
      return Column(
        children: [
          widget.header,
          InChatSearchBar(
            controller: _query,
            focusNode: _focus,
            onQueryChanged: (value) {
              _search.setQuery(value);
              widget.onQueryChanged?.call(value);
            },
            onClose: widget.onClose,
            matchCount: _search.query.trim().isEmpty
                ? null
                : _search.matches.length,
            currentMatch: match == null ? null : _search.index + 1,
            searching: _search.searching,
            limited: _search.limited,
            onPrevious: () => _search.step(-1),
            onNext: () => _search.step(1),
          ),
          Expanded(
            child: widget.messages.isEmpty
                ? widget.emptyState
                : CustomScrollView(
                    // 同一消息插删前序行时，保留视口而不按新下标重建。
                    key: ValueKey((_search.query, location?.id ?? target)),
                    primary: false,
                    center: _center,
                    slivers: [
                      SliverList.builder(
                        itemCount: target,
                        itemBuilder: (context, index) =>
                            _message(target - index - 1),
                      ),
                      SliverList.builder(
                        key: _center,
                        itemCount: widget.messages.length - target,
                        itemBuilder: (context, index) {
                          final messageIndex = target + index;
                          final child = _message(messageIndex);
                          return highlight?.message == messageIndex
                              ? ChatSearchScope(match: highlight!, child: child)
                              : child;
                        },
                      ),
                      if (widget.status != null)
                        SliverToBoxAdapter(child: widget.status),
                    ],
                  ),
          ),
        ],
      );
    },
  );

  Widget _message(int index) => ChatSearchModeScope(
    child: Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: context.nyx.messageSpacing / 2 + 2,
      ),
      child: widget.messages[index],
    ),
  );
}
