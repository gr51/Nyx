// 验证词条编辑页：触发方式、关键词校验、位置与深度、进阶设置、删除确认与离开确认。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/pages/worldbook_entry_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/item_edit.dart';

import '../../../../support/pushed_page.dart';

const _keys = Key('worldbook-entry-keys');
const _content = Key('worldbook-entry-content');
const _depth = Key('worldbook-entry-depth');
const _scanDepth = Key('worldbook-entry-scan-depth');
const _group = Key('worldbook-entry-group');
const _weight = Key('worldbook-entry-group-weight');

final _tea = WorldbookEntry(
  id: 'tea',
  name: '茶馆',
  keys: const ['茶馆', '老板'],
  content: '镇口的茶馆彻夜不关。',
);

Future<List<ItemEdit<WorldbookEntry>?>> _open(
  WidgetTester tester,
  WorldbookEntry entry, {
  bool isNew = false,
}) => openPushedPage<ItemEdit<WorldbookEntry>>(
  tester,
  (_) => WorldbookEntryEditorPage(entry: entry, isNew: isNew),
  height: 2400,
);

Future<void> _done(WidgetTester tester) => pressBarButton(tester, '完成');

WorldbookEntry _changed(List<ItemEdit<WorldbookEntry>?> results) =>
    (results.single! as ItemChanged<WorldbookEntry>).value;

