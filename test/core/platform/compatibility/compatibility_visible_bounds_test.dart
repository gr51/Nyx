// 验证平台视图可见片段包含 Flutter 视口、嵌套裁剪及滚动后的本地偏移，不依赖 Android。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_visible_bounds.dart';

void main() {
  testWidgets('long card uses local visible offset after transcript scroll', (
    tester,
  ) async {
    final key = GlobalKey();
    final scroll = ScrollController();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 376,
            height: 600,
            child: SingleChildScrollView(
              controller: scroll,
              child: SizedBox(key: key, width: 376, height: 1410),
            ),
          ),
        ),
      ),
    );
    final box = key.currentContext!.findRenderObject()! as RenderBox;
    expect(
      compatibilityVisibleBounds(box),
      const Rect.fromLTWH(0, 0, 376, 600),
    );
    scroll.jumpTo(700);
    await tester.pump();
    expect(
      compatibilityVisibleBounds(box),
      const Rect.fromLTWH(0, 700, 376, 600),
    );
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
  });

  testWidgets('nested clip rect is intersected rather than using screen size', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ClipRect(
            child: SizedBox(
              width: 376,
              height: 480,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minHeight: 1410,
                maxHeight: 1410,
                child: SizedBox(key: key, width: 376, height: 1410),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      compatibilityVisibleBounds(
        key.currentContext!.findRenderObject()! as RenderBox,
      ),
      const Rect.fromLTWH(0, 0, 376, 480),
    );
  });
}
