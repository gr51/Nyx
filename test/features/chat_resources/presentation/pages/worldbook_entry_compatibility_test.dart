// 验证真实词条编辑页的兼容提示、位置与概率选择、原文保留及窄屏大字交互。
import 'dart:convert';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/form_scroll.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/pages/worldbook_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/worldbook_entry_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/editable_item_tile.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/item_edit.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/worldbook_compatibility_notice.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/worldbook_labels.dart';

import '../../../../support/pushed_page.dart';

const _position = Key('worldbook-entry-position');
const _content = Key('worldbook-entry-content');
const _useProbability = Key('worldbook-entry-use-probability');
const _probability = Key('worldbook-entry-probability');
const _noticeTitle = '此词条暂不参与生成';

// 所有原文均为测试自造，包含未知字段、显式 null 和非对象条目槽。
Worldbook _importedBook({
  Object position = 2,
  Map<String, Object?> extra = const {},
}) => importStWorldbook(
  utf8.encode(jsonEncode({
    'name': '合成世界书',
    'extensions': {'wrapperUnknown': null},
    'entries': {
      'synthetic-slot': {
        'comment': '合成词条',
        'key': ['合成关键词'],
        'content': '合成原文。',
        'constant': true,
        'position': position,
        'probability': 35,
        'useProbability': false,
        'extensions': {
          'unknown': [null, {'future': true}],
        },
        ...extra,
      },
      'nonObjectSlot': null,
    },
  })),
  name: 'synthetic.json',
  id: 'synthetic-book',
  newId: () => 'synthetic-entry',
);

Finder _inEditor(Finder matching) => find.descendant(
  of: find.byType(WorldbookEntryEditorPage),
  matching: matching,
);

Finder _noticeText(String text) => find.descendant(
  of: _inEditor(find.byType(WorldbookCompatibilityNotice)),
  matching: find.text(text),
);

Finder _positionText(String text) => find.descendant(
  of: _inEditor(find.byKey(_position)),
  matching: find.text(text),
);

Future<List<ItemEdit<WorldbookEntry>?>> _openEntry(
  WidgetTester tester,
  WorldbookEntry entry, {
  double height = 2400,
  double textScale = 1,
}) => openPushedPage<ItemEdit<WorldbookEntry>>(
  tester,
  (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(textScale),
    ),
    child: WorldbookEntryEditorPage(entry: entry),
  ),
  height: height,
);

Future<void> _chooseBeforeCharacter(WidgetTester tester) async {
  final field = _inEditor(find.byKey(_position));
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  final option = find.descendant(
    of: find.byType(DropdownMenuItem<int>),
    matching: find.text('角色设定之前'),
  ).hitTestable();
  expect(option, findsOneWidget);
  await tester.tap(option);
  await tester.pumpAndSettle();
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
}

Finder _probabilityInput() => find.descendant(
  of: _inEditor(find.byKey(_probability)),
  matching: find.byType(TextFormField),
);

