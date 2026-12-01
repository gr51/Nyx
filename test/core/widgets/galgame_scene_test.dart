// 验证舞台立绘切换的淡入淡出，而不是瞬时替换。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/galgame_scene.dart';

final _first = MemoryImage(Uint8List.fromList([1, 2, 3]));
final _second = MemoryImage(Uint8List.fromList([4, 5, 6]));

Widget _scene(ImageProvider<Object> sprite) => MaterialApp(
  home: Scaffold(
    body: GalgameScene(sprite: sprite, backdrop: const SizedBox.expand()),
  ),
);

void main() {
  testWidgets('切换立绘时新旧两张同时淡入淡出', (tester) async {
    await tester.pumpWidget(_scene(_first));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);

    await tester.pumpWidget(_scene(_second));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(Image), findsNWidgets(2));

    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(
      (tester.widget<Image>(find.byType(Image)).image as MemoryImage).bytes,
      _second.bytes,
    );
  });

  testWidgets('没有立绘时只显示背景占位', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GalgameScene(backdrop: SizedBox.expand()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
  });
}
