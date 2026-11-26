// 验证预设原文归档的不可变绑定、值相等、身份重映射与脱敏输出。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';

void main() {
  test('source bindings are immutable and structural equality includes owner', () {
    final ids = ['a', 'b'];
    final source = StPresetSource(document: '合成原文', promptIds: ids, characterId: 'role');
    ids.add('c');
    expect(source.promptIds, ['a', 'b']);
    expect(() => source.promptIds.add('c'), throwsUnsupportedError);
    final same = StPresetSource(document: '合成原文', promptIds: const ['a', 'b'], characterId: 'role');
    expect(source, same);
    expect(source.hashCode, same.hashCode);
    expect(source, isNot(StPresetSource(document: '合成原文', promptIds: const ['b', 'a'], characterId: 'role')));
    expect(source, isNot(StPresetSource(document: '合成原文', promptIds: const ['a', 'b'])));
    expect(source.toString(), 'StPresetSource(<redacted>)');
  });

  test('remapping replaces only supplied bindings and never changes raw document', () {
    final source = StPresetSource(document: '合成原文', promptIds: const ['a', 'b'], characterId: 'role');
    final mapped = source.remapIds({'a': 'new-a'});
    expect(mapped.document, source.document);
    expect(mapped.characterId, 'role');
    expect(mapped.promptIds, ['new-a', 'b']);
    expect(source.promptIds, ['a', 'b']);
    expect(const StPresetUnsupported('unknown_marker', promptIndex: 1).toString(), 'StPresetUnsupported(<redacted>)');
  });
}
