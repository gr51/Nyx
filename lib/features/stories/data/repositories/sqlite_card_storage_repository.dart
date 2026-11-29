// 持久化当前会话卡片的本地键值存储（localStorage）到 nyx.sqlite，切换会话或重启后恢复。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/repository_operation_gate.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';

import '../../domain/repositories/card_storage_repository.dart';

/// 单个会话的卡片本地键值存储仓库，复用应用统一的 [SqliteDocumentStore]（nyx.sqlite）。
final class SqliteCardStorageRepository
    implements CardStorageRepository, BackupWriterLifecycleOwner {
  SqliteCardStorageRepository({required SqliteDocumentStore store})
    : _store = store;

  static const namespace = 'card_storage_v1';
  static const maxEntries = 512;
  static const maxKeyBytes = 512;
  static const maxValueBytes = 256 * 1024;
  static const maxDocumentBytes = 768 * 1024;

  final SqliteDocumentStore _store;
  final Map<String, Future<void>> _chains = {};
  final _operations = RepositoryOperationGate();
  Future<void>? _disposing;

  static final _invalidKeyChars = RegExp(r'[^A-Za-z0-9_.:-]');

  static String _keyFor(String sessionId) {
    final raw = 'session:$sessionId';
    if (!_invalidKeyChars.hasMatch(sessionId) &&
        raw.length <= SqliteDocumentStore.maxKeyLength)
      return raw;
    return 'session-hash:${sha256.convert(utf8.encode(sessionId))}';
  }

  @override
  Future<Map<String, String>> readAll(String sessionId) =>
      _operations.run(() async {
        if (sessionId.isEmpty) return const <String, String>{};
        await _chains[sessionId];
        final record = await _store.read(namespace, _keyFor(sessionId));
        return Map<String, String>.unmodifiable(_entries(record));
      }, writes: false);

  static Map<String, String> _entries(SqliteRecord? record) {
    if (record == null) return {};
    final raw = record.document['entries'];
    if (record.document['version'] != 1 ||
        raw is! Map ||
        raw.length > maxEntries)
      throw StateError('unavailable');
    final result = <String, String>{};
    for (final entry in raw.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw StateError('unavailable');
      }
      checkItem(entry.key as String, entry.value as String);
      result[entry.key as String] = entry.value as String;
    }
    checkEntries(result);
    return result;
  }

  static void checkEntries(Map<String, String> entries) {
    if (entries.length > maxEntries) throw StateError('limit');
    for (final entry in entries.entries) {
      checkItem(entry.key, entry.value);
    }
    if (utf8.encode(jsonEncode({'version': 1, 'entries': entries})).length >
        maxDocumentBytes)
      throw StateError('limit');
  }

  static void checkItem(String key, String value) {
    if (key.isEmpty ||
        utf8.encode(key).length > maxKeyBytes ||
        utf8.encode(value).length > maxValueBytes)
      throw StateError('invalid');
  }

  @override
  Future<void> setItem(String sessionId, String key, String value) {
    if (sessionId.isEmpty) throw StateError('invalid');
    checkItem(key, value);
    return _enqueue(sessionId, (entries) {
      if (!entries.containsKey(key) && entries.length >= maxEntries) {
        throw StateError('limit');
      }
      entries[key] = value;
    });
  }

  @override
  Future<void> removeItem(String sessionId, String key) {
    if (sessionId.isEmpty || key.isEmpty) return Future<void>.value();
    return _enqueue(sessionId, (entries) {
      entries.remove(key);
    });
  }

  @override
  Future<void> clear(String sessionId) {
    if (sessionId.isEmpty) return Future<void>.value();
    return _enqueue(sessionId, (entries) {
      entries.clear();
    });
  }

  Future<void> _enqueue(
    String sessionId,
    void Function(Map<String, String> entries) mutate,
  ) => _operations.run(() {
    final prev = _chains[sessionId] ?? Future<void>.value();
    final next = prev
        .catchError((Object _) {})
        .then((_) => _write(sessionId, mutate));
    _chains[sessionId] = next;
    unawaited(
      next.then<void>(
        (_) {
          if (identical(_chains[sessionId], next)) _chains.remove(sessionId);
        },
        onError: (Object _) {
          if (identical(_chains[sessionId], next)) _chains.remove(sessionId);
        },
      ),
    );
    return next;
  });

  Future<void> _write(
    String sessionId,
    void Function(Map<String, String> entries) mutate,
  ) async {
    final docKey = _keyFor(sessionId);
    for (var attempt = 0; attempt < 4; attempt++) {
      final existing = await _store.read(namespace, docKey);
      final entries = _entries(existing);
      mutate(entries);
      checkEntries(entries);
      final doc = <String, Object?>{'version': 1, 'entries': entries};
      try {
        await _store.write(
          namespace: namespace,
          key: docKey,
          document: doc,
          expectedRevision: existing?.revision,
        );
        return;
      } on SqliteStoreException catch (error) {
        if (error.issue != SqliteStoreIssue.conflict || attempt == 3) {
          throw StateError('unavailable');
        }
      }
    }
  }

  @override
  void pauseForBackup() => _operations.pause();

  @override
  Future<void> drainForBackup() => _operations.drain();

  @override
  Future<void> resumeAfterBackup() async => _operations.resume();

  @override
  void retireAfterRestore() => _operations.retire();

  Future<void> dispose() {
    retireAfterRestore();
    return _disposing ??= _operations.drain(reportFailures: false);
  }
}
