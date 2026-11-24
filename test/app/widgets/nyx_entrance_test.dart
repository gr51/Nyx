// 验证启动入场的就绪等待、动画时序与首页交互开放行为。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_entrance.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('slow startup waits for first raster before starting entrance', (
    tester,
  ) async {
    final ready = Completer<void>();
    await tester.pumpWidget(_host(ready: ready.future));
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(NyxEntrance.waitingKey), findsOneWidget);
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    ready.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(NyxEntrance.waitingKey), findsNothing);
    expect(find.byKey(NyxEntrance.splashKey), findsOneWidget);
    await tester.pump();
    await tester.pump(NyxEntrance.duration);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native wait holds the static t=0 frame until ready', (
    tester,
  ) async {
    final ready = Completer<void>();
    await tester.pumpWidget(_host(ready: ready.future));
    await tester.pump();

    expect(find.byKey(NyxEntrance.waitingKey), findsOneWidget);
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(find.text('Home action').hitTestable(), findsNothing);
    expect(tester.getSize(find.byType(ClipOval)), const Size.square(192));
    expect(_portraitScale(tester), 1);
    expect(
      tester
          .widget<TickerMode>(find.byKey(NyxEntrance.backgroundTickerKey))
          .enabled,
      isFalse,
    );
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pump(const Duration(milliseconds: 140));
    expect(find.byKey(NyxEntrance.waitingKey), findsOneWidget);
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(_portraitScale(tester), 1);
    expect(tester.binding.transientCallbackCount, 0);

    ready.complete();
    await tester.pump();
    expect(find.byKey(NyxEntrance.waitingKey), findsOneWidget);
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    await tester.pump();
    expect(find.byKey(NyxEntrance.waitingKey), findsNothing);
    expect(find.byKey(NyxEntrance.splashKey), findsOneWidget);
    expect(tester.getSize(find.byType(ClipOval)), const Size.square(192));
    expect(_portraitScale(tester), 1);
    expect(
      find.descendant(
        of: find.byType(NyxEntrance),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );

    await tester.pump(NyxEntrance.duration);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('breathing continues into a short diagonal dissolve', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 640));
    final atBreathPeak = _scale(tester);
    expect(find.byType(ClipPath), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ClipPath), findsOneWidget);
    expect(_scale(tester), lessThan(atBreathPeak));

    await tester.pump(const Duration(milliseconds: 116));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first tap on the exposed control remains usable', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_host(onPressed: () => taps++));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 760));
    expect(find.byType(ClipPath), findsOneWidget);
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    expect(taps, 1);
    expect(
      tester
          .widget<TickerMode>(find.byKey(NyxEntrance.backgroundTickerKey))
          .enabled,
      isTrue,
    );
  });

  testWidgets('first tap during entrance completes it without clicking home', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_host(onPressed: () => taps++));
    await tester.pump();
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(taps, 0);
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(find.text('Home action').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'reduced motion shows the home immediately without extra frames',
    (tester) async {
      await tester.pumpWidget(_host(disableAnimations: true));
      expect(find.byKey(NyxEntrance.splashKey), findsNothing);
      expect(find.text('Home action').hitTestable(), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('ready failure reveals home instead of stranding splash', (
    tester,
  ) async {
    final ready = Completer<void>();
    await tester.pumpWidget(_host(ready: ready.future));
    ready.completeError(StateError('rasterization unavailable'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'backgrounding ends the entrance and foreground does not replay',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      await tester.pumpWidget(_host());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(find.byKey(NyxEntrance.splashKey), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    },
  );

  testWidgets('ticker mute ends the one-time entrance', (tester) async {
    await tester.pumpWidget(_host());
    await tester.pump();
    await tester.pumpWidget(_host(tickerEnabled: false));
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
    await tester.pumpWidget(_host());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(NyxEntrance.splashKey), findsNothing);
  });
}

Widget _host({
  Future<void>? ready,
  bool disableAnimations = false,
  bool tickerEnabled = true,
  VoidCallback? onPressed,
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: TickerMode(
      enabled: tickerEnabled,
      child: NyxEntrance(
        ready: ready,
        backgroundColor: const Color(0xFF0C1628),
        background: const SizedBox.expand(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed ?? () {},
          child: const Center(child: Text('Home action')),
        ),
      ),
    ),
  ),
);

double _portraitScale(WidgetTester tester) {
  final oval = find
      .ancestor(of: find.byType(ClipOval), matching: find.byType(Transform))
      .first;
  return tester.widget<Transform>(oval).transform.storage[0];
}

double _scale(WidgetTester tester) => tester
    .widget<Transform>(
      find
          .byWidgetPredicate(
            (widget) => widget is Transform && widget.transform.storage[0] != 1,
          )
          .first,
    )
    .transform
    .storage[0];
