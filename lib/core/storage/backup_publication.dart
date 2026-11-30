// 实现备份分区按文件或目录整体换入、失败逆向回滚所需的同文件系统事务。
import 'dart:convert';
import 'dart:io';

import 'package:nyx/core/storage/backup_section_participant.dart';

import 'safe_zip_index.dart';
import 'strict_json.dart';

part 'backup_publication_recovery.dart';

enum BackupReplacementKind { file, directory }

final class BackupReplacement {
  const BackupReplacement({
    required this.staged,
    required this.destination,
    required this.kind,
    this.archivePath,
  });

  final FileSystemEntity staged;
  final FileSystemEntity destination;
  final BackupReplacementKind kind;

  /// 可恢复发布使用的可信分区相对路径；普通发布无需提供。
  final String? archivePath;

  FileSystemEntityType get _entityType => kind == BackupReplacementKind.file
      ? FileSystemEntityType.file
      : FileSystemEntityType.directory;
}

final class BackupPublication implements BackupCommit {
  BackupPublication({
    required Directory stageRoot,
    required Directory rollbackRoot,
    required List<BackupReplacement> replacements,
  }) : _stageRoot = stageRoot,
       _rollbackRoot = rollbackRoot,
       _replacements = List.unmodifiable(replacements);

  final Directory _stageRoot;
  final Directory _rollbackRoot;
  final List<BackupReplacement> _replacements;
  final List<_PublishedReplacement> _published = [];
  Future<void> _pending = Future<void>.value();
  Future<BackupPublication>? _publication;
  bool _rollbackStarted = false;
  bool _commitStarted = false;
  bool _finished = false;

  /// 全量恢复先持久化完整计划，再允许移动任何 live 目标。
  static Future<BackupCommit> publishRecoverable({
    required Directory stageRoot,
    required Directory rollbackRoot,
    required List<BackupReplacement> replacements,
    required Future<void> Function() validateStage,
  }) => _RecoverablePublication(
    stageRoot: stageRoot,
    rollbackRoot: rollbackRoot,
    replacements: replacements,
  ).publish(validateStage);

  /// 目标始终由调用方重新构造；计划仅用于核对槽位和初始占位。
  static Future<void> recoverRollback({
    required Directory stageRoot,
    required Directory rollbackRoot,
    required List<BackupReplacement> replacements,
  }) => _RecoverablePublication(
    stageRoot: stageRoot,
    rollbackRoot: rollbackRoot,
    replacements: replacements,
  ).rollback();

