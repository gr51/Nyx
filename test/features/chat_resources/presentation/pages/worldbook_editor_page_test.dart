// 验证世界书编辑页：名称校验、词条的增删改与开关、搜索、长度上限、保存失败与放弃确认。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';
import 'package:nyx/features/chat_resources/presentation/pages/worldbook_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/worldbook_entry_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/editable_item_tile.dart';

import '../../../../support/pushed_page.dart';

const _name = Key('worldbook-name');
const _search = Key('worldbook-search');

final _tea = WorldbookEntry(
  id: 'tea',
  name: '茶馆',
  keys: const ['茶馆'],
  content: '镇口的茶馆彻夜不关。',
);
final _rain = WorldbookEntry(id: 'rain', content: '这里一年四季都下雨。', constant: true);

Worldbook _book(List<WorldbookEntry> entries) =>
    Worldbook(id: 'town', name: '小镇', revision: 3, entries: entries);

Future<List<Worldbook>> _open(
  WidgetTester tester, {
  Worldbook? worldbook,
  String? failure,
}) async {
  final saved = <Worldbook>[];
  await openPushedPage<void>(
    tester,
    (_) => WorldbookEditorPage(
      worldbook: worldbook,
      onSave: (value) async {
        saved.add(value);
        return failure;
      },
    ),
  );
  return saved;
}

Future<void> _save(WidgetTester tester) => pressBarButton(tester, '保存');
Future<void> _done(WidgetTester tester) => pressBarButton(tester, '完成');

Finder _switchOf(String title) => find.descendant(
  of: find.widgetWithText(EditableItemTile, title),
  matching: find.byType(Switch),
);

