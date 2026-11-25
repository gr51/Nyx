// 原子保存会话整理侧车，校验修订与完整旧内容以拒绝过期覆盖。
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import '../../domain/models/chat_history_organization.dart';
import '../../domain/repositories/chat_history_repository.dart';
import '../services/chat_history_mapper.dart';

final class LocalChatHistoryRepository implements ChatHistoryRepository {
  LocalChatHistoryRepository({
    Future<Directory> Function() documentsDirectory = getApplicationDocumentsDirectory,
  }) : _document = AtomicDocumentFile(fileName: fileName,
      maxBytes: ChatHistoryMapper.maxBytes, documentsDirectory: documentsDirectory);

  static const fileName = 'chat-history-organization-v1.json';
  final AtomicDocumentFile _document;

  @override
  Future<ChatHistoryOrganization> loadOrganization() async {
    final bytes = await _document.read();
    return bytes == null ? ChatHistoryOrganization() : ChatHistoryMapper.decode(bytes);
  }

  @override
  Future<void> saveOrganization({
    required ChatHistoryOrganization expected,
    required ChatHistoryOrganization next,
  }) => _document.exclusive(() async {
    final nextBytes = ChatHistoryMapper.encode(next);
    final currentBytes = await _document.read();
    final current = currentBytes == null ? ChatHistoryOrganization() : ChatHistoryMapper.decode(currentBytes);
    if (next.revision != expected.revision + 1 ||
        current.revision != expected.revision ||
        !_samePins(current.pinnedIds, expected.pinnedIds) ||
        current.archivedIds.length != expected.archivedIds.length ||
        !current.archivedIds.containsAll(expected.archivedIds)) {
      throw const DocumentConflictException();
    }
    await _document.replace(expected: currentBytes, next: nextBytes);
  });

  static bool _samePins(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }
}