  static Future<List<String>?> recoveryAreaNames(Directory rollbackRoot) async {
    final plan = await _RecoveryPlan.read(rollbackRoot);
    return plan == null
        ? null
        : List<String>.unmodifiable(
            plan.slots.map((slot) => slot.archivePath),
          );
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final operation = _pending.then((_) => action());
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<BackupPublication> publish() =>
      _publication ??= _serialize(_publishWithRollback);

  Future<BackupPublication> _publishWithRollback() async {
    if (_finished) throw StateError('Backup publication is closed');
    try {
      return await _publish();
    } catch (error, stackTrace) {
      try {
        await _rollback();
      } catch (_) {
        throw BackupCommitFailure(this);
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<BackupPublication> _publish() async {
    await _ensureDestinationParents();
    await _rollbackRoot.create(recursive: true);
    for (var index = 0; index < _replacements.length; index++) {
      final replacement = _replacements[index];
      final stagedType = await FileSystemEntity.type(
        replacement.staged.path,
        followLinks: false,
      );
      final expectedType = replacement._entityType;
      if (stagedType != expectedType &&
          stagedType != FileSystemEntityType.notFound) {
        throw const FileSystemException('Invalid staged backup entity');
      }
      final destinationType = await FileSystemEntity.type(
        replacement.destination.path,
        followLinks: false,
      );
      if (destinationType != FileSystemEntityType.notFound &&
          destinationType != expectedType) {
        throw const FileSystemException('Invalid backup destination');
      }
      FileSystemEntity? previous;
      if (destinationType == expectedType) {
        previous = _entityAt(
          _rollbackRoot,
          '$index-${_safeLeaf(replacement.destination)}',
          replacement.kind,
        );
        if (await FileSystemEntity.type(previous.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const FileSystemException('Backup rollback slot is occupied');
        }
        await replacement.destination.rename(previous.path);
      }
      final published = _PublishedReplacement(replacement, previous);
      _published.add(published);
      if (stagedType == expectedType) {
        await replacement.staged.rename(replacement.destination.path);
        published.installed = true;
      }
    }
    return this;
  }

  @override
  Future<void> rollback() => _serialize(_rollback);

  Future<void> _rollback() async {
    if (_commitStarted) throw StateError('Backup publication is committed');
    if (_finished) return;
    _rollbackStarted = true;
    for (final published in _published.reversed.toList()) {
      try {
        await _restoreReplacement(published);
        _published.remove(published);
      } on FileSystemException {
        // 保留尚未复原的条目；其它互不重叠的路径仍可先回滚。
      }
    }
    if (_published.isNotEmpty) {
      throw const FileSystemException('Backup rollback failed');
    }
    _finished = true;
  }

  Future<void> _restoreReplacement(_PublishedReplacement published) async {
    final replacement = published.replacement;
    final previous = published.previous;
    if (!published.installed && previous == null) return;
    if (previous != null &&
        await FileSystemEntity.type(previous.path, followLinks: false) !=
            replacement._entityType) {
      throw const FileSystemException(
        'Backup rollback data is missing or invalid',
      );
    }
    if (published.installed) {
      await replacement.staged.parent.create(recursive: true);
      if (await FileSystemEntity.type(
                replacement.staged.path,
                followLinks: false,
              ) !=
              FileSystemEntityType.notFound ||
          await FileSystemEntity.type(
                replacement.destination.path,
                followLinks: false,
              ) !=
              replacement._entityType) {
        throw const FileSystemException('Backup paths changed during rollback');
      }
      await replacement.destination.rename(replacement.staged.path);
      // 旧数据移回失败时，重试不应再次移动目标或覆盖已退回的暂存数据。
      published.installed = false;
    }
    if (previous != null) {
      if (await FileSystemEntity.type(
            replacement.destination.path,
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        throw const FileSystemException(
          'Backup rollback destination is occupied',
        );
      }
      await previous.rename(replacement.destination.path);
    }
  }

  @override
  Future<void> finalizeCommit() => _serialize(_finalizeCommit);

  Future<void> _finalizeCommit() async {
    if (_rollbackStarted) {
      throw StateError('Backup rollback has started');
    }
    if (_finished) return;
    _commitStarted = true;
    for (final published in _published.toList()) {
      final previous = published.previous;
      if (previous != null) {
        final type = await FileSystemEntity.type(
          previous.path,
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound) {
          if (type != published.replacement._entityType) {
            throw const FileSystemException('Invalid rollback entity');
          }
          await previous.delete(
            recursive: type == FileSystemEntityType.directory,
          );
        }
      }
      // 逐项记录清理进度；后续条目或暂存根清理失败时，仅重试未完成项。
      _published.remove(published);
    }
    await _removeIfEmpty(_stageRoot);
    _finished = true;
  }

  Future<void> _ensureDestinationParents() async {
    for (final replacement in _replacements) {
      final parent = replacement.destination.parent;
      final type = await FileSystemEntity.type(parent.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await parent.create(recursive: true);
      } else if (type != FileSystemEntityType.directory) {
        throw const FileSystemException('Invalid backup destination parent');
      }
    }
  }

  static FileSystemEntity _entityAt(
    Directory root,
    String name,
    BackupReplacementKind kind,
  ) => kind == BackupReplacementKind.file
      ? File.fromUri(root.uri.resolve(name))
      : Directory.fromUri(root.uri.resolve('$name/'));

  static String _safeLeaf(FileSystemEntity entity) {
    final name = entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
    return name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  }

  static Future<void> _removeIfEmpty(Directory directory) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type != FileSystemEntityType.directory) {
      return;
    }
    await for (final _ in directory.list(followLinks: false)) {
      return;
    }
    await directory.delete();
  }
}

final class _PublishedReplacement {
  _PublishedReplacement(this.replacement, this.previous);

  final BackupReplacement replacement;
  final FileSystemEntity? previous;
  bool installed = false;
}
