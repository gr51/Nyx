// 按稳定书签身份居中定位当前投影，避免失效目标跳到其他消息。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/chat_bookmark.dart';
import 'chat_dialogue_message.dart';

class ChatBookmarkTranscript extends StatefulWidget {
  const ChatBookmarkTranscript({
    super.key,
    required this.header,
    required this.messages,
    required this.target,
    required this.request,
    required this.onClose,
    this.status,
  });
  final Widget header;
  final List<Widget> messages;
  final ChatBookmark target;
  final int request;
  final VoidCallback onClose;
  final Widget? status;
  @override
  State<ChatBookmarkTranscript> createState() => _ChatBookmarkTranscriptState();
}

class _ChatBookmarkTranscriptState extends State<ChatBookmarkTranscript> {
  final _center = GlobalKey();
  @override
  Widget build(BuildContext context) {
    final target = widget.messages.indexWhere(
      (message) =>
          message is ChatDialogueMessage &&
          message.bookmark == widget.target &&
          !message.isHidden &&
          !message.isStreaming,
    );
    Widget messageAt(int index) => Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: context.nyx.messageSpacing / 2 + 2,
      ),
      child: widget.messages[index],
    );
    return Column(
      children: [
        widget.header,
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton.icon(
            onPressed: widget.onClose,
            icon: const Icon(Icons.close),
            label: const Text('返回对话'),
          ),
        ),
        Expanded(
          child: target < 0
              ? const Center(child: Text('消息不可用，无法定位'))
              : CustomScrollView(
                  key: ValueKey((widget.target, widget.request)),
                  primary: false,
                  center: _center,
                  slivers: [
                    SliverList.builder(
                      itemCount: target,
                      itemBuilder: (_, index) => messageAt(target - index - 1),
                    ),
                    SliverList.builder(
                      key: _center,
                      itemCount: widget.messages.length - target,
                      itemBuilder: (_, index) => index == 0
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                border: BorderDirectional(
                                  start: BorderSide(
                                    width: 3,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ),
                              ),
                              child: messageAt(target),
                            )
                          : messageAt(target + index),
                    ),
                    if (widget.status != null)
                      SliverToBoxAdapter(child: widget.status),
                  ],
                ),
        ),
      ],
    );
  }
}
