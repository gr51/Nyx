// 后台编码可读原文并调用统一文档保存器，编码后复核当前会话。
import 'dart:isolate';
import 'package:nyx/core/platform/local_document_save.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/readable_transcript_format.dart';
import '../../domain/repositories/readable_transcript_exporter.dart';
import 'readable_transcript_encoder.dart';

final class LocalReadableTranscriptExporter implements ReadableTranscriptExporter {
  const LocalReadableTranscriptExporter({this.saveDocument = saveLocalDocument});
  final SaveLocalDocument saveDocument;
  @override
  Future<ChatTransferResult> export(ChatSessionSnapshot snapshot, ReadableTranscriptFormat format,
      {required bool Function() canSave}) async {
    if (!canSave()) return ChatTransferResult.stale;
    final bytes = await Isolate.run(() => ReadableTranscriptEncoder.encode(snapshot, format));
    if (!canSave()) return ChatTransferResult.stale;
    try {
      final markdown = format == ReadableTranscriptFormat.markdown;
      final result = await saveDocument(suggestedName: 'chat-${snapshot.id}.${markdown ? 'md' : 'txt'}',
        mimeType: markdown ? 'text/markdown' : 'text/plain', bytes: bytes);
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
