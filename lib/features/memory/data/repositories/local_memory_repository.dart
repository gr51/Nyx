// 分开保存工坊默认值与会话记忆，原子更新同一会话的条目和注入快照。
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_settings.dart';
import '../../domain/repositories/memory_repository.dart';
import '../services/memory_mapper.dart';

final class LocalMemoryRepository
    implements
        SessionMemoryRepository,
        SessionMemoryDeletion,
        CharacterMemoryRepository {
  const LocalMemoryRepository({this.documentFactory});
  final AtomicDocumentFile Function(String fileName, int maxBytes)?
  documentFactory;
  AtomicDocumentFile _document(String name) =>
      documentFactory?.call(name, MemoryMapper.maxBytes) ??
      AtomicDocumentFile(fileName: name, maxBytes: MemoryMapper.maxBytes);
  AtomicDocumentFile get _settings => _document(MemoryMapper.settingsFileName);

  AtomicDocumentFile _sessionDocument(String sessionId) =>
      _document(MemoryMapper.sessionFileName(sessionId));

  AtomicDocumentFile _characterDocument(String characterId) =>
      _document(MemoryMapper.characterFileName(characterId));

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
  Future<SessionMemory> loadSessionMemory(String sessionId) async {
    final file = _sessionDocument(sessionId);
    return file.exclusive(
      () async => MemoryMapper.decodeSession(await file.read(), sessionId),
    );
  }

  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async =>
      (await loadSessionMemory(sessionId)).entries;

  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries) async {
    final file = _sessionDocument(sessionId);
    if (entries.length > MemoryMapper.maxEntries) {
      throw const FormatException('Too many memory entries');
    }
    final snapshot = List<MemoryEntry>.unmodifiable(entries);
    await file.exclusive(() async {
      final previous = await file.read();
      final session = MemoryMapper.decodeSession(previous, sessionId);
      final next = MemoryMapper.encodeEntries(
        sessionId,
        snapshot,
        injectionSettings: session.injectionSettings,
      );
      await file.replace(expected: previous, next: next);
    });
  }

  @override
  Future<void> saveSessionInjectionSettings(
    String sessionId,
    MemoryInjectionSettings? settings,
  ) async {
    final file = _sessionDocument(sessionId);
    await file.exclusive(() async {
      final previous = await file.read();
      final session = MemoryMapper.decodeSession(previous, sessionId);
      if (settings == null && session.injectionSettings == null) return;
      final next = MemoryMapper.encodeEntries(
        sessionId,
        session.entries,
        injectionSettings: settings,
      );
      await file.replace(expected: previous, next: next);
    });
  }

  @override
  Future<void> deleteSessionMemory(String sessionId) async {
    await _sessionDocument(sessionId).delete();
  }

  @override
  Future<List<MemoryEntry>> loadCharacterEntries(String characterId) async {
    final file = _characterDocument(characterId);
    return file.exclusive(
      () async =>
          MemoryMapper.decodeCharacterEntries(await file.read(), characterId),
    );
  }

  @override
  Future<void> saveCharacterEntries(
    String characterId,
    List<MemoryEntry> entries,
  ) async {
    final file = _characterDocument(characterId);
    if (entries.length > MemoryMapper.maxEntries) {
      throw const FormatException('Too many memory entries');
    }
    final snapshot = List<MemoryEntry>.unmodifiable(entries);
    if (snapshot.isEmpty) {
      await file.exclusive(() => file.delete());
      return;
    }
    final next = MemoryMapper.encodeCharacterEntries(characterId, snapshot);
    await file.exclusive(() async {
      final previous = await file.read();
      await file.replace(expected: previous, next: next);
    });
  }

  @override
  Future<void> deleteCharacterMemory(String characterId) async {
    final file = _characterDocument(characterId);
    await file.exclusive(() => file.delete());
  }
}
