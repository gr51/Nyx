// 验证全局外观格式的严格键、枚举、数字、版本和字节边界。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/data/services/appearance_defaults_mapper.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

void main() {
  const valid = (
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
  final json = utf8.decode(AppearanceDefaultsMapper.encode(valid));

  test('第一版迁移保持无图且零遮罩模糊', () {
    final legacy = jsonDecode(json) as Map<String, dynamic>;
    legacy['version'] = 1;
    legacy.remove('lineHeight');
    legacy.remove('readingFont');
    legacy.remove('background');
    legacy.remove('backgroundDim');
    legacy.remove('backgroundBlur');
    for (final key in [
      'bubbleRadius',
      'bubbleBlur',
      'bubbleMaxWidth',
      'messageSpacing',
      'bubbleAlignment',
      'showAvatar',
      'showName',
    ]) {
      legacy.remove(key);
    }
    final restored = AppearanceDefaultsMapper.decode(
      utf8.encode(jsonEncode(legacy)),
    );
    expect(restored.background, AppearanceBackground.plain);
    expect(restored.backgroundDim, 0);
    expect(restored.backgroundBlur, 0);
  });

  test('第二版迁移保持原聊天气泡默认', () {
    final old = jsonDecode(json) as Map<String, dynamic>;
    old['version'] = 2;
    old.remove('lineHeight');
    old.remove('readingFont');
    for (final key in [
      'bubbleRadius',
      'bubbleBlur',
      'bubbleMaxWidth',
      'messageSpacing',
      'bubbleAlignment',
      'showAvatar',
      'showName',
    ]) {
      old.remove(key);
    }
    final migrated = AppearanceDefaultsMapper.decode(
      utf8.encode(jsonEncode(old)),
    );
    expect(migrated.bubbleBlur, 0);
    expect(migrated.showAvatar, isFalse);
    expect(migrated.bubbleMaxWidth, 310);
    expect(migrated.messageSpacing, 12);
  });

  test('第三版迁移保留每种布局原行高，第四版可明确选择', () {
    final data = jsonDecode(json) as Map<String, dynamic>;
    data['version'] = 3;
    data.remove('lineHeight');
    data.remove('readingFont');
    final old = AppearanceDefaultsMapper.decode(utf8.encode(jsonEncode(data)));
    expect(old.lineHeight, isNull);
    expect(old.readingFont, ReadingFont.system);
    data['version'] = 4;
    data['lineHeight'] = 1.9;
    data['readingFont'] = 'serif';
    final current = AppearanceDefaultsMapper.decode(
      utf8.encode(jsonEncode(data)),
    );
    expect(current.lineHeight, 1.9);
    expect(current.readingFont, ReadingFont.serif);
    data['lineHeight'] = 10;
    expect(
      () => AppearanceDefaultsMapper.decode(utf8.encode(jsonEncode(data))),
      throwsFormatException,
    );
  });

  test('保存与恢复不丢失非整数字号', () {
    expect(AppearanceDefaultsMapper.decode(utf8.encode(json)), valid);
  });

  test('拒绝缺键、未知或重复键、错类型、错槽预设与未知枚举', () {
    for (final text in [
      '{}',
      '[]',
      json.replaceFirst('"mode":"system",', ''),
      json.replaceFirst('{', '{"extra":false,'),
      json.replaceFirst('{', '{"version":2,'),
      json.replaceFirst(
        '"version":${AppearanceDefaultsMapper.currentVersion}',
        '"version":99',
      ),
      json.replaceFirst(
        '"version":${AppearanceDefaultsMapper.currentVersion}',
        '"version":1.0',
      ),
      json.replaceFirst('"system"', 'null'),
      json.replaceFirst('"system"', '"auto"'),
      json.replaceFirst('parchment', 'darkStar'),
      json.replaceFirst('indigoMist', 'paperInk'),
      json.replaceFirst('galgame', 'other'),
      for (final size in ['"14"', 'null', '11.9', '19.1', '1e999'])
        json.replaceFirst('17.25', size),
    ]) {
      expect(
        () => AppearanceDefaultsMapper.decode(utf8.encode(text)),
        throwsFormatException,
        reason: text,
      );
    }
  });

  test('输入限量且不替换损坏 UTF-8，编码也校验字号', () {
    expect(
      () => AppearanceDefaultsMapper.decode([0xff]),
      throwsFormatException,
    );
    expect(
      () => AppearanceDefaultsMapper.decode(
        utf8.encode(json.padRight(AppearanceDefaultsMapper.maxBytes + 1)),
      ),
      throwsFormatException,
    );
    expect(
      () => AppearanceDefaultsMapper.encode((
        mode: valid.mode,
        lightPreset: valid.lightPreset,
        darkPreset: valid.darkPreset,
        layout: valid.layout,
        readingSize: double.nan,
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
      )),
      throwsFormatException,
    );
  });
}
