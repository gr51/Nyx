// 验证会话外观的稀疏 JSON 编解码及严格非法值拒绝。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_appearance_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';

void main() {
  test('空覆盖保持 null，非空仅编码明确选择', () {
    expect(ChatAppearanceMapper.encode(null), isNull);
    expect(
      ChatAppearanceMapper.encode(const ChatAppearanceOverrides.empty()),
      isEmpty,
    );
    final value = ChatAppearanceOverrides(
      mode: ChatAppearanceMode.system,
      darkPreset: ChatDarkPreset.indigoMist,
      readingSize: 16.5,
    );
    final encoded = ChatAppearanceMapper.encode(value);
    expect(encoded, {
      'mode': 'system',
      'darkPreset': 'indigoMist',
      'readingSize': 16.5,
    });
    expect(ChatAppearanceMapper.read(encoded), value);
  });

  test('画布覆盖只保存明确字段并允许逐项恢复继承', () {
    final value = ChatAppearanceMapper.read({
      'background': 'paper',
      'backgroundDim': 25,
    });
    expect(ChatAppearanceMapper.encode(value), {
      'background': 'paper',
      'backgroundDim': 25.0,
    });
    final inherited = value!.reset(ChatAppearanceField.backgroundDim);
    expect(ChatAppearanceMapper.encode(inherited), {'background': 'paper'});
    for (final invalid in [
      {'background': 'other'},
      {'backgroundDim': 76},
      {'backgroundBlur': double.nan},
    ]) {
      expect(() => ChatAppearanceMapper.read(invalid), throwsFormatException);
    }
  });

  test('气泡与画布组合保持稀疏且false不被继承覆盖', () {
    final value = ChatAppearanceMapper.read({
      'backgroundDim': 15,
      'showAvatar': false,
      'bubbleBlur': 4,
    });
    expect(ChatAppearanceMapper.encode(value), {
      'backgroundDim': 15.0,
      'showAvatar': false,
      'bubbleBlur': 4.0,
    });
    expect(
      ChatAppearanceMapper.encode(value!.reset(ChatAppearanceField.bubbleBlur)),
      {'backgroundDim': 15.0, 'showAvatar': false},
    );
    for (final invalid in [
      {'bubbleMaxWidth': 10},
      {'showName': 1},
      {'bubbleBlur': double.infinity},
    ]) {
      expect(() => ChatAppearanceMapper.read(invalid), throwsFormatException);
    }
  });

  test('排版与气泡画布组合后逐字段恢复仍保留其他覆盖', () {
    final value = ChatAppearanceMapper.read({
      'backgroundBlur': 2,
      'bubbleRadius': 20,
      'lineHeight': 1.8,
      'readingFont': 'serif',
    });
    final reset = value!.reset(ChatAppearanceField.lineHeight);
    expect(ChatAppearanceMapper.encode(reset), {
      'backgroundBlur': 2.0,
      'bubbleRadius': 20.0,
      'readingFont': 'serif',
    });
  });

  test('null 字段与空映射解码为空覆盖', () {
    expect(ChatAppearanceMapper.read(null), isNull);
    expect(
      ChatAppearanceMapper.read({}),
      const ChatAppearanceOverrides.empty(),
    );
    expect(
      ChatAppearanceMapper.read({'mode': null, 'layout': null}),
      const ChatAppearanceOverrides.empty(),
    );
  });

  test('未知键、枚举与无效字号均抛 FormatException', () {
    for (final data in [
      {'unexpected': 1},
      {'mode': 'automatic'},
      {'lightPreset': 'darkStar'},
      {'layout': 1},
      {'readingSize': 11},
      {'readingSize': 19.1},
      {'readingSize': double.nan},
      {'readingSize': double.infinity},
      {'readingSize': '16'},
    ]) {
      expect(() => ChatAppearanceMapper.read(data), throwsFormatException);
    }
  });
}
