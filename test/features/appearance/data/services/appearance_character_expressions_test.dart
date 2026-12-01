// 验证“按情绪切换立绘”开关默认开启、可关闭并随外观文档往返。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/data/services/appearance_defaults_mapper.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

const _defaults = (
  mode: AppearanceMode.system,
  lightPreset: LightPresetId.parchment,
  darkPreset: DarkPresetId.indigoMist,
  layout: AppearanceLayout.galgame,
  readingSize: 17.25,
  background: AppearanceBackground.plain,
  backgroundDim: 0.0,
  backgroundBlur: 0.0,
  bubbleRadius: 18.0,
  bubbleBlur: 0.0,
  bubbleMaxWidth: 310.0,
  messageSpacing: 12.0,
  bubbleAlignment: BubbleAlignment.bySpeaker,
  showAvatar: false,
  showName: true,
  lineHeight: null,
  readingFont: ReadingFont.system,
);

AppearanceSettings _settings({bool characterExpressions = true}) => (
  defaults: _defaults,
  composer: defaultComposerAppearance,
  sendKey: defaultChatSendKey,
  immersiveMode: defaultImmersiveMode,
  confirmations: defaultChatConfirmations,
  smoothPriority: defaultSmoothPriority,
  characterExpressions: characterExpressions,
);

void main() {
  test('默认开启', () {
    expect(defaultCharacterExpressions, isTrue);
    final decoded = AppearanceDefaultsMapper.decodeSettings(utf8.encode(
      jsonEncode({'version': 7, ..._v7Json()}),
    ));
    expect(decoded.characterExpressions, isTrue);
  });

  test('关闭后随外观文档往返', () {
    final bytes = AppearanceDefaultsMapper.encodeSettings(
      _settings(characterExpressions: false),
    );
    final decoded = AppearanceDefaultsMapper.decodeSettings(bytes);
    expect(decoded.characterExpressions, isFalse);
    expect(
      (jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>)['version'],
      AppearanceDefaultsMapper.currentSettingsVersion,
    );
  });

  test('当前版本缺少该键时拒绝解码', () {
    final json = jsonDecode(
      utf8.decode(AppearanceDefaultsMapper.encodeSettings(_settings())),
    ) as Map<String, dynamic>;
    json.remove('characterExpressions');
    expect(
      () => AppearanceDefaultsMapper.decodeSettings(utf8.encode(jsonEncode(json))),
      throwsFormatException,
    );
  });
}

Map<String, Object?> _v7Json() {
  final current = jsonDecode(
    utf8.decode(AppearanceDefaultsMapper.encodeSettings(_settings())),
  ) as Map<String, dynamic>;
  return {
    ...current,
    'version': 7,
  }..remove('characterExpressions');
}
