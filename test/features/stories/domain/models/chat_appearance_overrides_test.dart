// 验证会话外观覆盖的默认继承、不可变复制、重置与值相等性。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';

void main() {
  test('默认外观为空并且相等', () {
    const empty = ChatAppearanceOverrides.empty();
    expect(empty.isEmpty, isTrue);
    expect(empty, const ChatAppearanceOverrides.empty());
  });

  test('copyWith 保留未修改字段，reset 恢复继承', () {
    final value = ChatAppearanceOverrides(
      mode: ChatAppearanceMode.dark,
      lightPreset: ChatLightPreset.parchment,
      layout: ChatAppearanceLayout.novel,
      readingSize: 17,
    );
    expect(value.copyWith(readingSize: 18).layout, ChatAppearanceLayout.novel);
    expect(value.reset(ChatAppearanceField.readingSize).readingSize, isNull);
    expect(value.reset(), const ChatAppearanceOverrides.empty());
    expect(
      value,
      ChatAppearanceOverrides(
        mode: ChatAppearanceMode.dark,
        lightPreset: ChatLightPreset.parchment,
        layout: ChatAppearanceLayout.novel,
        readingSize: 17,
      ),
    );
  });

  test('字号只接受 12 到 19 的有限数值', () {
    for (final size in [11.5, 19.5, double.nan, double.infinity]) {
      expect(
        () => ChatAppearanceOverrides(readingSize: size),
        throwsRangeError,
      );
    }
    expect(ChatAppearanceOverrides(readingSize: 12).readingSize, 12);
    expect(ChatAppearanceOverrides(readingSize: 19).readingSize, 19);
  });
}
