// 将当前会话的卡片视图绑定到消息内文档区间，供原生消息与展示插件共用。
import 'package:material_ui/material_ui.dart';

class ChatInlineCompatibilityScope extends InheritedWidget {
  const ChatInlineCompatibilityScope({
    super.key,
    required this.messageKey,
    required this.card,
    this.segment,
    this.segments = const [],
    required super.child,
  });

  final String? messageKey;
  final Widget? card;
  final ({int start, int end, int frameIndex})? segment;
  final List<({int start, int end, int frameIndex, Widget card})> segments;

  static ChatInlineCompatibilityScope? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ChatInlineCompatibilityScope>();

  Widget? cardFor(String key) => messageKey == key ? card : null;

  List<({int start, int end, int frameIndex, Widget card})> segmentsFor(
    String key,
  ) => messageKey == key
      ? segments
      : const <({int start, int end, int frameIndex, Widget card})>[];

  @override
  bool updateShouldNotify(ChatInlineCompatibilityScope oldWidget) =>
      messageKey != oldWidget.messageKey ||
      segment != oldWidget.segment ||
      !identical(card, oldWidget.card) ||
      segments.length != oldWidget.segments.length ||
      List.generate(segments.length, (index) => index).any(
        (index) =>
            segments[index].start != oldWidget.segments[index].start ||
            segments[index].end != oldWidget.segments[index].end ||
            segments[index].frameIndex !=
                oldWidget.segments[index].frameIndex ||
            !identical(segments[index].card, oldWidget.segments[index].card),
      );
}
