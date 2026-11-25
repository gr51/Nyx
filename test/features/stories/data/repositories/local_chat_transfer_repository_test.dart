// 验证导出编码后重检快照，过期时不打开保存器且取消不视为失败。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_transfer_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('stale snapshot never invokes save and cancellation remains distinct', () async {
    var calls = 0;
    final repository = LocalChatTransferRepository(saveDocument: ({required suggestedName, required mimeType, required bytes}) async {
      calls++;
      expect(mimeType, 'application/json');
      expect(suggestedName, endsWith('.jsonl'));
      return LocalDocumentSaveResult.cancelled;
    });
    var checks = 0;
    expect(await repository.export(storageSnapshot(), userName: 'User', canSave: () => ++checks == 1), ChatTransferResult.stale);
    expect(calls, 0);
    expect(await repository.export(storageSnapshot(), userName: 'User', canSave: () => true), ChatTransferResult.cancelled);
    expect(calls, 1);
  });
}
