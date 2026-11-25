// 验证角色导入弹层的选卡、头像预览、取消与确认保存行为，以及保存后的后续步骤。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/smart_import/presentation/widgets/character_import_sheet.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_character_repository.dart';

void main() {
  for (final viewport in const [Size(320, 640), Size(360, 800)]) {
    testWidgets(
      'file cancellation and portrait preview do not save at $viewport',
      (tester) async {
        final repository = MemoryCharacterRepository();
        final draft = decodeCharacterFile(cardPng());
        var picks = 0;
        await _open(
          tester,
          viewport: viewport,
          textScale: 2,
          repository: repository,
          pickCard: () async => ++picks == 1 ? null : draft,
        );

        expect(_confirmButton(tester).onPressed, isNull);
        await _tap(tester, find.text('选择文件'));
        expect(find.text('尚未选择文件'), findsOneWidget);
        expect(_confirmButton(tester).onPressed, isNull);
        await _tap(tester, find.text('选择文件'));
        expect(find.text('V3 角色卡 · 含世界书'), findsOneWidget);
        expect(
          tester
              .widget<CharacterPortrait>(find.byType(CharacterPortrait))
              .image,
          isA<MemoryImage>(),
        );
        await _tap(tester, find.byTooltip('查看测试角色的原图'));
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await _tap(tester, find.byTooltip('关闭原图'));
        expect(find.byType(CharacterImportSheet), findsOneWidget);
        await _tap(tester, find.text('取消'));
        expect(find.byType(CharacterImportSheet), findsNothing);
        expect(repository.saveAttempts, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('invalid files do not save and a failed save can be retried', (
    tester,
  ) async {
    final repository = MemoryCharacterRepository()..failSave = true;
    final draft = decodeCharacterFile(cardPng());
    SavedCharacter? saved;
    var picks = 0;
    await _open(
      tester,
      repository: repository,
      pickCard: () async {
        if (++picks == 1) {
          throw const CharacterImportException(
            CharacterImportIssue.missingCardMetadata,
          );
        }
        return draft;
      },
      onResult: (value) => saved = value,
    );

    await _tap(tester, find.text('选择文件'));
    expect(find.textContaining('这张 PNG 不含角色资料'), findsOneWidget);
    expect(_confirmButton(tester).onPressed, isNull);
    expect(repository.saveAttempts, 0);

    await _tap(tester, find.text('选择文件'));
    await _tap(tester, find.text('确认导入'));
    expect(find.textContaining('无法保存角色卡'), findsOneWidget);
    expect(saved, isNull);
    expect(repository.cards, isEmpty);

    repository.failSave = false;
    await _tap(tester, find.text('确认导入'));
    expect(find.byType(CharacterImportSheet), findsNothing);
    expect(saved?.card.id, draft.card.id);
    expect(saved?.added, isTrue);
    expect(repository.cards, hasLength(1));
  });

  testWidgets('what follows the save runs once the card is in the library', (
    tester,
  ) async {
    final repository = MemoryCharacterRepository()..failSave = true;
    final draft = decodeCharacterFile(cardDocument());
    final followed = <CharacterImportDraft>[];
    final results = <SavedCharacter?>[];
    await _open(
      tester,
      repository: repository,
      pickCard: () async => draft,
      afterSave: (draft) async {
        followed.add(draft);
        // Its own failures are not the card's.
        throw const FormatException('test follow-up failure');
      },
      onResult: results.add,
    );

    await _tap(tester, find.text('选择文件'));
    await _tap(tester, find.text('确认导入'));
    expect(followed, isEmpty);

    repository.failSave = false;
    await _tap(tester, find.text('确认导入'));
    expect(followed, [same(draft)]);
    expect(results.single?.added, isTrue);

    // A card already in the library is followed up again.
    await _tap(tester, find.text('打开导入'));
    await _tap(tester, find.text('选择文件'));
    await _tap(tester, find.text('确认导入'));
    expect(followed, hasLength(2));
    expect(results.last?.added, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('JSON without a picture can attach a selected PNG', (
    tester,
  ) async {
    final repository = MemoryCharacterRepository()..portraitPath = 'test.png';
    final draft = decodeCharacterFile(cardDocument());
    await _open(
      tester,
      repository: repository,
      pickCard: () async => draft,
      pickPortrait: () async => testPng(),
    );

    await _tap(tester, find.text('选择文件'));
    expect(find.byType(CharacterPortrait), findsNothing);
    await _tap(tester, find.text('选择头像'));
    expect(find.byType(CharacterPortrait), findsOneWidget);
    await _tap(tester, find.text('确认导入'));
    expect(repository.cards.values.single.portraitPath, 'test.png');
    expect(tester.takeException(), isNull);
  });
}

FilledButton _confirmButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, '确认导入'));

Future<void> _open(
  WidgetTester tester, {
  Size viewport = const Size(360, 800),
  double textScale = 1,
  required CharacterRepository repository,
  required Future<CharacterImportDraft?> Function() pickCard,
  Future<Uint8List?> Function()? pickPortrait,
  Future<void> Function(CharacterImportDraft draft)? afterSave,
  ValueChanged<SavedCharacter?>? onResult,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final saved = await showModalBottomSheet<SavedCharacter>(
                context: context,
                useSafeArea: true,
                isScrollControlled: true,
                enableDrag: false,
                builder: (context) => CharacterImportSheet(
                  pickCard: pickCard,
                  pickPortrait: pickPortrait ?? () async => null,
                  repository: repository,
                  afterSave: afterSave,
                ),
              );
              onResult?.call(saved);
            },
            child: const Text('打开导入'),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('打开导入'));
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}