Future<void> _toggleProbability(WidgetTester tester) async {
  final tile = _inEditor(find.byKey(_useProbability));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  final toggle = find.descendant(of: tile, matching: find.byType(Switch));
  expect(toggle.hitTestable(), findsOneWidget);
  await tester.tap(toggle);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _revealProbabilityInput(WidgetTester tester) async {
  final input = _probabilityInput();
  await tester.ensureVisible(input);
  await tester.pumpAndSettle();
  expect(input.hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<List<ItemEdit<WorldbookEntry>?>> _openCompactEntry(
  WidgetTester tester,
  WorldbookEntry entry,
) async {
  final results = await _openEntry(tester, entry, height: 640, textScale: 2);
  tester.view.physicalSize = const Size(320, 640);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return results;
}

WorldbookEntry _changed(List<ItemEdit<WorldbookEntry>?> results) =>
    (results.single! as ItemChanged<WorldbookEntry>).value;

void main() {
  const positions = [
    (2, WorldbookExternalPosition.beforeAuthorNote, '作者注释之前', null, 5),
    (3, WorldbookExternalPosition.afterAuthorNote, '作者注释之后', null, 6),
    (7, WorldbookExternalPosition.outlet, 'Outlet 插槽', 'Outlet 插槽名称为空或无效', 7),
    (
      'future_custom_position',
      WorldbookExternalPosition.unknown,
      '未识别的位置',
      '未识别的位置',
      8,
    ),
  ];

  for (final (position, external, label, reason, optionIndex) in positions) {
    testWidgets('$label survives editing only content in a real book draft', (
      tester,
    ) async {
      final book = _importedBook(position: position);
      final original = book.entries.single;
      final saved = <Worldbook>[];
      await openPushedPage<void>(
        tester,
        (_) => WorldbookEditorPage(
          worldbook: book,
          onSave: (value) async {
            saved.add(value);
            return null;
          },
        ),
        height: 2400,
      );
      final tile = find.descendant(
        of: find.byType(WorldbookEditorPage),
        matching: find.widgetWithText(EditableItemTile, '合成词条'),
      );
      await tester.tap(find.descendant(of: tile, matching: find.text('合成词条')));
      await tester.pumpAndSettle();

      expect(original.compatibility.position, external);
      expect(
        tester.widget<SwitchListTile>(_inEditor(find.byKey(_useProbability))).value,
        isFalse,
      );
      expect(_inEditor(find.byKey(_probability)), findsNothing);
      if (reason != null) {
        expect(_noticeText(_noticeTitle), findsOneWidget);
        expect(_noticeText('尚不支持：$reason。'), findsOneWidget);
      } else {
        expect(_noticeText(_noticeTitle), findsNothing);
      }
      final field = _inEditor(find.byKey(_position));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      final dropdownLabel = external == WorldbookExternalPosition.unknown
          ? '$label（暂不支持）'
          : label;
      expect(_positionText(dropdownLabel).hitTestable(), findsOneWidget);
      expect(_positionText('角色设定之前').hitTestable(), findsNothing);
      final dropdown = find.descendant(
        of: field,
        matching: find.byType(DropdownButtonFormField<int>),
      );
      expect(tester.state<FormFieldState<int>>(dropdown).value, optionIndex);

      final content = _inEditor(find.byKey(_content));
      await tester.ensureVisible(content);
      await tester.pumpAndSettle();
      await tester.enterText(content, '只修改正文后的合成内容。');
      await tester.pumpAndSettle();
      if (reason != null) {
        expect(_noticeText('尚不支持：$reason。'), findsOneWidget);
      }
      await pressBarButton(tester, '完成');
      expect(find.byType(WorldbookEntryEditorPage), findsNothing);
      expect(saved, isEmpty);
      await pressBarButton(tester, '保存');

      expect(saved, hasLength(1));
      final edited = saved.single;
      expect(edited, book.copyWith(entries: [
        original.copyWith(content: '只修改正文后的合成内容。'),
      ]));
      expect(edited.source, same(book.source));
      expect(edited.source!.document, book.source!.document);
      expect(edited.entries.single.compatibility, same(original.compatibility));
      expect(edited.entries.single.compatibility.document,
          original.compatibility.document);
      expect(edited.entries.single.compatibility.sourceKey, 'synthetic-slot');
      expect(edited.entries.single.enabled, isTrue);
      expect(edited.entries.single.runtimeSupported, reason == null);
    });
  }

  testWidgets('finishing an imported entry with probability off preserves the book source', (
    tester,
  ) async {
    final book = _importedBook(position: 0);
    final saved = <Worldbook>[];
    await openPushedPage<void>(
      tester,
      (_) => WorldbookEditorPage(
        worldbook: book,
        onSave: (value) async {
          saved.add(value);
          return null;
        },
      ),
      height: 2400,
    );
    final tile = find.descendant(
      of: find.byType(WorldbookEditorPage),
      matching: find.widgetWithText(EditableItemTile, '合成词条'),
    );
    await tester.tap(find.descendant(of: tile, matching: find.text('合成词条')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(_inEditor(find.byKey(_useProbability))).value,
      isFalse,
    );
    expect(_inEditor(find.byKey(_probability)), findsNothing);
    expect(_noticeText(_noticeTitle), findsNothing);
    await pressBarButton(tester, '完成');
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(saved, isEmpty);
    await pressBarButton(tester, '保存');

    expect(saved, [book]);
    expect(saved.single.source, same(book.source));
    expect(saved.single.source!.document, book.source!.document);
    expect(saved.single.entries.single.compatibility, same(book.entries.single.compatibility));
    expect(saved.single.entries.single.probability, 35);
    expect(saved.single.entries.single.compatibility.useProbability, isFalse);
  });

  for (final unsupported in [false, true]) {
    testWidgets('probability edits preserve values and compatibility at 320px 2x; unsupported=$unsupported', (
      tester,
    ) async {
      final original = _importedBook(
        position: unsupported ? 7 : 0,
        extra: {'vectorized': unsupported},
      ).entries.single;
      final unchangedResults = await _openCompactEntry(tester, original);
      final probabilityToggle = _inEditor(find.byKey(_useProbability));
      await tester.ensureVisible(probabilityToggle);
      await tester.pumpAndSettle();
      expect(probabilityToggle.hitTestable(), findsOneWidget);
      expect(tester.widget<SwitchListTile>(probabilityToggle).value, isFalse);
      expect(_inEditor(find.byKey(_probability)), findsNothing);
      expect(worldbookEntrySummary(original), isNot(contains('概率')));
      await pressBarButton(tester, '完成');
      expect(_changed(unchangedResults), original);
      expect(_changed(unchangedResults).compatibility, same(original.compatibility));

      final enabledResults = await _openCompactEntry(tester, original);
      await _toggleProbability(tester);
      expect(tester.widget<SwitchListTile>(probabilityToggle).value, isTrue);
      await _revealProbabilityInput(tester);
      expect(tester.widget<TextFormField>(_probabilityInput()).controller!.text, '35');
      await tester.enterText(_probabilityInput(), '60');
      await tester.pumpAndSettle();

      // 隐藏后再显示仍使用同一个真实草稿里的数值，而不是重新读取导入值。
      await _toggleProbability(tester);
      expect(tester.widget<SwitchListTile>(probabilityToggle).value, isFalse);
      expect(_inEditor(find.byKey(_probability)), findsNothing);
      await _toggleProbability(tester);
      expect(tester.widget<SwitchListTile>(probabilityToggle).value, isTrue);
      await _revealProbabilityInput(tester);
      expect(tester.widget<TextFormField>(_probabilityInput()).controller!.text, '60');
      if (unsupported) {
        expect(_noticeText('尚不支持：Outlet 插槽名称为空或无效、向量匹配。'), findsOneWidget);
      } else {
        expect(_noticeText(_noticeTitle), findsNothing);
      }
      await pressBarButton(tester, '完成');

      final enabled = _changed(enabledResults);
      expect(enabled, original.copyWith(
        probability: 60,
        compatibility: original.compatibility.copyWith(useProbability: true),
      ));
      expect(enabled.compatibility.useProbability, isTrue);
      expect(enabled.probability, 60);
      expect(enabled.compatibility.document, original.compatibility.document);
      expect(enabled.compatibility.sourceKey, original.compatibility.sourceKey);
      expect(enabled.compatibility.position, original.compatibility.position);
      expect(enabled.compatibility.unsupportedStrategies,
          original.compatibility.unsupportedStrategies);
      expect(enabled.runtimeSupported, !unsupported);
      expect(worldbookEntrySummary(enabled), contains('概率 60%'));

      final disabledResults = await _openCompactEntry(tester, enabled);
      await _revealProbabilityInput(tester);
      expect(tester.widget<TextFormField>(_probabilityInput()).controller!.text, '60');
      await _toggleProbability(tester);
      expect(tester.widget<SwitchListTile>(probabilityToggle).value, isFalse);
      expect(_inEditor(find.byKey(_probability)), findsNothing);
      if (unsupported) {
        expect(_noticeText('尚不支持：Outlet 插槽名称为空或无效、向量匹配。'), findsOneWidget);
      } else {
        expect(_noticeText(_noticeTitle), findsNothing);
      }
      await pressBarButton(tester, '完成');

      final disabled = _changed(disabledResults);
      expect(disabled, original.copyWith(probability: 60));
      expect(disabled.probability, 60);
      expect(disabled.compatibility.useProbability, isFalse);
      expect(disabled.compatibility.document, original.compatibility.document);
      expect(disabled.compatibility.sourceKey, original.compatibility.sourceKey);
      expect(disabled.compatibility.position, original.compatibility.position);
      expect(disabled.compatibility.unsupportedStrategies,
          original.compatibility.unsupportedStrategies);
      expect(disabled.runtimeSupported, !unsupported);
      expect(worldbookEntrySummary(disabled), isNot(contains('概率')));
      if (unsupported) {
        expect(worldbookEntrySummary(disabled), contains('暂不参与生成'));
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final vectorized in [false, true]) {
    testWidgets('choosing the native fallback clears only position; vector=$vectorized', (
      tester,
    ) async {
      final original = _importedBook(
        position: 7,
        extra: {'vectorized': vectorized},
      ).entries.single;
      final results = await _openEntry(tester, original);

      expect(original.position, WorldbookPosition.beforeCharacter);
      expect(original.compatibility.position, WorldbookExternalPosition.outlet);
      expect(
        _noticeText(vectorized
            ? '尚不支持：Outlet 插槽名称为空或无效、向量匹配。'
            : '尚不支持：Outlet 插槽名称为空或无效。'),
        findsOneWidget,
      );
      await _chooseBeforeCharacter(tester);
      expect(_positionText('角色设定之前').hitTestable(), findsOneWidget);
      expect(_positionText('Outlet 插槽（暂不支持）'), findsNothing);
      if (vectorized) {
        expect(_noticeText(_noticeTitle), findsOneWidget);
        expect(_noticeText('尚不支持：向量匹配。'), findsOneWidget);
        expect(_noticeText('尚不支持：Outlet 插槽名称为空或无效、向量匹配。'), findsNothing);
      } else {
        expect(_noticeText(_noticeTitle), findsNothing);
        expect(
          tester.getSize(_inEditor(find.byType(WorldbookCompatibilityNotice))).height,
          0,
        );
      }
      await pressBarButton(tester, '完成');

      final edited = _changed(results);
      final compatibility = original.compatibility.copyWith(position: () => null);
      expect(edited, original.copyWith(compatibility: compatibility));
      expect(edited.position, original.position);
      expect(edited.compatibility.position, isNull);
      expect(edited.compatibility.document, original.compatibility.document);
      expect(edited.compatibility.sourceKey, original.compatibility.sourceKey);
      expect(edited.compatibility.vectorized, vectorized);
      expect(edited.runtimeSupported, !vectorized);
    });
  }

  testWidgets('a supported entry leaves no notice space or implicit edits', (
    tester,
  ) async {
    final entry = WorldbookEntry(
      id: 'native-entry',
      name: '普通词条',
      keys: const ['合成关键词'],
      content: '普通正文。',
    );
    final results = await _openEntry(tester, entry);

    expect(_noticeText(_noticeTitle), findsNothing);
    expect(
      tester.getSize(_inEditor(find.byType(WorldbookCompatibilityNotice))).height,
      0,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsNothing);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(results, [null]);

    await tester.tap(find.text(pushedPageOpener));
    await tester.pumpAndSettle();
    await pressBarButton(tester, '完成');
    expect(results, hasLength(2));
    expect((results.last! as ItemChanged<WorldbookEntry>).value, entry);
  });

  testWidgets('all reasons remain readable and editable at 320px and double text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final entry = _importedBook(
        position: 7,
        extra: {
          'matchCharacterDescription': true,
          'vectorized': true,
          'useGroupScoring': true,
          'characterFilter': {'names': '无法解释的筛选'},
          'triggers': ['future-generation'],
          'automationId': 'synthetic-automation',
        },
      ).entries.single;
      const reason = '尚不支持：Outlet 插槽名称为空或无效、向量匹配、'
          '无法识别的角色筛选、生成类型无效或不受支持、自动化调用。';
      final results = await _openEntry(
        tester,
        entry,
        height: 640,
        textScale: 2,
      );
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpAndSettle();

      final notice = _inEditor(find.byType(WorldbookCompatibilityNotice));
      final reasons = _noticeText(reason);
      final scroll = _inEditor(find.byType(FormScrollView));
      expect(_noticeText(_noticeTitle), findsOneWidget);
      expect(reasons, findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(MediaQuery.textScalerOf(tester.element(reasons)).scale(16), 32);
      expect(tester.getSemantics(reasons).label, reason);
      expect(tester.widget<Text>(reasons).maxLines, isNull);
      expect(tester.renderObject<RenderParagraph>(reasons).didExceedMaxLines, isFalse);
      expect(tester.getRect(reasons).right, lessThanOrEqualTo(tester.getRect(notice).right));

      final position = Scrollable.of(tester.element(reasons)).position;
      expect(position.maxScrollExtent, greaterThan(0));
      await tester.dragFrom(tester.getCenter(reasons), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(reasons);
      await tester.pumpAndSettle();
      expect(tester.getRect(reasons).top, greaterThanOrEqualTo(tester.getRect(scroll).top));
      expect(tester.getRect(reasons).bottom, lessThanOrEqualTo(tester.getRect(scroll).bottom));
      expect(tester.getSemantics(reasons).label, reason);

      final content = _inEditor(find.byKey(_content));
      await tester.ensureVisible(content);
      await tester.pumpAndSettle();
      await tester.enterText(content, '窄屏中修改的正文。');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final done = _inEditor(find.widgetWithText(TextButton, '完成'));
      expect(done.hitTestable(), findsOneWidget);
      await pressBarButton(tester, '完成');

      expect(find.byType(WorldbookEntryEditorPage), findsNothing);
      expect(_changed(results), entry.copyWith(content: '窄屏中修改的正文。'));
      expect(_changed(results).compatibility, same(entry.compatibility));
      expect(_changed(results).runtimeSupported, isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}
