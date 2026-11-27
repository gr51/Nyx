// 验证纯主题令牌 JSON 导入导出往返、数值钳制及对会话数据与非法模式的拒绝。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/domain/services/theme_token_exchange.dart';

void main() {
  const sample = NyxThemeTokens(
    mode: AppearanceMode.dark,
    lightPreset: LightPresetId.parchment,
    darkPreset: DarkPresetId.indigoMist,
    layout: AppearanceLayout.novel,
    readingSize: 16.5,
    lineHeight: 1.75,
    readingFont: ReadingFont.serif,
    background: AppearanceBackground.mist,
    backgroundDim: 35.0,
    backgroundBlur: 8.0,
    bubbleRadius: 14.0,
    bubbleBlur: 6.0,
    bubbleMaxWidth: 340.0,
    messageSpacing: 16.0,
    bubbleAlignment: BubbleAlignment.start,
    showAvatar: true,
    showName: false,
    composerStyle: ComposerStyle.toolbar,
    glassDegradeOnLowPerf: true,
  );

  test('主题令牌导入导出往返无损并可与 AppearanceDefaults 互转', () {
    final encoded = ThemeTokenExchange.encode(sample);
    final decoded = ThemeTokenExchange.decode(encoded);
    expect(decoded, sample);

    final bytes = ThemeTokenExchange.encodeBytes(sample);
    expect(ThemeTokenExchange.decodeBytes(bytes), sample);

    final defaults = decoded.toAppearanceDefaults();
    final roundtrip = NyxThemeTokens.fromAppearanceDefaults(
      defaults,
      composerStyle: ComposerStyle.toolbar,
      glassDegradeOnLowPerf: true,
    );
    expect(roundtrip, sample);

    final nullLineHeight = NyxThemeTokens.fromAppearanceDefaults(
      (
        mode: AppearanceMode.system,
        lightPreset: LightPresetId.paperInk,
        darkPreset: DarkPresetId.darkStar,
        layout: AppearanceLayout.bubble,
        readingSize: 15.0,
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
      ),
      composerStyle: ComposerStyle.floating,
      glassDegradeOnLowPerf: false,
    );
    expect(
      ThemeTokenExchange.decode(ThemeTokenExchange.encode(nullLineHeight)),
      nullLineHeight,
    );
  });

  test('越界有限数值在导入和导出时自动钳制到安全范围', () {
    final raw = jsonDecode(ThemeTokenExchange.encode(sample))
        as Map<String, dynamic>;
    raw['readingSize'] = 99;
    raw['lineHeight'] = 0.5;
    raw['backgroundDim'] = 200;
    raw['backgroundBlur'] = -10;
    raw['bubbleRadius'] = 90;
    raw['bubbleBlur'] = -3;
    raw['bubbleMaxWidth'] = 10;
    raw['messageSpacing'] = 100;

    final decoded = ThemeTokenExchange.decode(jsonEncode(raw));
    expect(decoded.readingSize, 19.0);
    expect(decoded.lineHeight, 1.35);
    expect(decoded.backgroundDim, 75.0);
    expect(decoded.backgroundBlur, 0.0);
    expect(decoded.bubbleRadius, 26.0);
    expect(decoded.bubbleBlur, 0.0);
    expect(decoded.bubbleMaxWidth, 160.0);
    expect(decoded.messageSpacing, 32.0);
  });

  test('拒绝会话消息注入、未知或缺失字段、错误枚举、非有限数字及损坏字节', () {
    final validJson = ThemeTokenExchange.encode(sample);
    final invalidCases = <String>[
      '{}',
      '[]',
      validJson.replaceFirst('"nyx.theme.tokens"', '"other.schema"'),
      validJson.replaceFirst('"version":1', '"version":2'),
      validJson.replaceFirst('"mode":"dark",', ''),
      validJson.replaceFirst('{', '{"messages":[{"text":"leak"}],'),
      validJson.replaceFirst('{', '{"sessionId":"abc",'),
      validJson.replaceFirst('{', '{"mode":"dark",'),
      validJson.replaceFirst('"composerStyle":"toolbar"', '"composerStyle":"dock"'),
      validJson.replaceFirst('"readingFont":"serif"', '"readingFont":"comic"'),
      validJson.replaceFirst('"showAvatar":true', '"showAvatar":"true"'),
      validJson.replaceFirst('"readingSize":16.5', '"readingSize":"16.5"'),
      validJson.replaceFirst('"readingSize":16.5', '"readingSize":1e999'),
    ];

    for (final payload in invalidCases) {
      expect(
        () => ThemeTokenExchange.decode(payload),
        throwsFormatException,
        reason: payload,
      );
    }

    expect(
      () => ThemeTokenExchange.decodeBytes([0xff, 0xfe]),
      throwsFormatException,
    );
    expect(
      () => ThemeTokenExchange.decode(
        validJson.padRight(ThemeTokenExchange.maxBytes + 1),
      ),
      throwsFormatException,
    );
    expect(
      () => ThemeTokenExchange.encode(
        const NyxThemeTokens(
          mode: AppearanceMode.light,
          lightPreset: LightPresetId.paperInk,
          darkPreset: DarkPresetId.darkStar,
          layout: AppearanceLayout.bubble,
          readingSize: double.nan,
          lineHeight: null,
          readingFont: ReadingFont.system,
          background: AppearanceBackground.plain,
          backgroundDim: 0,
          backgroundBlur: 0,
          bubbleRadius: 18,
          bubbleBlur: 0,
          bubbleMaxWidth: 310,
          messageSpacing: 12,
          bubbleAlignment: BubbleAlignment.bySpeaker,
          showAvatar: false,
          showName: true,
          composerStyle: ComposerStyle.standard,
          glassDegradeOnLowPerf: true,
        ),
      ),
      throwsFormatException,
    );
  });
}
