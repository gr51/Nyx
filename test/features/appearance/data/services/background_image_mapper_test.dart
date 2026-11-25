// 覆盖背景引用的三态语义、严格标识和独立文档版本。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/data/services/background_image_mapper.dart';
import 'package:nyx/features/stories/data/services/chat_appearance_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';

Uint8List bytes(String value) => Uint8List.fromList(utf8.encode(value));
void main() {
  test('session inherit, explicit none and image remain distinct', () {
    expect(ChatAppearanceMapper.read({})!.backgroundImage, isNull);
    final none = ChatAppearanceMapper.read({
      'backgroundImage': {'assetId': null},
      'backgroundDim': 25,
      'lineHeight': 1.8,
    })!;
    expect(none.backgroundImage, const BackgroundImageSelection.none());
    expect(ChatAppearanceMapper.encode(none), {
      'backgroundImage': {'assetId': null},
      'backgroundDim': 25.0,
      'lineHeight': 1.8,
    });
    expect(
      ChatAppearanceMapper.encode(
        none.reset(ChatAppearanceField.backgroundImage),
      ),
      {'backgroundDim': 25.0, 'lineHeight': 1.8},
    );
    final image = BackgroundImageSelection.image(
      BackgroundImageRef('background-${'a' * 64}.png'),
    );
    expect(
      BackgroundImageMapper.decodeDefault(
        BackgroundImageMapper.encodeDefault(image),
      ),
      image,
    );
  });
  test('reject paths, URLs, duplicate keys, null and numeric versions', () {
    for (final id in [
      '../a.png',
      'https://example.test/a.png',
      'background-${'a' * 64}.png\n',
    ]) {
      expect(() => BackgroundImageRef(id), throwsFormatException);
    }
    for (final text in [
      '{"version":1.0,"selection":{"assetId":null}}',
      '{"version":null,"selection":{"assetId":null}}',
      '{"version":1,"version":1,"selection":{"assetId":null}}',
      '{"version":1,"selection":{"assetId":null,"assetId":null}}',
    ]) {
      expect(
        () => BackgroundImageMapper.decodeDefault(bytes(text)),
        throwsFormatException,
      );
    }
  });
}
