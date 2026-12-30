// 抽象冻结快照到用户指定可读文档的导出，不访问平台。
import '../models/chat_session_snapshot.dart';
import '../models/readable_transcript_format.dart';
import '../models/chat_transfer_failure.dart';

abstract interface class ReadableTranscriptExporter {
  Future<ChatTransferResult> export(ChatSessionSnapshot snapshot, ReadableTranscriptFormat format,
    {required bool Function() canSave});
}