void main() {
  testWidgets('a new entry needs a key and text before it is added', (
    tester,
  ) async {
    final results = await _open(tester, WorldbookEntry(id: 'new'), isNew: true);

    expect(find.text('添加词条'), findsOneWidget);
    // Not part of the worldbook yet, so there is nothing to delete.
    expect(find.byTooltip('删除'), findsNothing);
    await _done(tester);
    expect(find.text('请填写至少一个关键词'), findsOneWidget);
    expect(find.text('请填写正文'), findsOneWidget);
    expect(results, isEmpty);

    // One key per line; blank lines and repeats are dropped.
    await tester.enterText(find.byKey(_keys), ' 青禾 \n\n茶馆\n青禾');
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-secondary')),
      '夜里',
    );
    await chooseOption(tester, const Key('worldbook-entry-logic'), '全部出现');
    await tester.enterText(find.byKey(_content), '青禾常去茶馆。');
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-name')),
      ' 常客 ',
    );
    await _done(tester);

    final entry = _changed(results);
    expect(entry.id, 'new');
    expect(entry.name, '常客');
    expect(entry.keys, ['青禾', '茶馆']);
    expect(entry.secondaryKeys, ['夜里']);
    expect(entry.logic, WorldbookKeyLogic.andAll);
    expect(entry.content, '青禾常去茶馆。');
    expect((entry.constant, entry.enabled, entry.order), (false, true, 100));
  });

  testWidgets('keys beyond the limits are refused', (tester) async {
    final results = await _open(tester, _tea);

    await tester.enterText(
      find.byKey(_keys),
      [for (var index = 0; index < 65; index++) 'k$index'].join('\n'),
    );
    await _done(tester);
    expect(find.text('最多 64 个关键词'), findsOneWidget);

    await tester.enterText(find.byKey(_keys), 'x' * 257);
    await _done(tester);
    expect(find.textContaining('每个关键词最多 256 个字符'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('a constant entry has no keys to fill in', (tester) async {
    final results = await _open(tester, WorldbookEntry(id: 'new'), isNew: true);

    await tester.tap(find.text('常驻'));
    await tester.pumpAndSettle();
    expect(find.byKey(_keys), findsNothing);
    expect(find.byKey(const Key('worldbook-entry-logic')), findsNothing);
    await tester.enterText(find.byKey(_content), '这里一年四季都下雨。');
    await _done(tester);

    final entry = _changed(results);
    expect(entry.constant, isTrue);
    expect(entry.keys, isEmpty);

    // Back to keys, they are asked for again.
    await tester.tap(find.text(pushedPageOpener));
    await tester.pumpAndSettle();
    await tester.tap(find.text('常驻'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关键词'));
    await tester.pumpAndSettle();
    expect(find.byKey(_keys), findsOneWidget);
  });

  testWidgets('placing an entry in the conversation asks for depth and role', (
    tester,
  ) async {
    final results = await _open(tester, _tea);

    expect(find.text('编辑词条'), findsOneWidget);
    expect(find.byKey(_depth), findsNothing);
    expect(find.text('发送身份'), findsNothing);
    await chooseOption(tester, const Key('worldbook-entry-position'), '插入对话');
    expect(find.text('发送身份'), findsOneWidget);

    await tester.enterText(find.byKey(_depth), '');
    await _done(tester);
    expect(find.text('填写 0 到 999 的整数'), findsOneWidget);
    await tester.enterText(find.byKey(_depth), '2');
    await tester.tap(find.text('用户'));
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-order')),
      '40',
    );
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-probability')),
      '101',
    );
    await _done(tester);
    expect(find.text('填写 0 到 100 的整数'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('worldbook-entry-probability')),
      '60',
    );
    await _done(tester);

    final entry = _changed(results);
    expect(
      (entry.position, entry.depth, entry.role),
      (WorldbookPosition.atDepth, 2, PromptRole.user),
    );
    expect((entry.order, entry.probability), (40, 60));
    // What was not touched is left as it was.
    expect(entry.keys, _tea.keys);
    expect((entry.name, entry.content), (_tea.name, _tea.content));
  });

  testWidgets('advanced settings stay folded until asked for', (tester) async {
    final results = await _open(tester, _tea);

    expect(find.byKey(_scanDepth), findsNothing);
    await tester.tap(find.byKey(const Key('worldbook-entry-advanced')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(_scanDepth), '3');
    await chooseOption(tester, const Key('worldbook-entry-case'), '开启');
    await chooseOption(tester, const Key('worldbook-entry-whole-words'), '关闭');
    await tester.tap(find.text('不触发其他词条'));
    await tester.tap(find.text('不受长度预算限制'));
    await tester.pumpAndSettle();

    // A group brings its weight and precedence along.
    expect(find.byKey(_weight), findsNothing);
    await tester.enterText(find.byKey(_group), ' 天气 ');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_weight), '0');
    await _done(tester);
    expect(find.text('填写 1 到 10000 的整数'), findsOneWidget);
    await tester.enterText(find.byKey(_weight), '250');
    await tester.ensureVisible(find.byKey(const Key('worldbook-entry-group-override')));
    await tester.tap(find.byKey(const Key('worldbook-entry-group-override')));
    await _done(tester);

    final entry = _changed(results);
    expect(
      (entry.scanDepth, entry.caseSensitive, entry.matchWholeWords),
      (3, true, false),
    );
    expect(
      (
        entry.excludeRecursion,
        entry.preventRecursion,
        entry.delayUntilRecursion,
        entry.ignoreBudget,
      ),
      (false, true, false, true),
    );
    expect(
      (entry.group, entry.groupWeight, entry.groupOverride),
      ('天气', 250, true),
    );
  });

  testWidgets('an entry that uses advanced settings opens with them shown', (
    tester,
  ) async {
    final results = await _open(
      tester,
      _tea.copyWith(scanDepth: () => 5, caseSensitive: () => true),
    );

    expect(find.byKey(_scanDepth), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    // Emptied, the entry follows the default again.
    await tester.enterText(find.byKey(_scanDepth), '');
    await chooseOption(tester, const Key('worldbook-entry-case'), '跟随默认');
    await _done(tester);

    final entry = _changed(results);
    expect((entry.scanDepth, entry.caseSensitive), (null, null));
  });

  testWidgets('an entry is removed after confirming', (tester) async {
    final results = await _open(tester, _tea);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除“茶馆”？'), findsOneWidget);
    expect(find.text('保存世界书后生效。'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(results.single, isA<ItemRemoved<WorldbookEntry>>());
  });

  testWidgets('going back asks only when something changed', (tester) async {
    final results = await _open(tester, _tea);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);

    await tester.tap(find.text(pushedPageOpener));
    await tester.pumpAndSettle();
    await tester.tap(find.text('常驻'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();

    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    // Leaving hands nothing back, so the worldbook keeps the entry as it was.
    expect(results, [null, null]);
  });
}
