// 验证角色编辑只使用注入的表情选择器，取消不改变草稿，保存仍经角色仓库。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/pages/character_editor_page.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/library/presentation/widgets/character_card_fields.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_character_repository.dart';
import '../../../../support/pushed_page.dart';

CharacterCard _card() => CharacterCard(
  id: 'editable',
  name: '测试编辑角色',
  description: '',
  tags: const [],
  source: TestCharacterSource.imported,
  openingMessage: '',
);

class _Repository extends MemoryCharacterRepository
    implements
        CharacterExpressionEditRepository,
        CharacterExpressionSpriteRepository {
  int expressionSaves = 0;
  String? savedExpression;
  Uint8List? savedImage;

  @override
  Future<Map<String, Uint8List>> loadExpressionSprites(
    String characterId,
  ) async => {};

  @override
  Future<CharacterCard> saveExpression(
    String characterId,
    String expression,
    Uint8List image,
  ) async {
    expressionSaves++;
    savedExpression = expression;
    savedImage = image;
    return cards[characterId]!;
  }

  @override
  Future<CharacterCard> removeExpression(
    String characterId,
    String expression,
  ) async => cards[characterId]!;
}

void main() {
  testWidgets(
    'injected expression picker keeps cancellation and explicit save semantics',
    (tester) async {
      final card = _card();
      final repository = _Repository()..cards[card.id] = card;
      final image = testPng();
      var cancelled = true;
      var picks = 0;
      final results = await openPushedPage<bool>(
        tester,
        (_) => CharacterEditorPage(
          repository: repository,
          character: card,
          pickExpression: () async {
            picks++;
            return cancelled ? null : image;
          },
        ),
      );
      final draft = tester
          .widget<CharacterCardFields>(find.byType(CharacterCardFields))
          .draft;
      expect(draft.canEditExpressions, isTrue);
      expect(draft.canEditPortrait, isFalse);
      await draft.chooseExpression('joy');
      await tester.pumpAndSettle();
      expect(picks, 1);
      expect(draft.expressionChanges, isEmpty);
      expect(draft.expressionImages, isEmpty);
      expect(draft.expressionError, isNull);
      expect(draft.hasChanges, isFalse);
      expect(repository.saveAttempts, 0);
      expect(repository.expressionSaves, 0);
      cancelled = false;
      await draft.chooseExpression('joy');
      await tester.pumpAndSettle();
      expect(picks, 2);
      expect(draft.expressionChanges['joy'], same(image));
      expect(draft.hasChanges, isTrue);
      expect(repository.expressionSaves, 0);
      await pressBarButton(tester, '保存');
      expect(repository.expressionSaves, 1);
      expect(repository.savedExpression, 'joy');
      expect(repository.savedImage, same(image));
      expect(repository.saveAttempts, 1);
      expect(results, [true]);
    },
  );

  testWidgets('editor with no picker does not construct a platform fallback', (
    tester,
  ) async {
    final card = _card();
    final repository = _Repository()..cards[card.id] = card;
    await openPushedPage<bool>(
      tester,
      (_) => CharacterEditorPage(repository: repository, character: card),
    );
    final draft = tester
        .widget<CharacterCardFields>(find.byType(CharacterCardFields))
        .draft;
    expect(draft.canEditExpressions, isFalse);
    expect(find.text('立绘'), findsNothing);
    expect(draft.expressionChanges, isEmpty);
  });

  testWidgets('library passes the supplied picker when opening its editor', (
    tester,
  ) async {
    final repository = _Repository();
    Future<Uint8List?> picker() async => null;
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          repository: repository,
          onImport: () async => null,
          onSelect: (_) {},
          onOpenSettings: () {},
          pickExpression: picker,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建角色'));
    await tester.pumpAndSettle();
    final editor = tester.widget<CharacterEditorPage>(
      find.byType(CharacterEditorPage),
    );
    expect(editor.pickExpression, same(picker));
    expect(editor.repository, same(repository));
  });
}
