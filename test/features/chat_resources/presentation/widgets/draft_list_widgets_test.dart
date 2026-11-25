// 验证草稿列表的共用部件：条目行的手柄与开关、可为空的下拉选项，以及条目修改结果的应用。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/editable_item_tile.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/item_edit.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/option_field.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverReorderableList(
            itemCount: 1,
            onReorderItem: (_, _) {},
            itemBuilder: (_, _) =>
                KeyedSubtree(key: const Key('row'), child: child),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('a tile opens on tap and reports its switch', (tester) async {
    var taps = 0;
    final toggles = <bool>[];
    await _pump(
      tester,
      EditableItemTile(
        title: '主提示',
        summary: '以系统身份',
        index: 0,
        onTap: () => taps++,
        onToggle: toggles.add,
      ),
    );

    expect(find.text('以系统身份'), findsOneWidget);
    expect(find.byTooltip('拖动排序'), findsOneWidget);
    expect(find.bySemanticsLabel('启用主提示'), findsOneWidget);
    await tester.tap(find.text('主提示'));
    await tester.tap(find.byType(Switch));
    expect(taps, 1);
    expect(toggles, [false]);
  });

  testWidgets('without an index or a toggle a tile shows neither', (
    tester,
  ) async {
    await _pump(tester, EditableItemTile(title: '对话记录', onTap: () {}));

    expect(find.byTooltip('拖动排序'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    // No summary, no second line.
    expect(tester.widget<ListTile>(find.byType(ListTile)).subtitle, isNull);
  });

  testWidgets('an option field can choose a value that is null', (
    tester,
  ) async {
    bool? value = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => OptionField<bool?>(
              label: '全词匹配',
              value: value,
              options: const [(null, '跟随默认'), (true, '开启'), (false, '关闭')],
              onChanged: (chosen) => setState(() => value = chosen),
            ),
          ),
        ),
      ),
    );

    expect(find.text('开启'), findsOneWidget);
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随默认').last);
    await tester.pumpAndSettle();
    expect(value, isNull);
    expect(find.text('跟随默认'), findsOneWidget);

    await tester.tap(find.text('跟随默认'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();
    expect(value, isFalse);
  });

  test('an item edit replaces or removes the item it was made for', () {
    final items = ['a', 'b', 'c'];
    applyItemEdit(items, 1, const ItemChanged('B'));
    expect(items, ['a', 'B', 'c']);
    applyItemEdit(items, 0, const ItemRemoved<String>());
    expect(items, ['B', 'c']);
  });
}
