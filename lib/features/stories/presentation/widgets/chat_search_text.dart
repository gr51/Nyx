// 仅为当前匹配绘制高亮并定位文字范围，保留原始文本和消息操作内容。
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../view_models/chat_search_view_model.dart';

class ChatSearchModeScope extends InheritedWidget {
  const ChatSearchModeScope({super.key, required super.child});

  @override
  bool updateShouldNotify(ChatSearchModeScope oldWidget) => false;
}

class ChatSearchScope extends InheritedWidget {
  const ChatSearchScope({super.key, required this.match, required super.child});

  final ChatSearchMatch match;

  @override
  bool updateShouldNotify(ChatSearchScope oldWidget) =>
      match != oldWidget.match;
}

class ChatSearchText extends StatefulWidget {
  const ChatSearchText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  State<ChatSearchText> createState() => _ChatSearchTextState();
}

class _ChatSearchTextState extends State<ChatSearchText> {
  final _textKey = GlobalKey();
  ChatSearchMatch? _last;

  @override
  Widget build(BuildContext context) {
    final match = context
        .dependOnInheritedWidgetOfExactType<ChatSearchScope>()
        ?.match;
    if (match == null || match.end > widget.text.length) {
      _last = null;
      return Text(widget.text, style: widget.style);
    }
    if (match != _last) {
      _last = match;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(match));
    }
    final colors = Theme.of(context).colorScheme;
    return Text.rich(
      key: _textKey,
      TextSpan(
        children: [
          TextSpan(text: widget.text.substring(0, match.start)),
          TextSpan(
            text: widget.text.substring(match.start, match.end),
            style: TextStyle(
              backgroundColor: colors.primaryContainer,
              color: colors.onPrimaryContainer,
              decoration: TextDecoration.underline,
            ),
          ),
          TextSpan(text: widget.text.substring(match.end)),
        ],
      ),
      style: widget.style,
    );
  }

  void _reveal(ChatSearchMatch match) {
    if (!mounted || match != _last) return;
    final paragraph = _textKey.currentContext?.findRenderObject();
    if (paragraph is! RenderParagraph) return;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: match.start, extentOffset: match.end),
    );
    if (boxes.isEmpty) return;
    final position = Scrollable.of(context).position;
    final offset = RenderAbstractViewport.of(paragraph)
        .getOffsetToReveal(paragraph, 0.25, rect: boxes.first.toRect())
        .offset;
    position.jumpTo(
      offset.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }
}
