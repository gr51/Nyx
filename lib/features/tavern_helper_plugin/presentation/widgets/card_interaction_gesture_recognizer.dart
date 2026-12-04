// 仅在卡片存在可见弹层或内部滚动区时，立即将完整触摸序列交给平台视图。
import 'package:flutter/gestures.dart';

/// 普通流式正文不竞争手势，保留外层聊天列表的滚动；交互区不再等待方向竞争。
class CardInteractionGestureRecognizer extends EagerGestureRecognizer {
  CardInteractionGestureRecognizer(this.allowAt);

  final bool Function(double offset) allowAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      allowAt(event.localPosition.dy) && super.isPointerAllowed(event);
}
