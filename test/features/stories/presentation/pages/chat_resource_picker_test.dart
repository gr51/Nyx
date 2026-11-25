// 验证会话的世界书选择页：角色自带的世界书单独开关、不混入可选列表，全部关闭也一并关闭。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/presentation/pages/chat_resource_picker.dart';

import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/pushed_page.dart';

const _own = Key('chat-resource-character-worldbook');

Future<List<ChatResourceSelection>> _open(
  WidgetTester tester, {
  required ChatResourceSelection selection,
  List<String> books = const ['lore-card', 'other'],
  ResourceKind kind = ResourceKind.worldbook,
  bool canChange = true,
}) async {
  final confirmed = <ChatResourceSelection>[];
  await openPushedPage<void>(
    tester,
    (_) => ChatResourcePicker(
      kind: kind,
      title: '世界书',
      repository: MemoryResourceCatalogRepository(
        ResourceCatalogSnapshot(
          worldbooks: [
            for (final id in books)
              Worldbook(
                id: id,
                name: id == 'lore-card' ? '青禾 的世界书' : '北城',
                revision: 1,
                entries: const [],
              ),
          ],
        ),
      ),
      initialSelection: selection,
      characterWorldbookId: 'lore-card',
      enabledQuickPhraseIds: const [],
      canChange: canChange,
      onConfirm: (value) {
        confirmed.add(value);
        return true;
      },
    ),
  );
  return confirmed;
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('chat-resource-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the character\'s own worldbook has a switch of its own', (
    tester,
  ) async {
    final confirmed = await _open(
      tester,
      selection: ChatResourceSelection(characterWorldbookId: 'lore-card'),
    );

    expect(find.text('青禾 的世界书'), findsOneWidget);
    expect(find.text('角色卡自带'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(_own)).value, isTrue);
    // It is not one of the books to choose from.
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-resource-other')), findsOneWidget);

    await tester.tap(find.byKey(_own));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('chat-resource-other')));
    await _confirm(tester);
    expect(confirmed.single.characterWorldbookId, isNull);
    expect(confirmed.single.worldbookIds, ['other']);
  });

  testWidgets('it can be switched on in a conversation that left it off', (
    tester,
  ) async {
    final confirmed = await _open(
      tester,
      selection: const ChatResourceSelection.empty(),
    );

    expect(tester.widget<SwitchListTile>(find.byKey(_own)).value, isFalse);
    await tester.tap(find.byKey(_own));
    await _confirm(tester);
    expect(confirmed.single.characterWorldbookId, 'lore-card');
    expect(confirmed.single.worldbookIds, isEmpty);
  });

  testWidgets('turning everything off turns it off as well', (tester) async {
    final confirmed = await _open(
      tester,
      selection: ChatResourceSelection(
        characterWorldbookId: 'lore-card',
        worldbookIds: ['other'],
      ),
    );

    ListTile off() =>
        tester.widget<ListTile>(find.byKey(const Key('chat-resource-off')));
    expect(off().selected, isFalse);
    await tester.tap(find.byKey(const Key('chat-resource-off')));
    await tester.pump();
    expect(off().selected, isTrue);
    expect(tester.widget<SwitchListTile>(find.byKey(_own)).value, isFalse);
    await _confirm(tester);
    expect(confirmed.single, const ChatResourceSelection.empty());
  });

  testWidgets('a conversation using only its own worldbook is not all off', (
    tester,
  ) async {
    await _open(
      tester,
      selection: ChatResourceSelection(characterWorldbookId: 'lore-card'),
    );

    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('chat-resource-off')))
          .selected,
      isFalse,
    );
  });

  testWidgets('without the book in the catalog there is no switch', (
    tester,
  ) async {
    final confirmed = await _open(
      tester,
      selection: ChatResourceSelection(characterWorldbookId: 'lore-card'),
      books: const ['other'],
    );

    expect(find.byKey(_own), findsNothing);
    expect(find.text('资源已失效'), findsNothing);
    // The reference stays for when the card is imported again.
    await _confirm(tester);
    expect(confirmed.single.characterWorldbookId, 'lore-card');
  });

  testWidgets('chosen among the others as well, it is still one switch', (
    tester,
  ) async {
    final confirmed = await _open(
      tester,
      selection: ChatResourceSelection(worldbookIds: ['other', 'lore-card']),
    );

    expect(tester.widget<SwitchListTile>(find.byKey(_own)).value, isTrue);
    expect(find.byType(CheckboxListTile), findsOneWidget);
    await tester.tap(find.byKey(_own));
    await _confirm(tester);
    expect(confirmed.single.characterWorldbookId, isNull);
    expect(confirmed.single.worldbookIds, ['other']);
  });

  testWidgets('a catalog holding only that book is not called empty', (
    tester,
  ) async {
    await _open(
      tester,
      selection: const ChatResourceSelection.empty(),
      books: const ['lore-card'],
    );

    expect(find.byKey(_own), findsOneWidget);
    expect(find.textContaining('暂无'), findsNothing);
  });

  testWidgets('while a reply is under way the switch cannot be changed', (
    tester,
  ) async {
    await _open(
      tester,
      selection: ChatResourceSelection(characterWorldbookId: 'lore-card'),
      canChange: false,
    );

    expect(tester.widget<SwitchListTile>(find.byKey(_own)).onChanged, isNull);
  });
}
