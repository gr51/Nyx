// 验证原生脚本快照只提高角色卡的单项预算，且保留总容量与分块完整性限制。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/trash/data/services/trash_codec.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';

void main() {
  TrashItem item(TrashItemCategory category, String body) => TrashItem(
    id: 'trash-card',
    category: category,
    originalId: 'card-original',
    title: 'Native scripts',
    deletedAt: DateTime.utc(2026, 12, 5),
    payload: {
      'nativeScripts': {
        'scripts': [
          {'id': 'large-script', 'sourceBase64': body},
        ],
      },
    },
  );

  test('大于旧 4 MiB 限制的角色脚本快照完整往返索引和分块', () {
    final original = item(TrashItemCategory.character, 'a' * (5 * 1024 * 1024));
    final prepared = TrashCodec.prepare(original, 'a' * 32);
    final entry = TrashCodec.decodeIndex(
      TrashCodec.encodeIndex(prepared.entry),
    );
    TrashCodec.checkCapacity([entry]);
    final payload = BytesBuilder();
    for (var i = 0; i < entry.chunkCount; i++) {
      payload.add(
        TrashCodec.decodeChunk(
          TrashCodec.encodeChunk(entry, prepared.payload, i),
          entry,
          i,
        ),
      );
    }
    expect(
      TrashCodec.restorePayload(entry, payload.takeBytes()).payload,
      original.payload,
    );
  });

  test('其他回收站分类仍保持原有 4 MiB 单项限制', () {
    for (final category in TrashItemCategory.values.where(
      (value) => value != TrashItemCategory.character,
    )) {
      expect(
        () => TrashCodec.prepare(
          item(category, 'a' * (4 * 1024 * 1024)),
          'a' * 32,
        ),
        throwsA(isA<DocumentTooLargeException>()),
      );
    }
  });

  test('扩展角色卡预算不提高回收站 32 MiB 总容量', () {
    final entry = TrashCodec.prepare(
      item(TrashItemCategory.character, 'a' * (5 * 1024 * 1024)),
      'a' * 32,
    ).entry;
    expect(
      () => TrashCodec.checkCapacity(List.filled(7, entry)),
      throwsA(isA<DocumentTooLargeException>()),
    );
  });
}
