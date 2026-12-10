// 持久化全局变量的 CAS 写穿、幂等回执和有界日志，重启从已发布文件回放。
import 'dart:io';
import 'dart:typed_data';

import '../../domain/models/chat_session_failure.dart';
import '../../domain/repositories/global_variable_repository.dart';
import '../../domain/models/variable_address.dart';
import '../../domain/services/variable_document_owner.dart';
import '../../domain/models/variable_snapshot.dart';
import '../../domain/services/variable_write_port.dart';
import '../services/global_variable_document.dart';
import '../services/global_variable_mapper.dart';
import '../services/variable_file_store.dart';
import '../services/variable_operation_digest.dart';

/// Owns only global-variables-v1.json. A missing file starts revision zero;
/// malformed/unsupported committed bytes block load/write/compaction unchanged.
/// Pending bytes are never promoted on startup: they have no durable commit.
/// Recent duplicates return their saved revision; expired IDs fail revision CAS.
/// The stable v1 filename now holds v2 payloads. Valid v1 bytes are read-only
/// migrated in memory; the next successful variable write publishes v2.
final class LocalGlobalVariableRepository implements GlobalVariableRepository {
  const LocalGlobalVariableRepository({this.fileStore = const VariableFileStore()});

  final VariableFileStore fileStore;
  static final _cache = <String, ({int? length, int? modifiedMicros, VariableSnapshot snapshot})>{};

  static void invalidateAfterRestore() => _cache.clear();

  @override
  Future<VariableSnapshot> load() => _guard(ChatSessionFailureKind.load, () =>
      fileStore.exclusive((file) async {
        final stat = await file.stat();
        final key = file.path;
        if (stat.type == FileSystemEntityType.file) {
          final cached = _cache[key];
          if (cached != null &&
              cached.length == stat.size &&
              cached.modifiedMicros == stat.modified.microsecondsSinceEpoch) {
            return cached.snapshot;
          }
        }
        final bytes = await fileStore.read(file);
        final snapshot = (bytes == null ? GlobalVariableDocument.empty() :
            GlobalVariableMapper.decode(bytes)).snapshot;
        if (stat.type == FileSystemEntityType.file) {
          _cache[key] = (
            length: stat.size,
            modifiedMicros: stat.modified.microsecondsSinceEpoch,
            snapshot: snapshot,
          );
        } else {
          _cache.remove(key);
        }
        return snapshot;
      }));

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) => writeLeased(expectedRevision: expectedRevision, operation: operation,
      lease: VariableWriteLease());

  @override
  Future<int?> writeLeased({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required VariableWriteLease lease,
  }) => _guard(ChatSessionFailureKind.save, () async {
    if (!lease.isActive || operation.address.scope != VariableScope.global ||
        operation.expectedRevision != expectedRevision ||
        expectedRevision < 0 || expectedRevision >= VariableSnapshot.maxRevision) {
      return null;
    }
    return fileStore.exclusive((file) async {
      final before = await fileStore.read(file);
      final current = before == null ? GlobalVariableDocument.empty() :
          GlobalVariableMapper.decode(before);
      if (!lease.isActive) {
        return null;
      }
      final digest = variableOperationDigest(operation);
      final receipt = current.receipt(operation.opId);
      if (receipt != null) {
        return receipt.digest == digest &&
                receipt.expectedRevision == expectedRevision
            ? receipt.revision : null;
      }
      if (current.revision != expectedRevision) {
        return null;
      }
      var next = current.append(operation);
      Uint8List encoded;
      try {
        encoded = GlobalVariableMapper.encode(next);
      } on ChatSessionFailure catch (failure) {
        if (failure.kind != ChatSessionFailureKind.tooLarge || current.journal.isEmpty) {
          rethrow;
        }
        // Node budgets can fill before byte/entry budgets; compact then retry.
        next = current.compacted().append(operation);
        encoded = GlobalVariableMapper.encode(next);
      }
      final pending = await fileStore.stage(file, encoded);
      // Same-isolate writers share exclusive(). Also detect foreign replacement
      // during staging; cross-process transactions are deliberately unsupported.
      if (!VariableFileStore.sameBytes(await fileStore.read(file), before)) {
        return null;
      }
      final published = await fileStore.publish(pending, file, () => lease.isActive);
      if (published) _cache.remove(file.path);
      return published ? next.revision : null;
    });
  });

  @override
  Future<void> compact() => _guard(ChatSessionFailureKind.save, () =>
      fileStore.exclusive((file) async {
        final before = await fileStore.read(file);
        if (before == null) {
          return;
        }
        final current = GlobalVariableMapper.decode(before);
        if (current.journal.isEmpty) {
          return;
        }
        final pending = await fileStore.stage(file,
            GlobalVariableMapper.encode(current.compacted()));
        if (!VariableFileStore.sameBytes(await fileStore.read(file), before)) {
          throw const ChatSessionFailure(ChatSessionFailureKind.save);
        }
        if (!await fileStore.publish(pending, file, () => true)) {
          throw const ChatSessionFailure(ChatSessionFailureKind.save);
        }
      }));

  static Future<T> _guard<T>(ChatSessionFailureKind kind,
      Future<T> Function() action) async {
    try {
      return await action();
    } on ChatSessionFailure {
      rethrow;
    } on Object {
      throw ChatSessionFailure(kind);
    }
  }
}
