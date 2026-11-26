// 实现备份分区按文件或目录整体换入、失败逆向回滚所需的同文件系统事务。
import 'dart:io';

import 'package:nyx/core/storage/backup_section_participant.dart';

enum BackupReplacementKind { file, directory }

final class BackupReplacement {
  const BackupReplacement({
    required this.staged,
    required this.destination,
    required this.kind,
  });

  final FileSystemEntity staged;
  final FileSystemEntity destination;
  final BackupReplacementKind kind;
}

final class BackupPublication implements BackupCommit {
  BackupPublication({
    required this._stageRoot,
    required this._rollbackRoot,
    required List<BackupReplacement> replacements,
  }) : _replacements = List.unmodifiable(replacements);

  final Directory _stageRoot;
  final Directory _rollbackRoot;
  final List<BackupReplacement> _replacements;
  final List<_PublishedReplacement> _published = [];
  bool _finished = false;

  Future<BackupPublication> publish() async {
    try {
      return await _publish();
    } catch (error, stackTrace) {
      try {
        await rollback();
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
      final expectedType = replacement.kind == BackupReplacementKind.file
          ? FileSystemEntityType.file
          : FileSystemEntityType.directory;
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
      _published.add(
        _PublishedReplacement(
          staged: replacement.staged,
          destination: replacement.destination,
          previous: previous,
        ),
      );
      if (stagedType == expectedType) {
        await replacement.staged.rename(replacement.destination.path);
      }
    }
    return this;
  }

  @override
  Future<void> rollback() async {
    if (_finished) {
      return;
    }
    Object? firstFailure;
    for (final published in _published.reversed.toList()) {
      try {
        await published.staged.parent.create(recursive: true);
        final currentType = await FileSystemEntity.type(
          published.destination.path,
          followLinks: false,
        );
        if (currentType != FileSystemEntityType.notFound) {
          await published.destination.rename(published.staged.path);
        }
        final previous = published.previous;
        if (previous != null &&
            await FileSystemEntity.type(previous.path, followLinks: false) !=
                FileSystemEntityType.notFound) {
          await previous.rename(published.destination.path);
        }
        _published.remove(published);
      } catch (error) {
        firstFailure ??= error;
      }
    }
    if (firstFailure != null) {
      throw const FileSystemException('Backup rollback failed');
    }
    _published.clear();
    _finished = true;
  }

  @override
  Future<void> finalizeCommit() async {
    if (_finished) {
      return;
    }
    try {
      for (final published in _published) {
        final previous = published.previous;
        if (previous == null) {
          continue;
        }
        final type = await FileSystemEntity.type(
          previous.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.directory) {
          await previous.delete(recursive: true);
        } else if (type == FileSystemEntityType.file) {
          await previous.delete();
        } else if (type != FileSystemEntityType.notFound) {
          throw const FileSystemException('Invalid rollback entity');
        }
      }
      await _removeIfEmpty(_stageRoot);
      _finished = true;
    } on FileSystemException {
      // The new section is committed; leftover private rollback data is safe.
      _finished = true;
    }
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
  const _PublishedReplacement({
    required this.staged,
    required this.destination,
    required this.previous,
  });

  final FileSystemEntity staged;
  final FileSystemEntity destination;
  final FileSystemEntity? previous;
}
