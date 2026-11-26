// 验证长期记忆的开关、启用过滤、容量上限和注入位置元数据。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/services/memory_injector.dart';

void main() {
  const injector = MemoryInjector();
  final entries = [
    MemoryEntry(id: 'a', content: 'old', createdAt: DateTime.utc(2025)),
    MemoryEntry(
      id: 'b',
      content: 'disabled',
      createdAt: DateTime.utc(2025),
      enabled: false,
    ),
    MemoryEntry(id: 'c', content: '新记忆', createdAt: DateTime.utc(2025)),
  ];
  test(
    'injects enabled notes under UTF-8 capacity with configured role and depth',
    () {
      final note = injector.build(
        const MemorySettings(
          longTermEnabled: true,
          capacity: 13,
          injectionDepth: 3,
          injectionRole: PromptRole.user,
        ),
        entries,
      )!;
      expect(note.text, 'old\n新记忆');
      expect(note.depth, 3);
      expect(note.role, PromptRole.user);
      final capped = injector.build(
        const MemorySettings(
          longTermEnabled: true,
          capacity: 10,
          injectionDepth: 3,
          injectionRole: PromptRole.user,
        ),
        entries,
      )!;
      expect(capped.text, '新记忆');
    },
  );
  test('disabled memory produces no note', () {
    expect(injector.build(const MemorySettings(), entries), isNull);
  });
}
