// 验证会话整理侧车原子往返与陈旧实例覆盖保护。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_history_repository.dart';

void main() {
  test('sidecar preserves ordered pins and rejects stale writers', () async {
    final root = await Directory.systemTemp.createTemp('chat-history-');
    addTearDown(() => root.delete(recursive: true));
    final first = LocalChatHistoryRepository(documentsDirectory: () async => root);
    final second = LocalChatHistoryRepository(documentsDirectory: () async => root);
    final empty = await first.loadOrganization();
    final pinned = empty.togglePin('session-b');
    await first.saveOrganization(expected: empty, next: pinned);
    await expectLater(second.saveOrganization(expected: empty, next: empty.togglePin('session-a')),
      throwsA(isA<DocumentConflictException>()));
    final archived = pinned.toggleArchive('session-b');
    await first.saveOrganization(expected: pinned, next: archived);
    final restored = await second.loadOrganization();
    expect(restored.pinnedIds, ['session-b']);
    expect(restored.isArchived('session-b'), isTrue);
  });
}
