// 验证按回复情绪选择角色立绘，以及缺少表情与关闭开关时的回退。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_expression_sprite_builder.dart';

final _joyBytes = Uint8List.fromList([1, 1, 1]);
final _neutralBytes = Uint8List.fromList([2, 2, 2]);
final _fallback = MemoryImage(Uint8List.fromList([9, 9, 9]));

CharacterCard _character({Map<String, String> sprites = const {
  'joy': 'nyx-expressions/joy.png',
  'neutral': 'nyx-expressions/neutral.png',
}}) => CharacterCard(
  id: 'import-${'a' * 64}',
  name: '小铃',
  description: '',
  tags: const [],
  openingMessage: '',
  expressionSprites: sprites,
);

final class _FakeAssets implements CharacterExpressionSpriteRepository {
  _FakeAssets(this.files);

  final Map<String, Uint8List> files;
  int reads = 0;

  @override
  Future<Map<String, Uint8List>> loadExpressionSprites(String characterId) async {
    reads++;
    return files;
  }
}

Widget _host({
  required CharacterCard character,
  required CharacterExpressionSpriteRepository? repository,
  required String text,
  bool enabled = true,
  bool isStreaming = false,
  ImageProvider? fallback,
  required void Function(ImageProvider?) onSprite,
}) => MaterialApp(
  home: Scaffold(
    body: ChatExpressionSpriteBuilder(
      character: character,
      repository: repository,
      text: text,
      enabled: enabled,
      isStreaming: isStreaming,
      fallback: fallback,
      builder: (context, sprite) {
        onSprite(sprite);
        return const SizedBox.shrink();
      },
    ),
  ),
);

void main() {
  testWidgets('显式标记切换到对应表情立绘', (tester) async {
    final assets = _FakeAssets({
      'nyx-expressions/joy.png': _joyBytes,
      'nyx-expressions/neutral.png': _neutralBytes,
    });
    final sprites = <ImageProvider?>[];
    await tester.pumpWidget(
      _host(
        character: _character(),
        repository: assets,
        text: '[expression:joy]你好，很高兴见到你。',
        onSprite: sprites.add,
      ),
    );
    await tester.pumpAndSettle();
    expect((sprites.last as MemoryImage).bytes, _joyBytes);
  });

  testWidgets('缺少该表情时回退到 neutral', (tester) async {
    final assets = _FakeAssets({
      'nyx-expressions/joy.png': _joyBytes,
      'nyx-expressions/neutral.png': _neutralBytes,
    });
    final sprites = <ImageProvider?>[];
    await tester.pumpWidget(
      _host(
        character: _character(),
        repository: assets,
        text: '[expression:anger]走开。',
        onSprite: sprites.add,
      ),
    );
    await tester.pumpAndSettle();
    expect((sprites.last as MemoryImage).bytes, _neutralBytes);
  });

  testWidgets('没有可用表情时使用默认立绘', (tester) async {
    final sprites = <ImageProvider?>[];
    await tester.pumpWidget(
      _host(
        character: _character(sprites: const {}),
        repository: _FakeAssets(const {}),
        text: '普通回复',
        fallback: _fallback,
        onSprite: sprites.add,
      ),
    );
    await tester.pumpAndSettle();
    expect(sprites.last, same(_fallback));
  });

  testWidgets('关闭开关后不请求素材并使用默认立绘', (tester) async {
    final assets = _FakeAssets({
      'nyx-expressions/joy.png': _joyBytes,
    });
    final sprites = <ImageProvider?>[];
    await tester.pumpWidget(
      _host(
        character: _character(),
        repository: assets,
        text: '[expression:joy]你好。',
        enabled: false,
        fallback: _fallback,
        onSprite: sprites.add,
      ),
    );
    await tester.pumpAndSettle();
    expect(assets.reads, 0);
    expect(sprites.last, same(_fallback));
  });

  testWidgets('流式生成中不切换情绪，完成后按正文分类', (tester) async {
    final assets = _FakeAssets({
      'nyx-expressions/joy.png': _joyBytes,
      'nyx-expressions/neutral.png': _neutralBytes,
    });
    final sprites = <ImageProvider?>[];
    await tester.pumpWidget(
      _host(
        character: _character(),
        repository: assets,
        text: '她开心地笑了',
        isStreaming: true,
        fallback: _fallback,
        onSprite: sprites.add,
      ),
    );
    await tester.pumpAndSettle();
    expect(sprites.last, same(_fallback));

    await tester.pumpWidget(
      _host(
        character: _character(),
        repository: assets,
        text: '她开心地笑了',
        onSprite: sprites.add,
      ),
    );
    await tester.pumpAndSettle();
    expect((sprites.last as MemoryImage).bytes, _joyBytes);
  });
}
