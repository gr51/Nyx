// 验证雨夜背景的动画绘制隔离、静态场景与减少动态效果行为。
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/ambient_scene.dart';

void main() {
  testWidgets('天气动画仅通知画布，不重建内容或静态景观', (tester) async {
    var contentBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AmbientScene(
          child: Builder(
            builder: (context) {
              contentBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final paints = tester.widgetList<CustomPaint>(_scenePaints());
    expect(paints, hasLength(2));
    final landscape = paints.first.painter;
    final weather = paints.last.painter!;
    final initialBuilds = contentBuilds;
    var notifications = 0;
    void onWeather() => notifications++;

    weather.addListener(onWeather);
    await tester.pump(const Duration(seconds: 4));
    weather.removeListener(onWeather);

    expect(notifications, greaterThan(0));
    expect(contentBuilds, initialBuilds);
    expect(
      tester.widgetList<CustomPaint>(_scenePaints()).first.painter,
      same(landscape),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('天气画面随时间变化，24 秒循环回到同一构图', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AmbientScene(child: SizedBox.expand())),
    );
    await tester.pump();
    final weather = tester
        .widgetList<CustomPaint>(_scenePaints())
        .last
        .painter!;
    final firstFrame = await _snapshot(tester, weather);
    await tester.pump(const Duration(seconds: 4));
    final movingFrame = await _snapshot(tester, weather);
    expect(listEquals(firstFrame, movingFrame), isFalse);

    await tester.pump(const Duration(seconds: 20));
    final loopFrame = await _snapshot(tester, weather);
    var difference = 0;
    for (var i = 0; i < firstFrame.length; i++) {
      difference += (firstFrame[i] - loopFrame[i]).abs();
    }
    // Permit subpixel rounding, not a visible jump at the loop seam.
    expect(difference / firstFrame.length, lessThan(0.01));
    expect(tester.takeException(), isNull);
  });
}

Finder _scenePaints() => find.descendant(
  of: find.byType(AmbientScene),
  matching: find.byType(CustomPaint),
);

Future<Uint8List> _snapshot(WidgetTester tester, CustomPainter painter) async {
  return (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder), const Size(180, 320));
    final picture = recorder.endRecording();
    final image = await picture.toImage(180, 320);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return Uint8List.fromList(data!.buffer.asUint8List());
    } finally {
      image.dispose();
      picture.dispose();
    }
  }))!;
}
