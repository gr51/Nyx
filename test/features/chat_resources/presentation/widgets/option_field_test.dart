// 验证共用下拉字段动态删除空值占位时，索引碰撞不会使显示与实际选择错位。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/option_field.dart';

import '../../../../support/pushed_page.dart';

const _fieldKey = Key('dynamic-option-field');

Finder _fieldText(String text) => find.descendant(
  of: find.byKey(_fieldKey),
  matching: find.text(text),
);

Future<void> _choose(WidgetTester tester, String label) async {
  final field = find.byKey(_fieldKey);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  final option = find.descendant(
    of: find.byType(DropdownMenuItem<int>),
    matching: find.text(label),
  ).hitTestable();
  expect(option, findsOneWidget);
  await tester.tap(option);
  await tester.pumpAndSettle();
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('removing a null placeholder preserves the chosen value at index zero', (
    tester,
  ) async {
    String? selected;
    final changes = <String?>[];
    final results = await openPushedPage<String>(
      tester,
      (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(2),
        ),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('位置'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(selected),
                child: const Text('完成'),
              ),
            ],
          ),
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: OptionField<String?>(
                key: _fieldKey,
                label: '位置',
                value: selected,
                options: [
                  if (selected == null) (null, '外部位置'),
                  ('before', '之前'),
                  ('after', '之后'),
                ],
                onChanged: (value) {
                  changes.add(value);
                  setState(() => selected = value);
                },
              ),
            ),
          ),
        ),
      ),
      height: 640,
    );
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();

    final dropdown = find.descendant(
      of: find.byKey(_fieldKey),
      matching: find.byType(DropdownButtonFormField<int>),
    );
    expect(tester.state<FormFieldState<int>>(dropdown).value, 0);
    expect(_fieldText('外部位置').hitTestable(), findsOneWidget);
    expect(changes, isEmpty);
    expect(tester.takeException(), isNull);

    // 旧占位在索引 0，点击前的“之前”在索引 1；重建后“之前”移到索引 0。
    await _choose(tester, '之前');
    expect(selected, 'before');
    expect(changes, ['before']);
    expect(tester.state<FormFieldState<int>>(dropdown).value, 0);
    final button = find.descendant(
      of: dropdown,
      matching: find.byType(DropdownButton<int>),
    );
    expect(tester.widget<DropdownButton<int>>(button).items, hasLength(2));
    expect(_fieldText('之前').hitTestable(), findsOneWidget);
    expect(_fieldText('之后').hitTestable(), findsNothing);
    expect(_fieldText('外部位置'), findsNothing);
    expect(tester.takeException(), isNull);

    await _choose(tester, '之后');
    expect(selected, 'after');
    expect(tester.state<FormFieldState<int>>(dropdown).value, 1);
    expect(_fieldText('之后').hitTestable(), findsOneWidget);
    expect(_fieldText('之前').hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);

    await _choose(tester, '之前');
    expect(selected, 'before');
    expect(changes, ['before', 'after', 'before']);
    expect(tester.state<FormFieldState<int>>(dropdown).value, 0);
    expect(_fieldText('之前').hitTestable(), findsOneWidget);
    expect(_fieldText('之后').hitTestable(), findsNothing);
    await pressBarButton(tester, '完成');
    expect(results, ['before']);
    expect(tester.takeException(), isNull);
  });
}
