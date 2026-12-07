// 以冻结快照和会话令牌协调文件交换，不把迟到选择应用到新会话。
import 'package:flutter/foundation.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/repositories/chat_transfer_repository.dart';
import '../../domain/repositories/readable_transcript_exporter.dart';
import '../../domain/models/readable_transcript_format.dart';
import '../../domain/models/chat_session_snapshot.dart';
import 'chat_view_model.dart';

final class ChatTransferViewModel extends ChangeNotifier {
  ChatTransferViewModel({required this.chat, this.repository, this.readableExporter});
  final ChatViewModel chat;
  final ChatTransferRepository? repository;
  final ReadableTranscriptExporter? readableExporter;
  bool busy = false;
  bool _disposed = false;
  String? error;

  bool get available => !_disposed && !busy && chat.canChangeModel;
  Future<void> importChat() async {
    final token = chat.captureSettings();
    final session = chat.currentSession;
    if (!available || token == null || session == null || repository == null) return;
    final revision = session.revision;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final transfer = repository!;
      final leaseRepository = transfer is ChatImportSelectionRepository
          ? transfer
          : null;
      final selection = await leaseRepository?.pickImport(session.character);
      final snapshot = leaseRepository == null
          ? await transfer.pick(session.character)
          : selection?.snapshot;
      if (_disposed || snapshot == null) return;
      bool canImport() => !_disposed && (selection?.isCurrent() ?? true);
      if (!canImport() || !chat.isSettingsCurrent(token) ||
          !chat.canChangeModel || session.revision != revision) {
        throw const ChatTransferFailure(ChatTransferIssue.stale);
      }
      if (!await chat.importSession(
        token, snapshot, expectedRevision: revision, canImport: canImport,
      )) {
        throw ChatTransferFailure(
          canImport() ? ChatTransferIssue.save : ChatTransferIssue.stale,
        );
      }
    } on ChatTransferFailure catch (failure) { error = _message(failure.issue); }
    catch (_) { error = '无法读取聊天文件，请重试。'; }
    finally { busy = false; if (!_disposed) notifyListeners(); }
  }

  Future<void> exportChat(Future<bool> Function() confirm) async {
    if (repository == null) return;
    final userName = chat.currentSession?.persona?.name ?? 'User';
    await _export(confirm, (snapshot, current) => repository!.export(snapshot, userName: userName, canSave: current));
  }
  Future<void> exportReadable(ReadableTranscriptFormat format, Future<bool> Function() confirm) async {
    if (readableExporter == null) return;
    await _export(confirm, (snapshot, current) => readableExporter!.export(snapshot, format, canSave: current));
  }
  Future<void> _export(Future<bool> Function() confirm,
      Future<ChatTransferResult> Function(ChatSessionSnapshot, bool Function()) save) async {
    final token = chat.captureSettings();
    final session = chat.currentSession;
    if (!available || token == null || session == null) return;
    final snapshot = session.snapshot();
    bool current() => !_disposed && chat.isSettingsCurrent(token) && chat.canChangeModel &&
        session.revision == snapshot.revision;
    busy = true;
    error = null;
    notifyListeners();
    try {
      if (!await confirm()) return;
      final result = await save(snapshot, current);
      if (result == ChatTransferResult.stale) error = '会话已变化，请重新导出。';
    } on ChatTransferFailure catch (failure) { error = _message(failure.issue); }
    catch (_) { error = '无法导出聊天，请重试。'; }
    finally { busy = false; if (!_disposed) notifyListeners(); }
  }

  static String _message(ChatTransferIssue issue) => switch (issue) {
    ChatTransferIssue.unreadable => '无法读取聊天文件，请重试。',
    ChatTransferIssue.malformed => '聊天文件格式无效。',
    ChatTransferIssue.unsupported => '当前启用的导入器无法识别该聊天文件。',
    ChatTransferIssue.tooLarge => '聊天文件超过大小限制。',
    ChatTransferIssue.save => '文件操作失败，请重试。',
    ChatTransferIssue.stale => '会话已变化，请重新操作。',
    ChatTransferIssue.unavailable => '当前设备无法保存文档。',
    ChatTransferIssue.busy => '另一个文件操作尚未结束。',
  };
  @override
  void dispose() { _disposed = true; super.dispose(); }
}
