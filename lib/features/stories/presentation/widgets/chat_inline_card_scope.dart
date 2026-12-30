// 将当前会话的卡片视图绑定到消息内文档区间，供原生消息与展示插件共用。
import 'package:material_ui/material_ui.dart';

class ChatInlineCompatibilityScope extends InheritedWidget {
  const ChatInlineCompatibilityScope({
    super.key,
    required this.messageKey,
    required this.card,
    this.segment,
    this.segments = const [],
    this.isHistoricalMessage = false,
    this.canLoadMessage,
    this.onLoadMessage,
    this.onReturnToLatest,
    required super.child,
  });

  final String? messageKey;
  final Widget? card;
  final ({int start, int end, int frameIndex})? segment;
  final List<({int start, int end, int frameIndex, Widget card})> segments;
  final bool isHistoricalMessage;
  final bool Function(String messageKey)? canLoadMessage;
  final void Function(String messageKey)? onLoadMessage;
  final VoidCallback? onReturnToLatest;

  static ChatInlineCompatibilityScope? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ChatInlineCompatibilityScope>();

  Widget? cardFor(String key) => messageKey == key ? card : null;

  List<({int start, int end, int frameIndex, Widget card})> segmentsFor(
    String key,
  ) => messageKey == key
      ? segments
      : const <({int start, int end, int frameIndex, Widget card})>[];

  bool canLoadMessageFor(String key) =>
      onLoadMessage != null && (canLoadMessage?.call(key) ?? true);

  bool isHistoricalMessageFor(String key) =>
      isHistoricalMessage && messageKey == key && onReturnToLatest != null;

  void loadMessage(String key) => onLoadMessage?.call(key);

  @override
  bool updateShouldNotify(ChatInlineCompatibilityScope oldWidget) =>
      messageKey != oldWidget.messageKey ||
      segment != oldWidget.segment ||
      !identical(card, oldWidget.card) ||
      isHistoricalMessage != oldWidget.isHistoricalMessage ||
      canLoadMessage != oldWidget.canLoadMessage ||
      onLoadMessage != oldWidget.onLoadMessage ||
      onReturnToLatest != oldWidget.onReturnToLatest ||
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