void main() {
  testWidgets('a new worldbook is named and filled entry by entry', (
    tester,
  ) async {
    final saved = await _open(tester);

    expect(find.text('新建世界书'), findsOneWidget);
    expect(find.text('还没有词条'), findsOneWidget);
    expect(find.byKey(_search), findsNothing);
    await _save(tester);
    expect(find.text('请填写名称'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.enterText(find.byKey(_name), ' 小镇 ');
    await tester.tap(find.widgetWithText(TextButton, '添加'));
    await tester.pumpAndSettle();
    expect(find.text('添加词条'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-keys')),
      '青禾\n茶馆',
    );
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-content')),
      '青禾常去茶馆。',
    );
    await _done(tester);

    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(find.text('还没有词条'), findsNothing);
    // Without a name of its own an entry goes by its keys.
    expect(find.text('青禾、茶馆'), findsOneWidget);
    expect(find.text('角色设定之前 · 次序 100'), findsOneWidget);
    await _save(tester);

    expect(find.byType(WorldbookEditorPage), findsNothing);
    final book = saved.single;
    expect((book.name, book.revision), ('小镇', 0));
    expect(ResourceCatalogLimits.validId(book.id), isTrue);
    final entry = book.entries.single;
    expect(entry.keys, ['青禾', '茶馆']);
    expect(entry.content, '青禾常去茶馆。');
    expect(ResourceCatalogLimits.validId(entry.id), isTrue);
    expect(checkWorldbook(book), isNull);
  });

  testWidgets('leaving a new entry without finishing adds none', (
    tester,
  ) async {
    await _open(tester, worldbook: _book([_tea]));

    await tester.tap(find.widgetWithText(TextButton, '添加'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(find.byType(EditableItemTile), findsOneWidget);
  });

  testWidgets('entries are edited, switched off and removed in the draft', (
    tester,
  ) async {
    final saved = await _open(tester, worldbook: _book([_tea, _rain]));

    expect(find.text('编辑世界书'), findsOneWidget);
    expect(find.text('茶馆 · 角色设定之前 · 次序 100'), findsOneWidget);
    // Unnamed and without keys, an entry goes by how its text begins.
    expect(find.text('这里一年四季都下雨。'), findsOneWidget);
    expect(find.text('常驻 · 角色设定之前 · 次序 100'), findsOneWidget);

    await tester.tap(find.text('茶馆'));
    await tester.pumpAndSettle();
    expect(find.text('编辑词条'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-content')),
      '茶馆换了老板。',
    );
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-probability')),
      '50',
    );
    await _done(tester);
    expect(find.text('茶馆 · 角色设定之前 · 次序 100 · 概率 50%'), findsOneWidget);

    await tester.tap(_switchOf('这里一年四季都下雨。'));
    await tester.pump();
    await _save(tester);

    final entries = saved.single.entries;
    expect(entries.map((entry) => entry.id), ['tea', 'rain']);
    expect((entries[0].content, entries[0].probability), ('茶馆换了老板。', 50));
    expect(entries[1], _rain.copyWith(enabled: false));
    expect((saved.single.id, saved.single.revision), ('town', 3));
  });

  testWidgets('an entry deleted on its page leaves the list', (tester) async {
    final saved = await _open(tester, worldbook: _book([_tea, _rain]));

    await tester.tap(find.text('茶馆'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(find.text('茶馆'), findsNothing);
    await _save(tester);
    expect(saved.single.entries, [_rain]);
  });

  testWidgets('a long list can be searched by name, key or text', (
    tester,
  ) async {
    final few = [
      for (var index = 1; index < WorldbookEditorPage.searchFrom; index++)
        WorldbookEntry(id: 'e$index', name: '词条$index', content: '正文 $index'),
    ];
    await _open(tester, worldbook: _book(few));
    expect(find.byKey(_search), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    final saved = await _open(
      tester,
      worldbook: _book([
        ...few,
        WorldbookEntry(
          id: 'inn',
          name: '客栈',
          keys: const ['Inn'],
          secondaryKeys: const ['夜里'],
          content: '掌柜姓周。',
        ),
      ]),
    );
    expect(find.byType(EditableItemTile), findsNWidgets(8));

    for (final query in ['客栈', 'inn', '夜里', '姓周']) {
      await tester.enterText(find.byKey(_search), query);
      await tester.pumpAndSettle();
      expect(find.byType(EditableItemTile), findsOneWidget, reason: query);
      expect(
        find.widgetWithText(EditableItemTile, '客栈'),
        findsOneWidget,
        reason: query,
      );
    }
    await tester.enterText(find.byKey(_search), '正文 3');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(EditableItemTile, '词条3'), findsOneWidget);

    // A switch in the filtered list changes the entry it is shown for.
    await tester.tap(_switchOf('词条3'));
    await tester.pump();
    await tester.enterText(find.byKey(_search), '没有这个词');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的词条'), findsOneWidget);
    await tester.enterText(find.byKey(_search), '');
    await tester.pumpAndSettle();
    expect(find.byType(EditableItemTile), findsNWidgets(8));

    await _save(tester);
    expect(
      saved.single.entries.where((entry) => !entry.enabled).map((e) => e.id),
      ['e3'],
    );
  });

  testWidgets('text beyond the limit of a worldbook is not stored', (
    tester,
  ) async {
    final full = 'x' * ResourceCatalogLimits.entryContent;
    final count =
        ResourceCatalogLimits.worldbookContent ~/
        ResourceCatalogLimits.entryContent;
    final saved = await _open(
      tester,
      worldbook: _book([
        for (var index = 0; index <= count; index++)
          WorldbookEntry(id: 'e$index', name: '词条$index', content: full),
      ]),
    );

    await tester.enterText(find.byKey(_name), '大部头');
    await _save(tester);

    expect(saved, isEmpty);
    expect(find.text('词条正文总长度超出限制。'), findsOneWidget);
    expect(find.byType(WorldbookEditorPage), findsOneWidget);
  });

  testWidgets('a failed save keeps the draft next to its reason', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      worldbook: _book([_tea]),
      failure: '资源已变更，请保留草稿并重新打开。',
    );

    await tester.enterText(find.byKey(_name), '新名字');
    await tester.tap(_switchOf('茶馆'));
    await tester.pump();
    await _save(tester);

    expect(saved.single.name, '新名字');
    expect(find.byType(WorldbookEditorPage), findsOneWidget);
    expect(find.text('资源已变更，请保留草稿并重新打开。'), findsOneWidget);
    expect(find.text('新名字'), findsOneWidget);
    expect(tester.widget<Switch>(_switchOf('茶馆')).value, isFalse);
  });

  testWidgets('going back asks only when something changed', (tester) async {
    final saved = await _open(tester, worldbook: _book([_tea]));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEditorPage), findsNothing);

    await tester.tap(find.text(pushedPageOpener));
    await tester.pumpAndSettle();
    // A change to the entries counts like one to the name.
    await tester.tap(_switchOf('茶馆'));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEditorPage), findsOneWidget);

    // Switched back, the draft is what was opened and leaving is free again.
    await tester.tap(_switchOf('茶馆'));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEditorPage), findsNothing);
    expect(saved, isEmpty);
  });
}
