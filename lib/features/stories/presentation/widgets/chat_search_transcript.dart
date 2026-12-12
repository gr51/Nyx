// 组装会话搜索栏与惰性定位的完整记录，只为当前命中消息提供高亮范围。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../data/services/chat_readable_preview.dart';
import '../../domain/models/chat_bookmark.dart';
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
    this.onJumpToMessage,
    this.onQueryChanged,
    this.status,
  });

  final Widget header;
  final List<Widget> messages;
  final Widget emptyState;
  final Widget? status;
  final VoidCallback onClose;
  final ValueChanged<ChatBookmark>? onJumpToMessage;
  final ValueChanged<String>? onQueryChanged;

  @override
  State<ChatSearchTranscript> createState() => _ChatSearchTranscriptState();
}

class _ChatSearchTranscriptState extends State<ChatSearchTranscript> {
  final _search = ChatSearchViewModel();
  final _query = TextEditingController();
  final _focus = FocusNode(debugLabel: '会话搜索');
  final _center = GlobalKey();
  int _jumpRevision = 0;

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

  String _searchableText(ChatDialogueMessage message) {
    final preview = readableCharacterCardPreview(message.body);
    return preview.hasCard ? preview.text : message.body;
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
            ? _searchableText(message)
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

  void _jumpToMatchIndex(int matchIndex) {
    if (matchIndex < 0 || matchIndex >= _search.matches.length) return;
    _focus.unfocus();
    final delta = matchIndex - _search.index;
    if (delta != 0) _search.step(delta);
    setState(() => _jumpRevision++);
  }

  void _jumpOutToConversation(int messageIndex) {
    final onJump = widget.onJumpToMessage;
    if (onJump == null ||
        messageIndex < 0 ||
        messageIndex >= widget.messages.length) {
      return;
    }
    final msg = widget.messages[messageIndex];
    if (msg is ChatDialogueMessage && msg.bookmark != null) {
      _focus.unfocus();
      onJump(msg.bookmark!);
    }
  }

  String _snippetFor(ChatSearchMatch m) {
    if (m.message < 0 || m.message >= widget.messages.length) return '';
    final w = widget.messages[m.message];
    if (w is! ChatDialogueMessage) return '';
    final text = _searchableText(w).replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) return '';
    final start = (m.start - 18).clamp(0, text.length);
    final end = (m.end + 36).clamp(0, text.length);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < text.length ? '…' : '';
    return '$prefix${text.substring(start, end)}$suffix';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _search,
    builder: (context, _) {
      final match = _search.current;
      final location = _search.location;
      final highlight = location?.match;
      final target = location?.message ?? 0;
      final hasMatches = _search.matches.isNotEmpty;
      final targetBookmark =
          target >= 0 &&
              target < widget.messages.length &&
              widget.messages[target] is ChatDialogueMessage
          ? (widget.messages[target] as ChatDialogueMessage).bookmark
          : null;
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
            onPrevious: () => _jumpToMatchIndex(_search.index - 1),
            onNext: () => _jumpToMatchIndex(_search.index + 1),
            onJumpToMatch:
                hasMatches &&
                    targetBookmark != null &&
                    widget.onJumpToMessage != null
                ? () => _jumpOutToConversation(target)
                : null,
          ),
          if (hasMatches)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 168),
              child: Material(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _search.matches.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, idx) {
                    final m = _search.matches[idx];
                    final active = idx == _search.index;
                    final msg = widget.messages[m.message];
                    final speaker = msg is ChatDialogueMessage
                        ? (msg.isUser ? '你' : (msg.speaker ?? ''))
                        : '';
                    return ListTile(
                      dense: true,
                      selected: active,
                      visualDensity: VisualDensity.compact,
                      leading: Text(
                        '${idx + 1}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      title: Text(
                        _snippetFor(m),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: speaker.isEmpty
                          ? null
                          : Text(
                              speaker,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                      onTap: () {
                        if (widget.onJumpToMessage != null &&
                            msg is ChatDialogueMessage &&
                            msg.bookmark != null) {
                          _jumpOutToConversation(m.message);
                        } else {
                          _jumpToMatchIndex(idx);
                        }
                      },
                    );
                  },
                ),
              ),
            ),
          Expanded(
            child: widget.messages.isEmpty
                ? widget.emptyState
                : CustomScrollView(
                    // 同一消息插删前序行时，保留视口而不按新下标重建。
                    key: ValueKey((
                      _search.query,
                      location?.id ?? target,
                      _jumpRevision,
                    )),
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
                          if (highlight?.message != messageIndex) return child;
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              border: BorderDirectional(
                                start: BorderSide(
                                  width: 3,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ),
                            child: ChatSearchScope(
                              match: highlight!,
                              child: child,
                            ),
                          );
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

  Widget _message(int index) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: 16,
      vertical: context.nyx.messageSpacing / 2 + 2,
    ),
    child: widget.messages[index],
  );
}
