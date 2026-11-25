// 验证草稿页骨架：保存中禁用与防重入、失败原因留在页面、成功后离开，以及有修改时的离开确认。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';

import '../../support/pushed_page.dart';

class _Page extends StatefulWidget {
  const _Page({required this.store});

  final Future<String?> Function(String text) store;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with DraftSave {
  final _text = TextEditingController(text: '原文');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DraftPageScaffold(
    title: '草稿',
    changes: _text,
    hasChanges: () => _text.text != '原文',
    busy: saving,
    error: saveError,
    onSave: () => _text.text.isEmpty
        ? failSave('不能为空。')
        : save(() => widget.store(_text.text)),
    actions: [
      IconButton(tooltip: '更多', onPressed: () {}, icon: const Icon(Icons.add)),
    ],
    body: TextField(controller: _text),
  );
}

void main() {
  testWidgets('one save runs at a time and a success leaves the page', (
    tester,
  ) async {
    final stored = <String>[];
    final gate = Completer<String?>();
    await openPushedPage<void>(
      tester,
      (_) => _Page(
        store: (text) {
          stored.add(text);
          return gate.future;
        },
      ),
    );

    expect(find.byTooltip('更多'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '改过');
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pump();

    final button = find.widgetWithText(TextButton, '保存');
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    // Nothing can be changed or left while the save is under way.
    await tester.tap(find.byType(TextField), warnIfMissed: false);
    await tester.pageBack();
    await tester.pump();
    expect(find.byType(_Page), findsOneWidget);
    expect(find.text('放弃未保存的修改？'), findsNothing);

    gate.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsNothing);
    expect(stored, ['改过']);
  });

  testWidgets('a failure stays above the draft until the next attempt', (
    tester,
  ) async {
    String? failure = '写入失败。';
    await openPushedPage<void>(
      tester,
      (_) => _Page(store: (_) async => failure),
    );

    await tester.enterText(find.byType(TextField), '');
    await pressBarButton(tester, '保存');
    expect(find.text('不能为空。'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '改过');
    await pressBarButton(tester, '保存');
    expect(find.text('不能为空。'), findsNothing);
    expect(find.text('写入失败。'), findsOneWidget);
    expect(find.text('改过'), findsOneWidget);

    failure = null;
    await pressBarButton(tester, '保存');
    expect(find.byType(_Page), findsNothing);
  });

  testWidgets('leaving asks only while the draft differs', (tester) async {
    await openPushedPage<void>(tester, (_) => _Page(store: (_) async => null));

    await tester.enterText(find.byType(TextField), '改过');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsOneWidget);

    await tester.enterText(find.byType(TextField), '原文');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsNothing);
  });
}
