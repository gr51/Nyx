// 验证长期记忆与上下文预算仅在页面内预览，并适配窄屏布局。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';

final class _DarkSessionMemoryRepo implements SessionMemoryRepository {
  @override
  Future<MemorySettings> loadSettings() async => const MemorySettings();

  @override
  Future<void> saveSettings(MemorySettings settings) async {}

  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async => [
    MemoryEntry(
      id: 'entry-1',
      content: '在深空站台与观察者约定下次汇合的时间和暗号，记录完整细节以免遗忘。',
      createdAt: DateTime.utc(2026, 12, 1),
    ),
  ];

  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries) async {}

  @override
  Future<SessionMemory> loadSessionMemory(String sessionId) async => (
    entries: await loadEntries(sessionId),
    injectionSettings: null,
  );

  @override
  Future<void> saveSessionInjectionSettings(
    String sessionId,
    MemoryInjectionSettings? settings,
  ) async {}
}

void main() {
  testWidgets('memory page shows a local-only LTM and context preview', (
    tester,
  ) async {
    await _pumpPage(tester);

    expect(find.text('长期记忆'), findsOneWidget);
    expect(find.text('启用长期记忆 (LTM)'), findsOneWidget);
    expect(find.text('短期上下文窗口'), findsOneWidget);
    expect(find.text('8,192 tok'), findsOneWidget);
    expect(find.textContaining('不启动记忆管道'), findsOneWidget);
    expect(find.textContaining('不保存'), findsOneWidget);
    expect(find.textContaining('记忆浏览'), findsNothing);
  });

  testWidgets('preview controls change only this page', (tester) async {
    await _pumpPage(tester);

    var switches = find.byType(Switch);
    expect(switches, findsOneWidget);
    expect(tester.widget<Switch>(switches).value, isFalse);
    await tester.tap(switches);
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    final slider = find.byType(Slider);
    expect(slider, findsOneWidget);
    await tester.tapAt(tester.getCenter(slider) + const Offset(40, 0));
    await tester.pump();
    expect(tester.widget<Slider>(slider).value, greaterThan(8192));
    expect(find.textContaining(' tok'), findsWidgets);
  });

  testWidgets('memory preview fits a 320dp viewport', (tester) async {
    await _pumpPage(tester);

    final switcher = find.byType(Switch);
    final slider = find.byType(Slider);
    expect(tester.getRect(switcher).right, lessThanOrEqualTo(320));
    expect(tester.getRect(slider).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('persisted session entries fit 320dp dark theme and validate empty input', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.darkStar),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: MemorySettingsPage(
          repository: _DarkSessionMemoryRepo(),
          sessionId: 'session-dark',
          sessionTitle: '非常长的会话标题测试窄屏显示',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final entryText = find.textContaining('在深空站台与观察者约定');
    expect(entryText, findsOneWidget);
    // Entry text should span close to the full card width instead of being squeezed.
    expect(tester.getRect(entryText).width, greaterThan(200));

    final pinBtn = find.byKey(const Key('memory-entry-pin-entry-1'));
    expect(tester.getSize(pinBtn).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(pinBtn).height, greaterThanOrEqualTo(44));

    await tester.tap(find.byKey(const Key('memory-entry-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memory-entry-save')));
    await tester.pumpAndSettle();
    expect(find.text('请填写记忆内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(WidgetTester tester) async {
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.view.physicalSize = const Size(640, 1600);
  tester.view.devicePixelRatio = 2;
  await tester.pumpWidget(const MaterialApp(home: MemorySettingsPage()));
  await tester.pump();
}
