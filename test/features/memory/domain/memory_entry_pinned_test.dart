// 验证固定条目的稀疏编码、旧文档兼容与注入容量内的优先级。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/data/services/memory_mapper.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/services/memory_injector.dart';

void main() {
  test('pinned round trips and unpinned entries keep the old shape', () {
    final entries = [
      MemoryEntry(id: 'a', content: 'one', createdAt: DateTime.utc(2025)),
      MemoryEntry(
        id: 'b',
        content: 'two',
        createdAt: DateTime.utc(2025),
        pinned: true,
      ),
    ];
    final bytes = MemoryMapper.encodeEntries('session-1', entries);
    final rows = (jsonDecode(utf8.decode(bytes)) as Map)['entries'] as List;
    expect((rows[0] as Map).containsKey('pinned'), isFalse);
    expect((rows[1] as Map)['pinned'], isTrue);
    final decoded = MemoryMapper.decodeEntries(bytes, 'session-1');
    expect(decoded.map((entry) => entry.pinned), [false, true]);
  });

  test('explicit false pinned is rejected as non-canonical', () {
    final bytes = MemoryMapper.encodeEntries('session-1', [
      MemoryEntry(id: 'a', content: 'one', createdAt: DateTime.utc(2025)),
    ]);
    final document = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    ((document['entries'] as List).first as Map)['pinned'] = false;
    expect(
      () => MemoryMapper.decodeEntries(
        utf8.encode(jsonEncode(document)),
        'session-1',
      ),
      throwsA(anything),
    );
  });

  test('pinned entries win capacity before newer unpinned ones', () {
    final note = const MemoryInjector().build(
      const MemorySettings(longTermEnabled: true, capacity: 3),
      [
        MemoryEntry(
          id: 'old',
          content: 'pin',
          createdAt: DateTime.utc(2024),
          pinned: true,
        ),
        MemoryEntry(id: 'new', content: 'fresh', createdAt: DateTime.utc(2026)),
      ],
    )!;
    expect(note.text, 'pin');
  });
}
