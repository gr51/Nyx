// 验证手动导入反馈的计数、互斥操作、自动消失、持续重试与窄屏大字布局。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_feedback.dart';

const _card = CharacterCard(
  id: 'feedback-synthetic-card',
  name: '合成反馈角色',
  description: '仅供反馈测试。',
  tags: [],
  openingMessage: '合成问候。',
  format: CharacterCardFormat.v3,
);

void main() {
  final cases = [
    (
      name: '新增角色',
      result: SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: 1,
        skippedCount: 0,
        character: (card: _card, added: true),
      ),
      text: '角色卡已导入',
      retry: false,
    ),
    (
      name: '重复角色',
      result: SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: 0,
        skippedCount: 1,
        character: (card: _card, added: false),
      ),
      text: '角色卡已在角色库中',
      retry: false,
    ),
    (
      name: '新增资源计数',
      result: SmartImportResult(
        kind: SmartImportKind.worldbook,
        addedCount: 2,
        skippedCount: 0,
      ),
      text: '已导入 2 项',
      retry: false,
    ),
    (
      name: '混合资源包含跳过计数',
      result: SmartImportResult(
        kind: SmartImportKind.resourceBundle,
        addedCount: 3,
        skippedCount: 2,
      ),
      text: '已导入 3 项，跳过 2 项重复资源',
      retry: false,
    ),
    (
      name: '资源全部重复',
      result: SmartImportResult(
        kind: SmartImportKind.regex,
        addedCount: 0,
        skippedCount: 3,
      ),
      text: '所选资源已存在',
      retry: false,
    ),
    (
      name: '角色已保存但世界书丢失',
      result: SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: 1,
        skippedCount: 0,
        character: (card: _card, added: true),
        worldbookLost: true,
      ),
      text: '角色卡已导入，世界书未能完整导入',
      retry: true,
    ),
    (
      name: '重复角色但正则丢失',
      result: SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: 0,
        skippedCount: 1,
        character: (card: _card, added: false),
        regexLost: true,
      ),
      text: '角色卡已在角色库中，正则未能完整导入',
      retry: true,
    ),
    (
      name: '两类附带资源部分失败',
      result: SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: 1,
        skippedCount: 0,
        character: (card: _card, added: true),
        worldbookLost: true,
        regexLost: true,
      ),
      text: '角色卡已导入，世界书、正则未能完整导入',
      retry: true,
    ),
  ];

  for (final entry in cases) {
    testWidgets('${entry.name}显示反馈且只调用对应操作', (tester) async {
      var views = 0;
      var retries = 0;
      await _showFeedback(
        tester,
        result: entry.result,
        onView: () => views++,
        onRetry: () => retries++,
      );

      final snack = find.byType(SnackBar);
      expect(snack, findsOneWidget);
      expect(find.descendant(of: snack, matching: find.text(entry.text)), findsOneWidget);
      final feedback = tester.widget<SnackBar>(snack);
      expect(feedback.persist, entry.retry);
      expect(feedback.showCloseIcon, entry.retry);
      final duration = feedback.duration;
      expect(duration, greaterThan(Duration.zero));
      expect(duration, lessThanOrEqualTo(const Duration(seconds: 4)));
      final label = entry.retry ? '重新导入' : '查看';
      expect(find.widgetWithText(SnackBarAction, label), findsOneWidget);
      expect(find.text(entry.retry ? '查看' : '重新导入'), findsNothing);
      expect(views, 0);
      expect(retries, 0);

      await tester.tap(find.widgetWithText(SnackBarAction, label));
      await tester.pumpAndSettle();

      expect(views, entry.retry ? 0 : 1);
      expect(retries, entry.retry ? 1 : 0);
      expect(tester.takeException(), isNull);
    });
  }

  for (final partial in [false, true]) {
    testWidgets('320px 两倍字反馈及${partial ? '重新导入' : '查看'}可操作且无溢出', (tester) async {
      var views = 0;
      var retries = 0;
      await _showFeedback(
        tester,
        result: SmartImportResult(
          kind: SmartImportKind.resourceBundle,
          addedCount: 12,
          skippedCount: 34,
          worldbookLost: partial,
          regexLost: partial,
        ),
        onView: () => views++,
        onRetry: () => retries++,
        narrow: true,
      );

      expect(
        find.text('已导入 12 项，跳过 34 项重复资源${partial ? '，世界书、正则未能完整导入' : ''}'),
        findsOneWidget,
      );
      final feedback = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(feedback.persist, partial);
      expect(feedback.showCloseIcon, partial);
      final action = find.widgetWithText(SnackBarAction, partial ? '重新导入' : '查看');
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(action);
      await tester.pumpAndSettle();

      expect(views, partial ? 0 : 1);
      expect(retries, partial ? 1 : 0);
      expect(tester.takeException(), isNull);
    });
  }

  for (final narrow in [false, true]) {
    final viewport = narrow ? '320px 两倍字' : '常规尺寸';
    for (final added in [true, false]) {
      testWidgets('$viewport${added ? '成功' : '重复'}反馈到期自动消失且不调用操作', (tester) async {
        var views = 0;
        var retries = 0;
        await _showFeedback(
          tester,
          result: SmartImportResult(
            kind: SmartImportKind.resourceBundle,
            addedCount: added ? 12 : 0,
            skippedCount: added ? 34 : 46,
          ),
          onView: () => views++,
          onRetry: () => retries++,
          narrow: narrow,
        );

        final snack = find.byType(SnackBar);
        expect(snack, findsOneWidget);
        expect(find.text(added ? '已导入 12 项，跳过 34 项重复资源' : '所选资源已存在'), findsOneWidget);
        final feedback = tester.widget<SnackBar>(snack);
        expect(feedback.persist, isFalse);
        expect(feedback.showCloseIcon, isFalse);
        expect(find.widgetWithText(SnackBarAction, '查看').hitTestable(), findsOneWidget);
        expect(_closeAction(tester, snack), findsNothing);
        expect(tester.takeException(), isNull);

        // 按实际反馈时长推进虚拟时钟，再等待退出动画，不依赖任意长等待。
        await tester.pump(feedback.duration);
        await tester.pumpAndSettle();

        expect(snack, findsNothing);
        expect(views, 0);
        expect(retries, 0);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('$viewport部分失败超过反馈时长仍可重试，关闭不调用操作', (tester) async {
      var views = 0;
      var retries = 0;
      await _showFeedback(
        tester,
        result: SmartImportResult(
          kind: SmartImportKind.resourceBundle,
          addedCount: 12,
          skippedCount: 34,
          worldbookLost: true,
          regexLost: true,
        ),
        onView: () => views++,
        onRetry: () => retries++,
        narrow: narrow,
      );

      final snack = find.byType(SnackBar);
      final feedback = tester.widget<SnackBar>(snack);
      expect(feedback.persist, isTrue);
      expect(feedback.showCloseIcon, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pump(feedback.duration * 2);
      await tester.pumpAndSettle();

      expect(snack, findsOneWidget);
      expect(find.text('已导入 12 项，跳过 34 项重复资源，世界书、正则未能完整导入'), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '重新导入').hitTestable(), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '查看'), findsNothing);
      expect(views, 0);
      expect(retries, 0);
      final close = _closeAction(tester, snack);
      expect(close.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(close);
      await tester.pumpAndSettle();

      expect(snack, findsNothing);
      expect(views, 0);
      expect(retries, 0);
      expect(tester.takeException(), isNull);
    });
  }
}

Finder _closeAction(WidgetTester tester, Finder snack) => find.descendant(
  of: snack,
  matching: find.byTooltip(
    MaterialLocalizations.of(tester.element(snack)).closeButtonTooltip,
  ),
);

Future<void> _showFeedback(
  WidgetTester tester, {
  required SmartImportResult result,
  required VoidCallback onView,
  required VoidCallback onRetry,
  bool narrow = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = narrow ? const Size(320, 640) : const Size(400, 800);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
  await tester.pumpWidget(MaterialApp(
    theme: buildNyxTheme(NyxTheme.paperInk),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(narrow ? 2 : 1),
      ),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(builder: (context) => TextButton(
        onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
          smartImportFeedback(result: result, onView: onView, onRetry: onRetry),
        ),
        child: const Text('完成手动导入'),
      )),
    ),
  ));
  await tester.tap(find.text('完成手动导入'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}
