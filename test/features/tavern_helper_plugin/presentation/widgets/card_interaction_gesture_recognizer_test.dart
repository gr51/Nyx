// 验证卡片内部交互立即接收完整平台触摸，普通正文仍交外层列表滚动。
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/widgets/card_interaction_gesture_recognizer.dart';

class _CardController extends PlatformViewController {
  final events = <PointerEvent>[];

  @override
  int get viewId => 41;

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {
    events.add(event);
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<void> clearFocus() async {}
}

Widget _fixture(
  _CardController controller,
  ScrollController scroll,
  bool Function(double) allowAt,
) => Directionality(
  textDirection: TextDirection.ltr,
  child: SingleChildScrollView(
    controller: scroll,
    child: Column(
      children: [
        const SizedBox(height: 100),
        SizedBox(
          height: 400,
          child: PlatformViewSurface(
            controller: controller,
            hitTestBehavior: PlatformViewHitTestBehavior.opaque,
            gestureRecognizers: {
              Factory<CardInteractionGestureRecognizer>(
                () => CardInteractionGestureRecognizer(allowAt),
              ),
            },
          ),
        ),
        const SizedBox(height: 1000),
      ],
    ),
  ),
);

void main() {
  testWidgets('visible interaction keeps vertical drag inside platform view', (
    tester,
  ) async {
    final controller = _CardController();
    final scroll = ScrollController();
    await tester.pumpWidget(_fixture(controller, scroll, (_) => true));

    final gesture = await tester.startGesture(const Offset(200, 300));
    await tester.pump();
    // No direction threshold: author touchstart must arrive before dragging.
    expect(controller.events.whereType<PointerDownEvent>(), hasLength(1));
    await gesture.moveBy(const Offset(0, -140));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(scroll.offset, 0);
    expect(controller.events.whereType<PointerMoveEvent>(), isNotEmpty);
    expect(controller.events.whereType<PointerUpEvent>(), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
  });

  testWidgets('ordinary text does not steal the outer transcript drag', (
    tester,
  ) async {
    final controller = _CardController();
    final scroll = ScrollController();
    await tester.pumpWidget(_fixture(controller, scroll, (_) => false));
    await tester.dragFrom(const Offset(200, 300), const Offset(0, -140));
    await tester.pumpAndSettle();

    expect(scroll.offset, greaterThan(0));
    expect(controller.events, isEmpty);
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
  });

  testWidgets(
    'live interaction changes apply without rebuilding platform view',
    (tester) async {
      final controller = _CardController();
      final scroll = ScrollController();
      var active = false;
      double? localY;
      await tester.pumpWidget(
        _fixture(controller, scroll, (offset) {
          localY = offset;
          return active && offset >= 150 && offset <= 250;
        }),
      );
      active = true;
      final gesture = await tester.startGesture(const Offset(200, 300));
      await tester.pump();
      expect(localY, 200);
      expect(controller.events.whereType<PointerDownEvent>(), hasLength(1));
      await gesture.up();
      await tester.pumpAndSettle();

      controller.events.clear();
      active = false;
      await tester.dragFrom(const Offset(200, 300), const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(controller.events, isEmpty);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    },
  );
}
