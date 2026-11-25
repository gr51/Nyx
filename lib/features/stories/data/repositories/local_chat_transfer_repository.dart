// 经统一文档选择保存边界交换 JSONL，编码后再次核对冻结快照身份。
import 'dart:isolate';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/repositories/chat_transfer_repository.dart';
import '../services/chat_jsonl_codec.dart';

final class LocalChatTransferRepository implements ChatTransferRepository {
  const LocalChatTransferRepository({this.pickFile = pickLocalFile, this.saveDocument = saveLocalDocument,
    this.now = DateTime.now});
  final PickLocalFile pickFile;
  final SaveLocalDocument saveDocument;
  final DateTime Function() now;
  @override
  Future<ChatSessionSnapshot?> pick(CharacterCard character) async {
    try {
      final file = await pickFile(extensions: const ['jsonl'], maxBytes: ChatJsonlCodec.maxBytes);
      if (file == null) return null;
      final time = now();
      return await Isolate.run(() => ChatJsonlCodec.decode(file.bytes, character: character, now: time));
    } on ChatTransferFailure { rethrow; }
    on LocalDocumentTooLarge { throw const ChatTransferFailure(ChatTransferIssue.tooLarge); }
    on ChatSessionFailure catch (error) {
      throw ChatTransferFailure(error.kind == ChatSessionFailureKind.tooLarge ? ChatTransferIssue.tooLarge : ChatTransferIssue.malformed);
    } catch (_) { throw const ChatTransferFailure(ChatTransferIssue.unreadable); }
  }
  @override
  Future<ChatTransferResult> export(ChatSessionSnapshot snapshot, {
    required String userName, required bool Function() canSave}) async {
    if (!canSave()) return ChatTransferResult.stale;
    final bytes = await Isolate.run(() => ChatJsonlCodec.encode(snapshot, userName: userName));
    if (!canSave()) return ChatTransferResult.stale;
    try {
      final result = await saveDocument(suggestedName: 'chat-${snapshot.id}.jsonl', mimeType: 'application/json', bytes: bytes);
      return result == LocalDocumentSaveResult.saved ? ChatTransferResult.saved : ChatTransferResult.cancelled;
    } on LocalDocumentSaveException catch (error) {
      throw ChatTransferFailure(switch (error.issue) {
        LocalDocumentSaveIssue.unavailable => ChatTransferIssue.unavailable,
        LocalDocumentSaveIssue.busy => ChatTransferIssue.busy,
        LocalDocumentSaveIssue.failed => ChatTransferIssue.save,
      });
    } catch (_) { throw const ChatTransferFailure(ChatTransferIssue.save); }
  }
}
