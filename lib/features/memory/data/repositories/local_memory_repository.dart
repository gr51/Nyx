// 通过原子文档文件分别保存全局记忆设置与每个会话的记忆条目。
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_settings.dart';
import '../../domain/repositories/memory_repository.dart';
import '../services/memory_mapper.dart';

final class LocalMemoryRepository implements MemoryRepository {
  const LocalMemoryRepository({this.documentFactory});
  final AtomicDocumentFile Function(String fileName, int maxBytes)?
  documentFactory;
  AtomicDocumentFile _document(String name) =>
      documentFactory?.call(name, MemoryMapper.maxBytes) ??
      AtomicDocumentFile(fileName: name, maxBytes: MemoryMapper.maxBytes);
  AtomicDocumentFile get _settings => _document('nyx-memory-settings-v1.json');
  AtomicDocumentFile _entries(String sessionId) {
    MemoryMapper.encodeEntries(sessionId, const []);
    return _document('nyx-session-memory-v1-$sessionId.json');
  }

  @override
  Future<MemorySettings> loadSettings() async {
    final file = _settings;
    return file.exclusive(
      () async => MemoryMapper.decodeSettings(await file.read()),
    );
  }

  @override
  Future<void> saveSettings(MemorySettings settings) async {
    final bytes = MemoryMapper.encodeSettings(settings);
    final file = _settings;
    await file.exclusive(() async {
      final previous = await file.read();
      await file.replace(expected: previous, next: bytes);
    });
  }

  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async {
    final file = _entries(sessionId);
    return file.exclusive(
      () async => MemoryMapper.decodeEntries(await file.read(), sessionId),
    );
  }

  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries) async {
    final bytes = MemoryMapper.encodeEntries(sessionId, entries);
    final file = _entries(sessionId);
    await file.exclusive(() async {
      final previous = await file.read();
      await file.replace(expected: previous, next: bytes);
    });
  }
}
